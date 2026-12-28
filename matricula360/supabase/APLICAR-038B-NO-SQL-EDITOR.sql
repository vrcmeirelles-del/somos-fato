-- Matrícula 360° — migração 38, PARTE B de 3.
-- Para o SQL Editor do projeto jbimijcvvekomovodfze. Requer a PARTE A da migração 38 já aplicada.
-- CONFIRA o projeto na URL antes de executar. Idempotente. Transação única. A última linha deve ser commit;
begin;
-- (continuação da migração 38)
-- ---------------------------------------------------------------- caixa de saída
create or replace function privado.bloqueio_canal(p_op bigint, p_canal text) returns text
language sql stable security definer set search_path = '' as $$
  select case when p.anonimizada_em is not null then 'Titular anonimizado'
              when p.base_legal not in ('consentimento','legitimo_interesse') and o.etapa in ('perdido','cancelado') then 'Base legal não permite contato após o encerramento'
              when p_canal = 'email' and (p.optout_email or p.email is null) then 'Opt-out ou sem e-mail'
              when p_canal = 'email' and p.email_invalido_em is not null then 'E-mail devolvido (inválido)'
              when p_canal = 'whatsapp' and (p.optout_whatsapp or p.telefone is null) then 'Opt-out ou sem telefone'
              when p_canal = 'whatsapp' and p.whatsapp_invalido_em is not null then 'WhatsApp inválido'
              when p_canal = 'sms' and (p.optout_telefone or p.telefone is null) then 'Opt-out ou sem telefone' end
    from public.oportunidades o join public.pessoas p on p.id = o.pessoa_id where o.id = p_op;
$$;

create or replace function privado.render(p_corpo text, p_op bigint) returns text
language sql stable security definer set search_path = '' as $$
  select replace(replace(replace(replace(p_corpo, '{{nome}}', split_part(p.nome, ' ', 1)), '{{curso}}', c.nome || ' · ' || c.turno), '{{instituicao}}', i.nome),
                 '{{primeiro_nome}}', split_part(p.nome, ' ', 1))
    from public.oportunidades o join public.pessoas p on p.id = o.pessoa_id join public.cursos c on c.id = o.curso_id join public.ies i on i.id = o.ies_id where o.id = p_op;
$$;

-- Coloca uma mensagem na caixa de saída: bloqueada (descadastro, base legal, contato inválido), simulada ou pendente (integrador).
create or replace function privado.enfileirar(p_op bigint, p_canal text, p_assunto text, p_corpo text, p_origem text,
                                              p_disparo bigint default null, p_fluxo bigint default null, p_modelo bigint default null) returns text
language plpgsql security definer set search_path = '' as $$
declare bloq text := privado.bloqueio_canal(p_op, p_canal); v_status text; v_modo text;
begin
  select i.envio_modo into v_modo from public.oportunidades o join public.ies i on i.id = o.ies_id where o.id = p_op;
  v_status := case when bloq is not null then 'bloqueada' when v_modo = 'integrador' then 'pendente' else 'simulada' end;
  insert into public.mensagens(ies_id, oportunidade_id, modelo_id, canal, destino_mascarado, assunto, corpo, status, motivo, origem, disparo_id, fluxo_id)
  select o.ies_id, o.id, p_modelo, p_canal, case when p_canal = 'email' then privado.mascarar_email(p.email) else privado.mascarar_tel(p.telefone) end,
         case when p_assunto is null then null else privado.render(p_assunto, o.id) end, privado.render(p_corpo, o.id), v_status,
         coalesce(bloq, case when v_status = 'simulada' then 'Modo simulação: envio externo desligado' end), p_origem, p_disparo, p_fluxo
    from public.oportunidades o join public.pessoas p on p.id = o.pessoa_id where o.id = p_op
  on conflict do nothing;
  return v_status;
end $$;

-- Régua (migração 21/31) passa a usar a caixa de saída: pendente quando a instituição usa integrador.
create or replace function privado.auto_regua(p_ies bigint) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare m public.modelos_mensagem; o record; st text; n_sim int := 0; n_fila int := 0; n_bloq int := 0;
begin
  for m in select * from public.modelos_mensagem where ies_id = p_ies and ativo and gatilho <> 'manual' loop
    for o in select x.id from public.oportunidades x where x.ies_id = p_ies
               and ((m.gatilho like 'etapa_%' and x.etapa = substr(m.gatilho, 7))
                 or (m.gatilho = 'documento_pendente' and x.etapa in ('pre_matricula','matricula_comercial') and not privado.checklist_completo(x.id))
                 or (m.gatilho = 'evento_inscrito' and exists (select 1 from public.inscricoes_evento i join public.eventos e on e.id = i.evento_id
                                                                where i.oportunidade_id = x.id and i.status = 'inscrito' and e.inicio > now())))
               and not exists (select 1 from public.mensagens g where g.oportunidade_id = x.id and g.modelo_id = m.id) limit 500 loop
      st := privado.enfileirar(o.id, m.canal, m.assunto, m.corpo, 'regua', null, null, m.id);
      if st = 'bloqueada' then n_bloq := n_bloq + 1; elsif st = 'pendente' then n_fila := n_fila + 1; else n_sim := n_sim + 1; end if;
    end loop;
  end loop;
  return jsonb_build_object('simuladas', n_sim, 'na_fila', n_fila, 'bloqueadas', n_bloq);
end $$;

-- ---------------------------------------------------------------- disparos
create or replace function public.rpc_disparos(p_ies bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform privado.autorizar(p_ies, 'marketing.gerir');
  return (select coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'nome', d.nome, 'segmento_id', d.segmento_id, 'segmento', s.nome, 'canal', d.canal,
      'assunto', d.assunto, 'corpo', d.corpo, 'agendado_para', d.agendado_para, 'status', d.status, 'gerados', d.gerados, 'bloqueados', d.bloqueados,
      'criado_por', privado.nome_usuario(d.criado_por), 'aprovado_por', privado.nome_usuario(d.aprovado_por), 'gerado_em', d.gerado_em,
      'resultado', (select jsonb_object_agg(status, n) from (select m.status, count(*) n from public.mensagens m where m.disparo_id = d.id group by 1) x))
      order by d.id desc), '[]'::jsonb)
    from public.disparos d join public.segmentos s on s.id = d.segmento_id where d.ies_id = p_ies);
end $$;

create or replace function public.rpc_salvar_disparo(p_ies bigint, p_dados jsonb, p_id bigint default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_id bigint;
begin
  perform privado.autorizar(p_ies, 'marketing.gerir');
  if not exists (select 1 from public.segmentos where id = (p_dados->>'segmento_id')::bigint and ies_id = p_ies) then raise exception 'Escolha um segmento' using errcode = '22023'; end if;
  if p_dados->>'canal' not in ('email','whatsapp') then raise exception 'Canal: e-mail ou WhatsApp' using errcode = '22023'; end if;
  if p_dados->>'canal' = 'email' and length(coalesce(trim(p_dados->>'assunto'), '')) < 3 then raise exception 'E-mail precisa de assunto' using errcode = '22023'; end if;
  if p_id is null then
    insert into public.disparos(ies_id, nome, segmento_id, canal, assunto, corpo, criado_por)
    values (p_ies, trim(p_dados->>'nome'), (p_dados->>'segmento_id')::bigint, p_dados->>'canal', nullif(trim(p_dados->>'assunto'), ''), trim(p_dados->>'corpo'), (select auth.uid()))
    returning id into v_id;
  else
    update public.disparos set nome = trim(p_dados->>'nome'), segmento_id = (p_dados->>'segmento_id')::bigint, canal = p_dados->>'canal',
      assunto = nullif(trim(p_dados->>'assunto'), ''), corpo = trim(p_dados->>'corpo'), atualizado_em = now()
     where id = p_id and ies_id = p_ies and status = 'rascunho' returning id into v_id;
    if v_id is null then raise exception 'Só rascunhos podem ser editados' using errcode = '22023'; end if;
  end if;
  perform privado.auditar(p_ies, 'disparo.salvar', 'ies', p_ies::text, jsonb_build_object('disparo_id', v_id));
  return jsonb_build_object('id', v_id);
end $$;

-- Agendar (gestor): a automação gera as mensagens na hora marcada. Cancelar só antes de gerar.
create or replace function public.rpc_agendar_disparo(p_id bigint, p_quando timestamptz)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.disparos;
begin
  select * into d from public.disparos where id = p_id for update;
  if not found then perform privado.erro_http(404, 'P0002', 'Disparo não encontrado'); end if;
  perform privado.autorizar(d.ies_id, 'marketing.aprovar');
  if d.status not in ('rascunho','agendado') then raise exception 'Disparo já gerado ou cancelado' using errcode = '22023'; end if;
  if p_quando is null or p_quando < now() - interval '5 minutes' or p_quando > now() + interval '180 days' then raise exception 'Data do disparo: de agora até 180 dias' using errcode = '22023'; end if;
  update public.disparos set status = 'agendado', agendado_para = p_quando, aprovado_por = (select auth.uid()), atualizado_em = now() where id = p_id;
  perform privado.auditar(d.ies_id, 'disparo.agendar', 'ies', d.ies_id::text, jsonb_build_object('disparo_id', p_id, 'quando', p_quando));
  return jsonb_build_object('id', p_id, 'status', 'agendado');
end $$;

create or replace function public.rpc_cancelar_disparo(p_id bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.disparos;
begin
  select * into d from public.disparos where id = p_id for update;
  if not found then perform privado.erro_http(404, 'P0002', 'Disparo não encontrado'); end if;
  perform privado.autorizar(d.ies_id, 'marketing.gerir');
  if d.status not in ('rascunho','agendado') then raise exception 'Disparo já gerado: cancele as mensagens pendentes na caixa de saída' using errcode = '22023'; end if;
  update public.disparos set status = 'cancelado', atualizado_em = now() where id = p_id;
  perform privado.auditar(d.ies_id, 'disparo.cancelar', 'ies', d.ies_id::text, jsonb_build_object('disparo_id', p_id));
  return jsonb_build_object('id', p_id, 'status', 'cancelado');
end $$;

create or replace function privado.auto_disparos(p_ies bigint) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare d public.disparos; s public.segmentos; x record; st text; n int; b int; tot_d int := 0; tot_m int := 0;
begin
  for d in select * from public.disparos where ies_id = p_ies and status = 'agendado' and agendado_para <= now() for update skip locked loop
    select * into s from public.segmentos where id = d.segmento_id;
    n := 0; b := 0;
    for x in select * from privado.segmento_ops(p_ies, s.filtro) loop
      st := privado.enfileirar(x.oportunidade_id, d.canal, d.assunto, d.corpo, 'disparo', d.id, null);
      if st = 'bloqueada' then b := b + 1; else n := n + 1; end if;
    end loop;
    update public.disparos set status = 'gerado', gerados = n, bloqueados = b, gerado_em = now() where id = d.id;
    tot_d := tot_d + 1; tot_m := tot_m + n;
  end loop;
  return jsonb_build_object('disparos', tot_d, 'mensagens', tot_m);
end $$;

-- ---------------------------------------------------------------- fluxos de nutrição
create or replace function privado.validar_passos(p jsonb) returns jsonb
language plpgsql immutable set search_path = '' as $$
declare x jsonb; ult int := -1; out jsonb := '[]'::jsonb;
begin
  if p is null or jsonb_typeof(p) <> 'array' or jsonb_array_length(p) not between 1 and 12 then raise exception 'Fluxo: 1 a 12 passos' using errcode = '22023'; end if;
  for x in select * from jsonb_array_elements(p) loop
    if (x->>'dia')::int is null or (x->>'dia')::int not between 0 and 365 or (x->>'dia')::int <= ult then
      raise exception 'Dias dos passos: de 0 a 365, em ordem crescente' using errcode = '22023'; end if;
    if x->>'canal' not in ('email','whatsapp') then raise exception 'Canal do passo: e-mail ou WhatsApp' using errcode = '22023'; end if;
    if length(coalesce(trim(x->>'corpo'), '')) not between 10 and 4000 then raise exception 'Texto do passo: 10 a 4000 caracteres' using errcode = '22023'; end if;
    if x->>'canal' = 'email' and length(coalesce(trim(x->>'assunto'), '')) < 3 then raise exception 'Passo por e-mail precisa de assunto' using errcode = '22023'; end if;
    ult := (x->>'dia')::int;
    out := out || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('dia', ult, 'canal', x->>'canal', 'assunto', nullif(left(trim(x->>'assunto'), 150), ''), 'corpo', trim(x->>'corpo'))));
  end loop;
  return out;
end $$;

create or replace function public.rpc_fluxos(p_ies bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform privado.autorizar(p_ies, 'marketing.gerir');
  return (select coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'nome', f.nome, 'segmento_id', f.segmento_id, 'segmento', s.nome, 'passos', f.passos,
      'ativo', f.ativo, 'ativado_por', privado.nome_usuario(f.ativado_por), 'atualizado_em', f.atualizado_em,
      'inscricoes', (select jsonb_object_agg(status, n) from (select i.status, count(*) n from public.fluxo_inscricoes i where i.fluxo_id = f.id group by 1) x),
      'mensagens', (select jsonb_object_agg(status, n) from (select m.status, count(*) n from public.mensagens m where m.fluxo_id = f.id group by 1) y))
      order by f.nome), '[]'::jsonb)
    from public.fluxos_nutricao f join public.segmentos s on s.id = f.segmento_id where f.ies_id = p_ies);
end $$;

create or replace function public.rpc_salvar_fluxo(p_ies bigint, p_dados jsonb, p_id bigint default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_id bigint; v_passos jsonb := privado.validar_passos(p_dados->'passos');
begin
  perform privado.autorizar(p_ies, 'marketing.gerir');
  if not exists (select 1 from public.segmentos where id = (p_dados->>'segmento_id')::bigint and ies_id = p_ies) then raise exception 'Escolha um segmento' using errcode = '22023'; end if;
  if p_id is null then
    insert into public.fluxos_nutricao(ies_id, nome, segmento_id, passos, criado_por) values (p_ies, trim(p_dados->>'nome'), (p_dados->>'segmento_id')::bigint, v_passos, (select auth.uid()))
    returning id into v_id;
  else
    update public.fluxos_nutricao set nome = trim(p_dados->>'nome'), segmento_id = (p_dados->>'segmento_id')::bigint, passos = v_passos, atualizado_em = now()
     where id = p_id and ies_id = p_ies and not ativo returning id into v_id;
    if v_id is null then raise exception 'Desative o fluxo antes de editar' using errcode = '22023'; end if;
  end if;
  perform privado.auditar(p_ies, 'fluxo.salvar', 'ies', p_ies::text, jsonb_build_object('fluxo_id', v_id, 'passos', jsonb_array_length(v_passos)));
  return jsonb_build_object('id', v_id);
end $$;

create or replace function public.rpc_ativar_fluxo(p_id bigint, p_ativo boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare f public.fluxos_nutricao;
begin
  select * into f from public.fluxos_nutricao where id = p_id for update;
  if not found then perform privado.erro_http(404, 'P0002', 'Fluxo não encontrado'); end if;
  perform privado.autorizar(f.ies_id, 'marketing.aprovar');
  update public.fluxos_nutricao set ativo = p_ativo, ativado_por = case when p_ativo then (select auth.uid()) else ativado_por end, atualizado_em = now() where id = p_id;
  if not p_ativo then
    update public.fluxo_inscricoes set status = 'interrompida', motivo = 'fluxo desativado', atualizado_em = now() where fluxo_id = p_id and status = 'ativa';
  end if;
  perform privado.auditar(f.ies_id, 'fluxo.ativar', 'ies', f.ies_id::text, jsonb_build_object('fluxo_id', p_id, 'ativo', p_ativo));
  return jsonb_build_object('id', p_id, 'ativo', p_ativo);
end $$;

-- Inscreve quem entrou no segmento; envia o passo devido; para com resposta, avanço de etapa ou descadastro em todos os canais.
create or replace function privado.auto_nutricao(p_ies bigint) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare f public.fluxos_nutricao; s public.segmentos; i record; v_passo jsonb; n_ins int := 0; n_msg int := 0; n_par int := 0; n_fim int := 0; v_motivo text;
begin
  for f in select * from public.fluxos_nutricao where ies_id = p_ies and ativo loop
    select * into s from public.segmentos where id = f.segmento_id;
    insert into public.fluxo_inscricoes(fluxo_id, oportunidade_id, ies_id)
    select f.id, z.oportunidade_id, p_ies from privado.segmento_ops(p_ies, s.filtro) z
     where z.oportunidade_id in (select id from public.oportunidades where etapa in ('novo','contato','inscrito','perdido'))
    on conflict do nothing;
    get diagnostics n_ins = row_count;
    for i in select fi.*, o.etapa, o.pessoa_id from public.fluxo_inscricoes fi join public.oportunidades o on o.id = fi.oportunidade_id
              where fi.fluxo_id = f.id and fi.status = 'ativa' limit 2000 loop
      v_motivo := case
        when exists (select 1 from public.interacoes x where x.oportunidade_id = i.oportunidade_id and x.direcao = 'entrada' and x.em > i.inicio_em) then 'candidato respondeu'
        when i.etapa in ('pre_matricula','matricula_comercial','confirmado','cancelado') then 'avançou para ' || i.etapa
        when exists (select 1 from public.pessoas p where p.id = i.pessoa_id and (p.anonimizada_em is not null or (p.optout_email and p.optout_whatsapp))) then 'descadastro'
        when exists (select 1 from public.oportunidades o where o.id = i.oportunidade_id and o.humano_solicitado_em is not null) then 'atendimento humano' end;
      if v_motivo is not null then
        update public.fluxo_inscricoes set status = 'interrompida', motivo = v_motivo, atualizado_em = now() where fluxo_id = f.id and oportunidade_id = i.oportunidade_id;
        n_par := n_par + 1; continue;
      end if;
      if i.passo >= jsonb_array_length(f.passos) then
        update public.fluxo_inscricoes set status = 'concluida', atualizado_em = now() where fluxo_id = f.id and oportunidade_id = i.oportunidade_id;
        n_fim := n_fim + 1; continue;
      end if;
      v_passo := f.passos->i.passo;
      if i.inicio_em + make_interval(days => (v_passo->>'dia')::int) <= now() then
        perform privado.enfileirar(i.oportunidade_id, v_passo->>'canal', v_passo->>'assunto', v_passo->>'corpo', 'fluxo', null, f.id);
        update public.fluxo_inscricoes set passo = passo + 1, atualizado_em = now() where fluxo_id = f.id and oportunidade_id = i.oportunidade_id;
        n_msg := n_msg + 1;
      end if;
    end loop;
  end loop;
  return jsonb_build_object('inscritos', n_ins, 'mensagens', n_msg, 'interrompidos', n_par, 'concluidos', n_fim);
end $$;

-- ---------------------------------------------------------------- automações: novas regras
create or replace function privado.automacoes_padrao(p_ies bigint) returns void
language sql security definer set search_path = '' as $$
  insert into public.automacoes(ies_id, codigo, ativa, parametros) values
    (p_ies, 'ciclo_maim', true, '{}'), (p_ies, 'regua', true, '{}'), (p_ies, 'expirar_propostas', true, '{}'),
    (p_ies, 'rematricula', true, '{}'), (p_ies, 'escalonar_casos', true, '{"horas_vencido": 24}'),
    (p_ies, 'casos_financeiros', true, '{"dias_atraso": 30}'), (p_ies, 'bloqueio_inadimplentes', false, '{"dias_atraso": 60}'),
    (p_ies, 'limpeza_tecnica', true, '{}'), (p_ies, 'disparos', true, '{}'), (p_ies, 'nutricao', true, '{}')
  on conflict (ies_id, codigo) do nothing;
$$;

create or replace function privado.executar_automacoes(p_ies bigint default null, p_origem text default 'agendador') returns jsonb
language plpgsql security definer set search_path = '' as $$
declare i record; a public.automacoes; r jsonb; tudo jsonb := '{}'::jsonb; por_ies jsonb; ex bigint; mudou boolean;
begin
  for i in select id from public.ies where status = 'ativa' and (p_ies is null or id = p_ies) loop
    perform privado.automacoes_padrao(i.id);
    insert into public.automacoes_execucoes(ies_id, origem, inicio) values (i.id, p_origem, clock_timestamp()) returning id into ex;
    por_ies := '{}'::jsonb; mudou := false;
    for a in select * from public.automacoes where ies_id = i.id and ativa order by codigo loop
      begin
        r := case a.codigo
          when 'ciclo_maim' then privado.auto_ciclo_maim(i.id)
          when 'regua' then privado.auto_regua(i.id)
          when 'expirar_propostas' then privado.auto_expirar_propostas(i.id)
          when 'rematricula' then privado.auto_rematricula(i.id)
          when 'escalonar_casos' then privado.auto_escalonar_casos(i.id, coalesce((a.parametros->>'horas_vencido')::int, 24))
          when 'casos_financeiros' then privado.auto_casos_financeiros(i.id, coalesce((a.parametros->>'dias_atraso')::int, 30))
          when 'bloqueio_inadimplentes' then privado.auto_bloqueio_inadimplentes(i.id, coalesce((a.parametros->>'dias_atraso')::int, 60))
          when 'limpeza_tecnica' then privado.auto_limpeza(i.id)
          when 'disparos' then privado.auto_disparos(i.id)
          when 'nutricao' then privado.auto_nutricao(i.id) end;
      exception when others then r := jsonb_build_object('erro', sqlerrm);
      end;
      update public.automacoes set ultima_execucao = now(), ultimo_resultado = r where ies_id = i.id and codigo = a.codigo;
      por_ies := por_ies || jsonb_build_object(a.codigo, r);
      if exists (select 1 from jsonb_each(r) e where e.key = 'erro' or (jsonb_typeof(e.value) = 'number' and (e.value)::text <> '0')) then mudou := true; end if;
    end loop;
    update public.automacoes_execucoes set fim = clock_timestamp(), resultado = por_ies where id = ex;
    if mudou or p_origem = 'manual' then perform privado.auditar(i.id, 'automacao.executar', 'ies', i.id::text, jsonb_build_object('origem', p_origem, 'resultado', por_ies)); end if;
    tudo := tudo || jsonb_build_object(i.id::text, por_ies);
  end loop;
  delete from public.automacoes_execucoes where inicio < now() - interval '90 days';
  return tudo;
end $$;
select privado.automacoes_padrao(id) from public.ies;

-- ---------------------------------------------------------------- configuração de envio e caixa de saída (tela)
create or replace function public.rpc_envios(p_ies bigint, p_status text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare i public.ies;
begin
  perform privado.autorizar(p_ies, 'marketing.gerir');
  select * into i from public.ies where id = p_ies;
  return jsonb_build_object('envio_modo', i.envio_modo, 'janela_envio', i.janela_envio, 'compartilhar_conversoes', i.compartilhar_conversoes,
    'contagem', (select coalesce(jsonb_object_agg(status, n), '{}'::jsonb) from (select status, count(*) n from public.mensagens where ies_id = p_ies and criado_em > now() - interval '30 days' group by 1) x),
    'descadastros_30d', (select count(*) from public.auditoria where ies_id = p_ies and acao in ('titular.optout','portal.optout','descadastro.link') and em > now() - interval '30 days'),
    'mensagens', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'canal', m.canal, 'destino', m.destino_mascarado, 'assunto', m.assunto,
        'corpo', left(m.corpo, 300), 'status', m.status, 'motivo', m.motivo, 'origem', m.origem, 'criado_em', m.criado_em, 'enviada_em', m.enviada_em, 'erro', m.erro)
        order by m.id desc), '[]'::jsonb)
      from (select * from public.mensagens where ies_id = p_ies and (p_status is null or status = p_status) order by id desc limit 100) m));
end $$;

create or replace function public.rpc_configurar_envios(p_ies bigint, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare j jsonb := p_dados->'janela_envio';
begin
  perform privado.autorizar(p_ies, 'marketing.aprovar');
  if p_dados ? 'envio_modo' and p_dados->>'envio_modo' not in ('simulacao','integrador') then raise exception 'Modo de envio inválido' using errcode = '22023'; end if;
  if j is not null and (coalesce(j->>'inicio', '') !~ '^([01]\d|2[0-3]):[0-5]\d$' or coalesce(j->>'fim', '') !~ '^([01]\d|2[0-3]):[0-5]\d$'
     or (j->>'inicio') >= (j->>'fim') or jsonb_typeof(j->'dias') <> 'array'
     or exists (select 1 from jsonb_array_elements_text(j->'dias') d where d !~ '^[0-6]$')) then
    raise exception 'Janela: início e fim em HH:MM (início antes do fim) e dias de 0 (domingo) a 6 (sábado)' using errcode = '22023'; end if;
  update public.ies set envio_modo = coalesce(p_dados->>'envio_modo', envio_modo),
    janela_envio = coalesce(case when j is null then null else jsonb_build_object('inicio', j->>'inicio', 'fim', j->>'fim', 'dias', j->'dias') end, janela_envio),
    compartilhar_conversoes = coalesce((p_dados->>'compartilhar_conversoes')::boolean, compartilhar_conversoes)
   where id = p_ies;
  perform privado.auditar(p_ies, 'envios.configurar', 'ies', p_ies::text, p_dados);
  return (select jsonb_build_object('envio_modo', envio_modo, 'janela_envio', janela_envio, 'compartilhar_conversoes', compartilhar_conversoes) from public.ies where id = p_ies);
end $$;

-- Cancelar mensagens ainda não enviadas (pendentes) de uma origem: disparo, fluxo ou todas.
create or replace function public.rpc_cancelar_pendentes(p_ies bigint, p_disparo bigint default null, p_fluxo bigint default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  perform privado.autorizar(p_ies, 'marketing.aprovar');
  update public.mensagens set status = 'bloqueada', motivo = 'Cancelada pela instituição antes do envio'
   where ies_id = p_ies and status = 'pendente' and (p_disparo is null or disparo_id = p_disparo) and (p_fluxo is null or fluxo_id = p_fluxo);
  get diagnostics n = row_count;
  perform privado.auditar(p_ies, 'envios.cancelar', 'ies', p_ies::text, jsonb_build_object('disparo_id', p_disparo, 'fluxo_id', p_fluxo, 'canceladas', n));
  return jsonb_build_object('canceladas', n);
end $$;

-- permissões desta parte
do $$ declare f record; begin
  for f in select p.oid::regprocedure a from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'privado' and p.proname = any (array['bloqueio_canal', 'render', 'enfileirar', 'auto_regua', 'auto_disparos', 'validar_passos', 'auto_nutricao', 'automacoes_padrao', 'executar_automacoes']) loop
    execute format('revoke execute on function %s from public, anon', f.a);
  end loop;
end $$;
revoke execute on all functions in schema public from public, anon;
do $$ declare f record; begin
  for f in select p.oid::regprocedure a from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname = any (array['rpc_disparos', 'rpc_salvar_disparo', 'rpc_agendar_disparo', 'rpc_cancelar_disparo', 'rpc_fluxos', 'rpc_salvar_fluxo', 'rpc_ativar_fluxo', 'rpc_envios', 'rpc_configurar_envios', 'rpc_cancelar_pendentes']) loop
    execute format('grant execute on function %s to authenticated', f.a);
  end loop;
end $$;
select privado.conceder_publico();

commit;
