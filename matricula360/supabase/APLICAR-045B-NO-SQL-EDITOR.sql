-- Matrícula 360° — migração 45 (vídeos para o candidato), PARTE B de 2: automação de boas-vindas e demonstração.
-- Para o SQL Editor do projeto jbimijcvvekomovodfze. Requer a PARTE A da migração 045 já aplicada.
-- CONFIRA o projeto na URL antes de executar. Idempotente. Transação única. A última linha deve ser commit;
begin;
-- (continuação da migração 045)
-- ================================================================ automação e demonstração
-- Vídeos de boas-vindas: lead novo recebe o institucional; passado o intervalo, o vídeo do curso (coordenação primeiro).
create or replace function privado.auto_videos(p_ies bigint, p_horas int) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare i public.ies; o record; v bigint; n_inst int := 0; n_curso int := 0; n_bloq int := 0; r jsonb; canal text; v_desde timestamptz;
begin
  select * into i from public.ies where id = p_ies;
  -- só leads que chegaram depois de a automação ser ligada (nada de disparo em massa para a base antiga), até 7 dias
  select greatest(now() - interval '7 days', coalesce(alterada_em, '-infinity')) into v_desde from public.automacoes where ies_id = p_ies and codigo = 'videos';
  if i.videos_link_rastreado and i.endereco_publico is null then return jsonb_build_object('sem_endereco_publico', 1); end if;
  for o in select x.id, x.curso_id from public.oportunidades x join public.pessoas p on p.id = x.pessoa_id
            where x.ies_id = p_ies and x.etapa in ('novo','contato','inscrito') and x.criado_em > coalesce(v_desde, now() - interval '7 days') and p.anonimizada_em is null
              and (select count(*) from public.videos_envios e where e.oportunidade_id = x.id and e.enviado_em > now() - interval '24 hours') = 0
            order by x.id limit 300 loop
    canal := case when privado.bloqueio_canal(o.id, 'whatsapp') is null then 'whatsapp' when privado.bloqueio_canal(o.id, 'email') is null then 'email' end;
    if canal is null then n_bloq := n_bloq + 1; continue; end if;
    v := null;
    if not exists (select 1 from public.videos_envios e join public.videos w on w.id = e.video_id where e.oportunidade_id = o.id and w.tipo = 'institucional') then
      select id into v from public.videos where ies_id = p_ies and ativo and aprovado_em is not null and tipo = 'institucional' order by ordem, id limit 1;
      if v is not null then
        begin r := privado.video_enviar(o.id, v, canal, 'automacao', null); n_inst := n_inst + 1;
        exception when others then n_bloq := n_bloq + 1; end;
        continue;
      end if;
    end if;
    if not exists (select 1 from public.videos_envios e join public.videos w on w.id = e.video_id where e.oportunidade_id = o.id and w.curso_id is not null)
       and not exists (select 1 from public.videos_envios e where e.oportunidade_id = o.id and e.enviado_em > now() - make_interval(hours => p_horas)) then
      select id into v from public.videos where ies_id = p_ies and ativo and aprovado_em is not null and curso_id = o.curso_id
       order by case tipo when 'coordenador' then 0 when 'curso' then 1 else 2 end, ordem, id limit 1;
      if v is not null then
        begin r := privado.video_enviar(o.id, v, canal, 'automacao', null); n_curso := n_curso + 1;
        exception when others then n_bloq := n_bloq + 1; end;
      end if;
    end if;
  end loop;
  return jsonb_build_object('institucionais', n_inst, 'do_curso', n_curso, 'bloqueados', n_bloq);
end $$;

do $$ begin
  alter table public.automacoes drop constraint if exists automacoes_codigo_check;
  alter table public.automacoes add constraint automacoes_codigo_check check (codigo in ('ciclo_maim','regua','expirar_propostas','rematricula',
    'escalonar_casos','casos_financeiros','bloqueio_inadimplentes','limpeza_tecnica','disparos','nutricao','reputacao','videos'));
end $$;

create or replace function privado.automacoes_padrao(p_ies bigint) returns void
language sql security definer set search_path = '' as $$
  insert into public.automacoes(ies_id, codigo, ativa, parametros) values
    (p_ies, 'ciclo_maim', true, '{}'), (p_ies, 'regua', true, '{}'), (p_ies, 'expirar_propostas', true, '{}'),
    (p_ies, 'rematricula', true, '{}'), (p_ies, 'escalonar_casos', true, '{"horas_vencido": 24}'),
    (p_ies, 'casos_financeiros', true, '{"dias_atraso": 30}'), (p_ies, 'bloqueio_inadimplentes', false, '{"dias_atraso": 60}'),
    (p_ies, 'limpeza_tecnica', true, '{}'), (p_ies, 'disparos', true, '{}'), (p_ies, 'nutricao', true, '{}'), (p_ies, 'reputacao', true, '{}'),
    (p_ies, 'videos', false, '{"horas_curso": 24}')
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
          when 'nutricao' then privado.auto_nutricao(i.id)
          when 'reputacao' then privado.auto_reputacao(i.id)
          when 'videos' then privado.auto_videos(i.id, least(greatest(coalesce((a.parametros->>'horas_curso')::int, 24), 1), 720)) end;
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

-- Parâmetro novo (horas_curso) aceito na configuração das automações.
create or replace function public.rpc_configurar_automacao(p_ies bigint, p_codigo text, p_ativa boolean, p_parametros jsonb default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v text;
begin
  perform privado.autorizar(p_ies, 'automacao.gerir');
  perform privado.automacoes_padrao(p_ies);
  if p_parametros is not null then
    for v in select jsonb_object_keys(p_parametros) loop
      if v not in ('dias_atraso','horas_vencido','horas_curso') or jsonb_typeof(p_parametros->v) <> 'number' or (p_parametros->>v)::int not between 1 and 365 then
        raise exception 'Parâmetro inválido: %', v using errcode = '22023'; end if;
    end loop;
  end if;
  update public.automacoes set ativa = p_ativa, parametros = coalesce(p_parametros, parametros), alterada_por = (select auth.uid()), alterada_em = now()
   where ies_id = p_ies and codigo = p_codigo;
  if not found then perform privado.erro_http(404, 'P0002', 'Automação não encontrada'); end if;
  perform privado.auditar(p_ies, 'automacao.configurar', 'ies', p_ies::text, jsonb_build_object('codigo', p_codigo, 'ativa', p_ativa, 'parametros', p_parametros));
  return jsonb_build_object('codigo', p_codigo, 'ativa', p_ativa);
end $$;

-- Demonstração: vídeos fictícios (link exemplo.invalid, a página pública avisa que é fictício), envios e aberturas fictícios.
-- Os vídeos ficam ao restaurar a demonstração (o apresentador pode trocar por links reais); os envios são recriados.
create or replace function privado.semear_demo_videos(p_ies bigint, p_usuario uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare c record; o record; v_inst bigint; v bigint; n_env int := 0; k int := 0;
begin
  if not exists (select 1 from public.videos where ies_id = p_ies) then
    insert into public.videos(ies_id, tipo, titulo, descricao, url, plataforma, duracao_seg, autorizacao_imagem, autorizacao_registro, ordem, aprovado_por, aprovado_em, criado_por, atualizado_por)
    values (p_ies, 'institucional', 'Conheça a instituição em 2 minutos (fictício)', 'Campus, laboratórios, biblioteca e apoio ao aluno.',
            'https://exemplo.invalid/videos/institucional', 'outro', 120, true, 'Demonstração: autorização fictícia', 0, p_usuario, now(), p_usuario, p_usuario),
           (p_ies, 'processo_seletivo', 'Como funciona o ingresso (fictício)', 'Vestibular, ENEM, transferência e documentos.',
            'https://exemplo.invalid/videos/ingresso', 'outro', 90, false, null, 1, p_usuario, now(), p_usuario, p_usuario);
    for c in select id, nome from public.cursos where ies_id = p_ies order by id limit 4 loop
      k := k + 1;
      insert into public.videos(ies_id, curso_id, tipo, titulo, descricao, url, plataforma, duracao_seg, apresentador, autorizacao_imagem, autorizacao_registro,
                                ordem, aprovado_por, aprovado_em, criado_por, atualizado_por)
      values (p_ies, c.id, 'coordenador', 'Recado da coordenação de ' || c.nome || ' (fictício)', 'A coordenação apresenta o curso, a rotina e o campo de atuação.',
              'https://exemplo.invalid/videos/curso-' || c.id, 'outro', 75 + 15 * k, 'Coordenação de ' || c.nome || ' (fictícia)', true,
              'Demonstração: autorização fictícia', 0, p_usuario, now(), p_usuario, p_usuario);
    end loop;
  end if;
  select id into v_inst from public.videos where ies_id = p_ies and tipo = 'institucional' and ativo and aprovado_em is not null order by ordem, id limit 1;
  for o in select x.id, x.curso_id, x.criado_em, row_number() over (order by x.id) rn from public.oportunidades x
            where x.ies_id = p_ies and x.etapa in ('contato','inscrito','pre_matricula') order by x.id limit 24 loop
    if v_inst is not null then
      insert into public.videos_envios(ies_id, video_id, oportunidade_id, canal, origem, usuario_id, token_hash, status, enviado_em, primeiro_clique_em, cliques)
      values (p_ies, v_inst, o.id, 'whatsapp', case when o.rn % 3 = 0 then 'agente' else 'automacao' end, null, privado.hash_token(privado.novo_token()), 'simulada',
              greatest(o.criado_em, now() - interval '20 days') + interval '2 hours',
              case when o.rn % 5 <> 0 then greatest(o.criado_em, now() - interval '20 days') + interval '5 hours' end, case when o.rn % 5 <> 0 then 1 + (o.rn % 3)::int else 0 end);
      n_env := n_env + 1;
    end if;
    select id into v from public.videos where ies_id = p_ies and curso_id = o.curso_id and ativo and aprovado_em is not null order by ordem, id limit 1;
    if v is not null and o.rn % 2 = 0 then
      insert into public.videos_envios(ies_id, video_id, oportunidade_id, canal, origem, usuario_id, token_hash, status, enviado_em, primeiro_clique_em, cliques)
      values (p_ies, v, o.id, 'manual', 'equipe', p_usuario, privado.hash_token(privado.novo_token()), 'registrado',
              greatest(o.criado_em, now() - interval '20 days') + interval '1 day 3 hours',
              case when o.rn % 4 <> 0 then greatest(o.criado_em, now() - interval '20 days') + interval '1 day 6 hours' end, case when o.rn % 4 <> 0 then 1 else 0 end);
      n_env := n_env + 1;
    end if;
  end loop;
  return jsonb_build_object('videos_envios', n_env);
end $$;

-- Limpeza da demonstração: igual à migração 39, mantendo a biblioteca de vídeos.
create or replace function privado.limpar_demo(p_ies bigint) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare t text; n int; total int := 0; passe int; restam int; manter constant text[] := array['ies','campus','cursos','escopos','usuarios','matriz_permissoes','auditoria',
  'convites','convites_usos','automacoes','trilhas_intervencao','documentos_exigidos','contratos_modelo','modelos_mensagem','integracoes','formularios',
  'funis','funil_versoes','funil_etapas','funil_cadencias','funil_metas','trilhas','modulos','rubricas','rubrica_criterios','cenarios','avaliacoes','pdis','progresso_modulos',
  'planos','objetivos','acoes','concorrencia','protocolos','chaves_integracao','videos'];
begin
  if not coalesce((select demonstracao from public.ies where id = p_ies), false) then raise exception 'Só IES de demonstração podem ser restauradas' using errcode = '42501'; end if;
  update public.oportunidades set recuperada_de = null, egresso_origem_id = null, visita_id = null, campanha_id = null, indicacao_id = null where ies_id = p_ies;
  delete from public.casos_eventos where caso_id in (select id from public.casos where ies_id = p_ies);
  delete from public.documentos_conteudo where documento_id in (select id from public.documentos where ies_id = p_ies);
  delete from public.respostas_pesquisa where pesquisa_id in (select id from public.pesquisas where ies_id = p_ies)
     or oportunidade_id in (select id from public.oportunidades where ies_id = p_ies);
  delete from public.validacoes where oportunidade_id in (select id from public.oportunidades where ies_id = p_ies);
  delete from public.visitas_pagina where pagina_id in (select id from public.paginas_captacao where ies_id = p_ies);
  delete from public.mensagens_eventos where mensagem_id in (select id from public.mensagens where ies_id = p_ies);
  for passe in 1..20 loop
    restam := 0;
    for t in select c.table_name::text from information_schema.columns c join pg_tables p on p.schemaname = 'public' and p.tablename = c.table_name
              where c.table_schema = 'public' and c.column_name = 'ies_id' and not (c.table_name::text = any (manter)) order by c.table_name loop
      begin
        execute format('delete from public.%I where ies_id = $1', t) using p_ies;
        get diagnostics n = row_count; total := total + n;
      exception when foreign_key_violation then restam := restam + 1;
      end;
    end loop;
    exit when restam = 0;
  end loop;
  if restam > 0 then raise exception 'Não foi possível limpar a demonstração por completo (dependências restantes)'; end if;
  return jsonb_build_object('registros_apagados', total);
end $$;

create or replace function public.rpc_master_criar_demo(p_nome text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ies bigint; r jsonb;
begin
  perform privado.exigir_usuario();
  if not privado.eh_master() then raise exception 'Operação restrita ao Master' using errcode = '42501'; end if;
  v_ies := (public.rpc_provisionar_ies(coalesce(nullif(trim(p_nome), ''), 'Instituição de Demonstração (fictícia)'), 'completo', 'Campus Demonstração',
    '[{"nome":"Direito","turno":"noturno","modalidade":"presencial","mensalidade_centavos":129000,"desconto_max_pct":30},
      {"nome":"Administração","turno":"noturno","modalidade":"presencial","mensalidade_centavos":89000,"desconto_max_pct":30},
      {"nome":"Psicologia","turno":"matutino","modalidade":"presencial","mensalidade_centavos":119000,"desconto_max_pct":25},
      {"nome":"Enfermagem","turno":"noturno","modalidade":"presencial","mensalidade_centavos":105000,"desconto_max_pct":25},
      {"nome":"Gestão de RH","turno":"ead","modalidade":"ead","mensalidade_centavos":32000,"desconto_max_pct":40}]'::jsonb)->>'id')::bigint;
  update public.ies set demonstracao = true where id = v_ies;
  r := privado.semear_demo(v_ies, (select auth.uid()));
  r := r || privado.semear_demo_extra(v_ies, (select auth.uid()));
  r := r || privado.semear_demo_reputacao(v_ies, (select auth.uid()));
  r := r || privado.semear_demo_videos(v_ies, (select auth.uid()));
  perform privado.auditar(v_ies, 'demo.criar', 'ies', v_ies::text, r);
  return jsonb_build_object('ies_id', v_ies) || r;
end $$;

create or replace function public.rpc_restaurar_demo(p_ies bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare a jsonb; r jsonb;
begin
  perform privado.exigir_usuario();
  if not (privado.eh_master() or privado.tem_acesso_ies(p_ies, array['gestor'])) then perform privado.erro_http(404, 'P0002', 'Não encontrado'); end if;
  if not coalesce((select demonstracao from public.ies where id = p_ies), false) then raise exception 'Só IES de demonstração podem ser restauradas' using errcode = '42501'; end if;
  a := privado.limpar_demo(p_ies);
  r := privado.semear_demo(p_ies, (select auth.uid()));
  r := r || privado.semear_demo_extra(p_ies, (select auth.uid()));
  r := r || privado.semear_demo_reputacao(p_ies, (select auth.uid()));
  r := r || privado.semear_demo_videos(p_ies, (select auth.uid()));
  perform privado.auditar(p_ies, 'demo.restaurar', 'ies', p_ies::text, a || r);
  return a || r;
end $$;

-- Demonstrações existentes: só acrescenta os vídeos e os envios (o movimento atual fica).
do $$ declare i record; v_master uuid := (select id from public.usuarios where master and revogado_em is null order by id limit 1); begin
  if v_master is null then return; end if;
  for i in select id from public.ies where demonstracao and not exists (select 1 from public.videos v where v.ies_id = ies.id) loop
    perform privado.semear_demo_videos(i.id, v_master);
  end loop;
end $$;

revoke execute on function privado.video_plataforma(text), privado.video_mensagem_padrao(text), privado.videos_op(bigint, boolean),
  privado.video_enviar(bigint, bigint, text, text, uuid), privado.auto_videos(bigint, int), privado.automacoes_padrao(bigint),
  privado.executar_automacoes(bigint, text), privado.semear_demo_videos(bigint, uuid), privado.limpar_demo(bigint) from public, anon, authenticated;
revoke execute on all functions in schema public from public, anon;
grant execute on function public.rpc_videos(bigint), public.rpc_salvar_video(bigint, jsonb, bigint), public.rpc_aprovar_video(bigint, boolean),
  public.rpc_configurar_videos(bigint, text, boolean), public.rpc_videos_op(bigint), public.rpc_enviar_video(bigint, bigint, text),
  public.rpc_master_criar_demo(text), public.rpc_restaurar_demo(bigint), public.rpc_configurar_automacao(bigint, text, boolean, jsonb) to authenticated;
select privado.conceder_publico();

commit;
