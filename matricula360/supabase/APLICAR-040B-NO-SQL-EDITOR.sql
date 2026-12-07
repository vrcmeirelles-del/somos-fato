-- Matrícula 360° — migração 40, PARTE B de 2.
-- Para o SQL Editor do projeto jbimijcvvekomovodfze. Requer a PARTE A da migração 40 já aplicada.
-- CONFIRA o projeto na URL antes de executar. Idempotente. Transação única. A última linha deve ser commit;
begin;
-- (continuação da migração 40)
-- ---------------------------------------------------------------- consulta, edição, aprovação e uso
create or replace function privado.script_json(s public.scripts_venda) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', s.id, 'codigo', s.codigo, 'categoria', s.categoria, 'titulo', s.titulo, 'gatilhos', to_jsonb(s.gatilhos), 'produtos', to_jsonb(s.produtos),
    'canais', to_jsonb(s.canais), 'objetivo', s.objetivo, 'acolhimento', s.acolhimento, 'perguntas', to_jsonb(s.perguntas), 'resposta', s.resposta,
    'evidencias', s.evidencias, 'avanco', s.avanco, 'evitar', s.evitar, 'referencia', s.referencia, 'padrao', s.padrao, 'ativo', s.ativo, 'versao', s.versao,
    'aprovado', s.aprovado_em is not null, 'aprovado_por', privado.nome_usuario(s.aprovado_por), 'aprovado_em', s.aprovado_em, 'atualizado_em', s.atualizado_em,
    'usos', (select count(*) from public.scripts_usos u where u.script_id = s.id),
    'superadas', (select count(*) from public.scripts_usos u where u.script_id = s.id and u.resultado = 'superada'),
    'nao_superadas', (select count(*) from public.scripts_usos u where u.script_id = s.id and u.resultado = 'nao_superada'))
$$;

create or replace function public.rpc_scripts(p_ies bigint, p_categoria text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform privado.autorizar(p_ies, 'scripts.ver');
  return jsonb_build_object('pode_gerir', privado.eh_master() or privado.tem_acesso_ies(p_ies, array['gestor','coordenador']),
    'scripts', (select coalesce(jsonb_agg(privado.script_json(s) order by s.categoria, s.titulo), '[]'::jsonb) from public.scripts_venda s
                 where s.ies_id = p_ies and (p_categoria is null or s.categoria = p_categoria)));
end $$;

create or replace function public.rpc_salvar_script(p_ies bigint, p_dados jsonb, p_id bigint default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_id bigint; v_cod text := lower(coalesce(nullif(trim(p_dados->>'codigo'), ''), 'script-' || to_char(clock_timestamp(), 'YYYYMMDDHH24MISSMS')));
begin
  perform privado.autorizar(p_ies, 'scripts.gerir');
  if p_id is null then
    insert into public.scripts_venda(ies_id, codigo, categoria, titulo, gatilhos, produtos, canais, objetivo, acolhimento, perguntas, resposta, evidencias, avanco, evitar, referencia, criado_por, atualizado_por)
    values (p_ies, v_cod, p_dados->>'categoria', trim(p_dados->>'titulo'),
      array(select left(trim(x), 120) from jsonb_array_elements_text(coalesce(p_dados->'gatilhos', '[]')) x where trim(x) <> '' limit 12),
      coalesce(nullif(array(select jsonb_array_elements_text(p_dados->'produtos')), '{}'), array['todos']),
      coalesce(nullif(array(select jsonb_array_elements_text(p_dados->'canais')), '{}'), array['whatsapp','telefone','presencial']),
      nullif(trim(p_dados->>'objetivo'), ''), nullif(trim(p_dados->>'acolhimento'), ''),
      array(select left(trim(x), 300) from jsonb_array_elements_text(coalesce(p_dados->'perguntas', '[]')) x where trim(x) <> '' limit 8),
      trim(p_dados->>'resposta'), nullif(trim(p_dados->>'evidencias'), ''), nullif(trim(p_dados->>'avanco'), ''), nullif(trim(p_dados->>'evitar'), ''),
      nullif(trim(p_dados->>'referencia'), ''), (select auth.uid()), (select auth.uid()))
    returning id into v_id;
  else
    -- editar volta o script para "não aprovado": o agente só usa a versão aprovada
    update public.scripts_venda set categoria = p_dados->>'categoria', titulo = trim(p_dados->>'titulo'),
      gatilhos = array(select left(trim(x), 120) from jsonb_array_elements_text(coalesce(p_dados->'gatilhos', '[]')) x where trim(x) <> '' limit 12),
      produtos = coalesce(nullif(array(select jsonb_array_elements_text(p_dados->'produtos')), '{}'), array['todos']),
      canais = coalesce(nullif(array(select jsonb_array_elements_text(p_dados->'canais')), '{}'), array['whatsapp','telefone','presencial']),
      objetivo = nullif(trim(p_dados->>'objetivo'), ''), acolhimento = nullif(trim(p_dados->>'acolhimento'), ''),
      perguntas = array(select left(trim(x), 300) from jsonb_array_elements_text(coalesce(p_dados->'perguntas', '[]')) x where trim(x) <> '' limit 8),
      resposta = trim(p_dados->>'resposta'), evidencias = nullif(trim(p_dados->>'evidencias'), ''), avanco = nullif(trim(p_dados->>'avanco'), ''),
      evitar = nullif(trim(p_dados->>'evitar'), ''), referencia = nullif(trim(p_dados->>'referencia'), ''),
      ativo = coalesce((p_dados->>'ativo')::boolean, ativo), versao = versao + 1, aprovado_por = null, aprovado_em = null,
      atualizado_por = (select auth.uid()), atualizado_em = now()
     where id = p_id and ies_id = p_ies returning id into v_id;
    if v_id is null then perform privado.erro_http(404, 'P0002', 'Script não encontrado'); end if;
  end if;
  perform privado.auditar(p_ies, 'script.salvar', 'ies', p_ies::text, jsonb_build_object('script_id', v_id));
  return jsonb_build_object('id', v_id);
exception when check_violation then raise exception 'Confira categoria, título (3 a 120) e resposta (20 a 3000 caracteres)' using errcode = '22023';
end $$;

-- Aprovação pelo gestor (o agente só usa scripts aprovados). p_ids nulo = aprovar todos os ativos ainda não aprovados.
create or replace function public.rpc_aprovar_scripts(p_ies bigint, p_ids bigint[] default null, p_aprovar boolean default true)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  perform privado.autorizar(p_ies, 'scripts.gerir');
  if not (privado.eh_master() or privado.tem_acesso_ies(p_ies, array['gestor'])) then perform privado.erro_http(403, '42501', 'Só o gestor aprova scripts'); end if;
  update public.scripts_venda set aprovado_por = case when p_aprovar then (select auth.uid()) end, aprovado_em = case when p_aprovar then now() end
   where ies_id = p_ies and ativo and (p_ids is null or id = any (p_ids)) and (not p_aprovar or aprovado_em is null);
  get diagnostics n = row_count;
  perform privado.auditar(p_ies, 'script.aprovar', 'ies', p_ies::text, jsonb_build_object('quantidade', n, 'aprovar', p_aprovar));
  return jsonb_build_object('atualizados', n);
end $$;

-- Uso de um script com um candidato: registra, liga à objeção aberta da mesma categoria (ou cria) e devolve o texto pronto.
create or replace function public.rpc_usar_script(p_op bigint, p_script bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.oportunidades; s public.scripts_venda; v_obj bigint; v_uso bigint;
begin
  o := privado.carregar_op(p_op, array['comercial','gestor','coordenador']);
  select * into s from public.scripts_venda where id = p_script and ies_id = o.ies_id and ativo;
  if not found then perform privado.erro_http(404, 'P0002', 'Script não encontrado'); end if;
  select id into v_obj from public.objecoes where oportunidade_id = p_op and categoria = s.categoria and status = 'aberta' order by id desc limit 1;
  if v_obj is null then
    insert into public.objecoes(ies_id, oportunidade_id, categoria, descricao, registrado_por) values (o.ies_id, p_op, s.categoria, left('Script usado: ' || s.titulo, 500), (select auth.uid()))
    returning id into v_obj;
  end if;
  insert into public.scripts_usos(ies_id, script_id, oportunidade_id, objecao_id, usuario_id) values (o.ies_id, s.id, p_op, v_obj, (select auth.uid())) returning id into v_uso;
  perform privado.auditar(o.ies_id, 'script.usar', 'oportunidade', p_op::text, jsonb_build_object('script_id', s.id, 'objecao_id', v_obj));
  return jsonb_build_object('uso_id', v_uso, 'objecao_id', v_obj,
    'texto', privado.render(concat_ws(chr(10) || chr(10), s.acolhimento, s.resposta, s.avanco), p_op));
end $$;

-- O resultado da objeção (superada ou não) vai para os usos ligados a ela.
create or replace function privado.objecao_resultado_script() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.status is distinct from old.status and new.status in ('superada','nao_superada','aberta') then
    update public.scripts_usos set resultado = case new.status when 'aberta' then 'pendente' else new.status end where objecao_id = new.id;
  end if;
  return new;
end $$;
drop trigger if exists objecao_resultado_script on public.objecoes;
create trigger objecao_resultado_script after update of status on public.objecoes for each row execute function privado.objecao_resultado_script();

-- Registro de objeção pela equipe com as categorias novas.
create or replace function public.rpc_registrar_objecao(p_op bigint, p_categoria text, p_descricao text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.oportunidades; v_id bigint;
begin
  o := privado.carregar_op(p_op, array['comercial','gestor']);
  if p_categoria not in ('preco','horario','distancia','documentacao','concorrencia','credibilidade','tempo','familia','outra','vou_pensar','financiamento','ead_qualidade','empregabilidade') then
    raise exception 'Categoria de objeção inválida' using errcode = '22023'; end if;
  if length(coalesce(trim(p_descricao), '')) not between 3 and 500 then raise exception 'Descrição da objeção obrigatória' using errcode = '22023'; end if;
  insert into public.objecoes(ies_id, oportunidade_id, categoria, descricao, registrado_por) values (o.ies_id, p_op, p_categoria, trim(p_descricao), (select auth.uid())) returning id into v_id;
  perform privado.auditar(o.ies_id, 'objecao.registrar', 'oportunidade', p_op::text, jsonb_build_object('objecao_id', v_id, 'categoria', p_categoria));
  return jsonb_build_object('id', v_id);
end $$;

-- API do agente: scripts aprovados (por categoria), para responder objeções dentro do roteiro aprovado.
create or replace function public.rpc_api_scripts(p_chave text, p_categoria text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ies bigint := privado.api_ies(p_chave, 'agente', 'scripts');
begin
  return jsonb_build_object('regra', 'Use somente estes roteiros e a ficha oficial do curso. Complete os [colchetes] apenas com dados da ficha; se faltar o dado, diga que vai verificar e transfira.',
    'scripts', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'categoria', s.categoria, 'titulo', s.titulo, 'gatilhos', to_jsonb(s.gatilhos),
        'produtos', to_jsonb(s.produtos), 'objetivo', s.objetivo, 'acolhimento', s.acolhimento, 'perguntas', to_jsonb(s.perguntas), 'resposta', s.resposta,
        'evidencias', s.evidencias, 'avanco', s.avanco, 'evitar', s.evitar) order by s.categoria, s.id), '[]'::jsonb)
      from public.scripts_venda s where s.ies_id = v_ies and s.ativo and s.aprovado_em is not null and 'whatsapp' = any (s.canais)
        and (p_categoria is null or s.categoria = p_categoria)));
end $$;

-- Registro do agente: categorias novas e script usado (campo objecao.script_id).
create or replace function public.rpc_api_registrar(p_chave text, p_op bigint, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ies bigint := privado.api_ies(p_chave, 'agente', 'registrar'); o public.oportunidades; v_dir text := coalesce(p_dados->>'direcao', 'saida');
  v_res text := trim(coalesce(p_dados->>'resumo', '')); v_q jsonb; v_cat text; v_tipo text; v_obj bigint; feito text[] := '{}';
begin
  o := privado.api_op(v_ies, p_op);
  if v_dir not in ('entrada','saida') then raise exception 'Direção: entrada ou saida' using errcode = '22023'; end if;
  if length(v_res) > 0 then
    if length(v_res) not between 3 and 1000 then raise exception 'Resumo com 3 a 1000 caracteres' using errcode = '22023'; end if;
    insert into public.interacoes(ies_id, oportunidade_id, tipo, resumo, usuario_id, direcao, autor) values (v_ies, o.id, 'agente_ia', v_res, null, v_dir, 'agente');
    update public.oportunidades set ultima_interacao_em = now() where id = o.id;
    if v_dir = 'saida' then
      update public.tarefas set status = 'concluida', encerrada_em = now(), resultado = 'primeiro contato pelo agente comercial'
       where oportunidade_id = o.id and status = 'aberta' and tipo = 'primeiro_contato';
    end if;
    if o.etapa = 'novo' then
      update public.oportunidades set etapa = 'contato', versao = versao + 1 where id = o.id;
      perform privado.auditar(v_ies, 'oportunidade.etapa', 'oportunidade', o.id::text, jsonb_build_object('de', 'novo', 'para', 'contato', 'por', 'agente'));
    end if;
    feito := feito || 'conversa'::text;
  end if;
  if p_dados ? 'qualificacao' then v_q := privado.aplicar_qualificacao(o.id, p_dados->'qualificacao'); feito := feito || 'qualificacao'::text; end if;
  if p_dados ? 'objecao' then
    v_cat := coalesce(p_dados#>>'{objecao,categoria}', 'outra');
    if v_cat not in ('preco','horario','distancia','documentacao','concorrencia','credibilidade','tempo','familia','outra','vou_pensar','financiamento','ead_qualidade','empregabilidade') then v_cat := 'outra'; end if;
    insert into public.objecoes(ies_id, oportunidade_id, categoria, descricao, registrado_por)
    values (v_ies, o.id, v_cat, left(coalesce(nullif(trim(p_dados#>>'{objecao,descricao}'), ''), 'registrada pelo agente'), 500), null)
    returning id into v_obj;
    -- script usado pelo agente (aprovado e da mesma instituição): entra na taxa de superação
    if (p_dados#>>'{objecao,script_id}') ~ '^\d+$' and exists (select 1 from public.scripts_venda s where s.id = (p_dados#>>'{objecao,script_id}')::bigint
                                                                and s.ies_id = v_ies and s.aprovado_em is not null) then
      insert into public.scripts_usos(ies_id, script_id, oportunidade_id, objecao_id, autor) values (v_ies, (p_dados#>>'{objecao,script_id}')::bigint, o.id, v_obj, 'agente');
      feito := feito || 'script'::text;
    end if;
    feito := feito || 'objecao'::text;
  end if;
  if p_dados ? 'transferir' then
    if length(coalesce(trim(p_dados#>>'{transferir,motivo}'), '')) < 3 then raise exception 'Motivo da transferência obrigatório' using errcode = '22023'; end if;
    update public.oportunidades set humano_solicitado_em = now() where id = o.id;
    -- tarefa compatível com a etapa; se já houver uma aberta do mesmo tipo, só antecipa o prazo
    v_tipo := case o.etapa when 'novo' then 'primeiro_contato' when 'matricula_comercial' then 'agendamento' else 'follow_up' end;
    update public.tarefas set vence_em = least(vence_em, now() + interval '1 hour')
     where oportunidade_id = o.id and status = 'aberta' and tipo = v_tipo;
    if not found and o.etapa in ('novo','contato','inscrito','pre_matricula','matricula_comercial') then
    insert into public.tarefas(ies_id, oportunidade_id, tipo, canal, responsavel_id, vence_em)
    select v_ies, o.id, v_tipo, case when not p.optout_whatsapp and p.telefone is not null then 'whatsapp' when not p.optout_email and p.email is not null then 'email' else 'telefone' end,
           coalesce(o.responsavel_id, privado.distribuir(v_ies, o.curso_id)), now() + interval '1 hour'
      from public.pessoas p where p.id = o.pessoa_id;
    end if;
    perform privado.auditar(v_ies, 'agente.transferir', 'oportunidade', o.id::text, jsonb_build_object('motivo', left(p_dados#>>'{transferir,motivo}', 300)));
    feito := feito || 'transferencia'::text;
  end if;
  if coalesce((p_dados->>'descadastro')::boolean, false) then
    update public.pessoas set optout_whatsapp = true, optout_email = true where id = o.pessoa_id;
    perform privado.auditar(v_ies, 'titular.optout', 'oportunidade', o.id::text, jsonb_build_object('canais', jsonb_build_array('whatsapp','email'), 'por', 'agente'));
    feito := feito || 'descadastro'::text;
  end if;
  if p_dados ? 'perdido' then
    if o.etapa not in ('novo','contato','inscrito','pre_matricula') then raise exception 'Perda pelo agente só antes da matrícula comercial' using errcode = '22023'; end if;
    if length(coalesce(trim(p_dados#>>'{perdido,motivo}'), '')) < 3 then raise exception 'Motivo da perda obrigatório' using errcode = '22023'; end if;
    update public.oportunidades set etapa = 'perdido', motivo_perda = left(trim(p_dados#>>'{perdido,motivo}'), 300), versao = versao + 1 where id = o.id;
    update public.tarefas set status = 'cancelada', encerrada_em = now(), resultado = 'oportunidade perdida' where oportunidade_id = o.id and status = 'aberta';
    perform privado.auditar(v_ies, 'oportunidade.etapa', 'oportunidade', o.id::text, jsonb_build_object('de', o.etapa, 'para', 'perdido', 'motivo', p_dados#>>'{perdido,motivo}', 'por', 'agente'));
    feito := feito || 'perdido'::text;
  end if;
  if coalesce((p_dados->>'acolhimento')::boolean, false) then
    update public.registros_academicos set acolhido_em = coalesce(acolhido_em, now()) where oportunidade_id = o.id and o.etapa = 'confirmado';
    feito := feito || 'acolhimento'::text;
  end if;
  if cardinality(feito) = 0 then raise exception 'Nada a registrar' using errcode = '22023'; end if;
  perform privado.auditar(v_ies, 'agente.registrar', 'oportunidade', o.id::text, jsonb_build_object('itens', feito, 'direcao', v_dir));
  return jsonb_build_object('oportunidade_id', o.id, 'registrado', feito, 'etapa_comercial', privado.etapa_comercial(o.id), 'proxima_acao', privado.proxima_acao(o.id));
end $$;

revoke execute on function privado.scripts_padrao(bigint), privado.ies_scripts_padrao(), privado.script_json(public.scripts_venda), privado.objecao_resultado_script()
  from public, anon, authenticated;
revoke execute on all functions in schema public from public, anon;
grant execute on function public.rpc_scripts(bigint, text), public.rpc_salvar_script(bigint, jsonb, bigint), public.rpc_aprovar_scripts(bigint, bigint[], boolean),
  public.rpc_usar_script(bigint, bigint), public.rpc_registrar_objecao(bigint, text, text) to authenticated;
select privado.conceder_publico();

commit;
