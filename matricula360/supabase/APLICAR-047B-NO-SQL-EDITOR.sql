-- Matrícula 360° — migração 47 (alunos matriculados para a Vértice), PARTE B de 2: tela, configuração e demonstração.
-- Para o SQL Editor do projeto jbimijcvvekomovodfze. Requer a PARTE A da migração 47 já aplicada.
-- CONFIRA o projeto na URL antes de executar. Idempotente. Transação única. A última linha deve ser commit;
begin;
-- (continuação da migração 47)
-- ---------------------------------------------------------------- tela
create or replace function privado.va_resumo(e public.vertice_alunos_eventos) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', e.id, 'tipo', e.tipo, 'campos', to_jsonb(e.campos), 'origem', e.origem, 'criado_em', e.criado_em,
    'lido_em', e.lido_em, 'leituras', e.leituras, 'resultado', e.resultado, 'resultado_detalhe', e.resultado_detalhe, 'resultado_em', e.resultado_em,
    'convite_fo', e.convite_fo, 'convite_fo_em', e.convite_fo_em, 'oportunidade_id', e.oportunidade_id,
    'nome', coalesce((select case when p.anonimizada_em is null then p.nome else 'Titular com dados eliminados' end
                        from public.oportunidades o join public.pessoas p on p.id = o.pessoa_id where o.id = e.oportunidade_id), 'Registro eliminado'),
    'curso', (select c.nome || ' · ' || c.turno from public.oportunidades o join public.cursos c on c.id = o.curso_id where o.id = e.oportunidade_id),
    'codigo_vertice', (select c.codigo_vertice from public.oportunidades o join public.cursos c on c.id = o.curso_id where o.id = e.oportunidade_id),
    'tem_cpf', exists (select 1 from public.oportunidades o left join public.cadastros_candidato cc on cc.pessoa_id = o.pessoa_id
                        left join public.aceites_matricula a on a.oportunidade_id = o.id where o.id = e.oportunidade_id and coalesce(cc.cpf, a.cpf_candidato) is not null))
$$;

-- Quem vê o evento: gestor e secretaria com acesso ao curso; evento de registro eliminado, só quem tem acesso à IES.
create or replace function privado.va_ve(e public.vertice_alunos_eventos) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select privado.tem_acesso(e.ies_id, o.curso_id, array['gestor','secretaria']) from public.oportunidades o where o.id = e.oportunidade_id),
                  privado.tem_acesso_ies(e.ies_id, array['gestor','secretaria']))
$$;

create or replace function public.rpc_vertice_alunos(p_ies bigint, p_filtro text default 'todos')
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cfg public.vertice_alunos_config; v_conf boolean; desde timestamptz := now() - interval '30 days';
begin
  perform privado.autorizar(p_ies, 'vertice.ver');
  if p_filtro not in ('todos','aguardando','atencao','acolhidos','cancelados') then raise exception 'Filtro inválido' using errcode = '22023'; end if;
  select * into cfg from public.vertice_alunos_config where ies_id = p_ies;
  v_conf := privado.pode(p_ies, 'vertice.configurar');
  return jsonb_build_object(
    'pode_configurar', v_conf,
    'demonstracao', coalesce((select demonstracao from public.ies where id = p_ies), false),
    'config', jsonb_build_object('ativo', coalesce(cfg.ativo, false), 'ativado_em', cfg.ativado_em, 'contrato_declarado_em', cfg.contrato_declarado_em,
      'contrato_declarado_por', privado.nome_usuario(cfg.contrato_declarado_por),
      'chave', exists (select 1 from public.chaves_integracao k where k.ies_id = p_ies and k.revogada_em is null and 'vertice_alunos' = any (k.escopos)),
      'ultima_leitura', (select max(lido_em) from public.vertice_alunos_eventos where ies_id = p_ies)),
    'indicadores', (select jsonb_build_object(
        'efetivadas', count(*) filter (where e.tipo = 'efetivada' and e.criado_em >= desde),
        'aguardando', count(*) filter (where e.lido_em is null),
        'acolhidos', count(*) filter (where e.tipo = 'efetivada' and e.resultado = 'acolhido' and e.criado_em >= desde),
        'atencao', count(*) filter (where e.resultado in ('pendente_curso','erro')),
        'cancelados', count(*) filter (where e.tipo = 'cancelada' and e.criado_em >= desde),
        'convites', count(*) filter (where e.convite_fo is not null and e.criado_em >= desde),
        'convites_confirmados', count(*) filter (where e.convite_fo = 'confirmado' and e.criado_em >= desde))
      from public.vertice_alunos_eventos e where e.ies_id = p_ies and privado.va_ve(e)),
    'cursos', case when v_conf then (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'nome', c.nome || ' · ' || c.turno, 'campus', ca.nome,
                     'codigo_vertice', c.codigo_vertice) order by c.nome, c.turno, ca.nome), '[]'::jsonb)
                   from public.cursos c join public.campus ca on ca.id = c.campus_id where c.ies_id = p_ies) end,
    'eventos', (select coalesce(jsonb_agg(privado.va_resumo(e) order by e.id desc), '[]'::jsonb) from (
        select * from public.vertice_alunos_eventos x where x.ies_id = p_ies
           and case p_filtro when 'aguardando' then x.lido_em is null
                             when 'atencao' then x.resultado in ('pendente_curso','erro')
                             when 'acolhidos' then x.resultado = 'acolhido' and x.criado_em >= desde
                             when 'cancelados' then x.tipo in ('cancelada','removida') and x.criado_em >= desde
                             else x.criado_em >= desde or x.lido_em is null or x.resultado in ('pendente_curso','erro') end
           and privado.va_ve(x)
         order by x.id desc limit 200) e));
end $$;

-- Dados: {ativo, declaracao_contrato, cursos: [{id, codigo}], incluir_desde: 'AAAA-MM-DD'}
create or replace function public.rpc_vertice_alunos_configurar(p_ies bigint, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cfg public.vertice_alunos_config; v_ativo boolean; x jsonb; v_cod text; v_desde date; n_cursos int := 0; n_incl int := 0; o record; ligou boolean;
begin
  perform privado.autorizar(p_ies, 'vertice.configurar');
  if p_dados is null or jsonb_typeof(p_dados) <> 'object' then raise exception 'Dados inválidos' using errcode = '22023'; end if;
  insert into public.vertice_alunos_config(ies_id) values (p_ies) on conflict (ies_id) do nothing;
  select * into cfg from public.vertice_alunos_config where ies_id = p_ies for update;
  if p_dados ? 'cursos' then
    if jsonb_typeof(p_dados->'cursos') <> 'array' then raise exception 'Cursos: lista de {id, codigo}' using errcode = '22023'; end if;
    for x in select * from jsonb_array_elements(p_dados->'cursos') loop
      v_cod := nullif(trim(coalesce(x->>'codigo', '')), '');
      if v_cod is not null and v_cod !~ '^[A-Za-z0-9._-]{1,40}$' then raise exception 'Código da Vértice inválido: %', v_cod using errcode = '22023'; end if;
      update public.cursos set codigo_vertice = v_cod where id = (x->>'id')::bigint and ies_id = p_ies and codigo_vertice is distinct from v_cod;
      if not exists (select 1 from public.cursos where id = (x->>'id')::bigint and ies_id = p_ies) then raise exception 'Curso fora da instituição' using errcode = '22023'; end if;
      n_cursos := n_cursos + 1;
    end loop;
  end if;
  if coalesce((p_dados->>'declaracao_contrato')::boolean, false) and cfg.contrato_declarado_em is null then
    update public.vertice_alunos_config set contrato_declarado_por = (select auth.uid()), contrato_declarado_em = now() where ies_id = p_ies;
    cfg.contrato_declarado_em := now();
  end if;
  v_ativo := coalesce((p_dados->>'ativo')::boolean, cfg.ativo);
  if v_ativo and not cfg.ativo then
    if coalesce((select demonstracao from public.ies where id = p_ies), false) then
      perform privado.erro_http(409, '55000', 'Ambiente de demonstração: a ponte com a Vértice não é ligada');
    end if;
    if cfg.contrato_declarado_em is null then
      perform privado.erro_http(409, '55000', 'Para ligar, declare que o contrato com a Vértice cobre o compartilhamento dos dados dos alunos');
    end if;
  end if;
  ligou := v_ativo and not cfg.ativo;
  update public.vertice_alunos_config set ativo = v_ativo, ativado_em = case when ligou then now() else ativado_em end,
         atualizado_por = (select auth.uid()), atualizado_em = now() where ies_id = p_ies;
  if p_dados ? 'incluir_desde' then
    if not ligou then raise exception 'Matrículas anteriores só são incluídas ao ligar a ponte' using errcode = '22023'; end if;
    begin v_desde := (p_dados->>'incluir_desde')::date; exception when others then raise exception 'Data inválida' using errcode = '22023'; end;
    if v_desde < current_date - 180 or v_desde > current_date then raise exception 'Inclua matrículas efetivadas nos últimos 180 dias' using errcode = '22023'; end if;
    for o in select id from public.oportunidades where ies_id = p_ies and etapa = 'confirmado' and confirmada_em >= v_desde
               and not exists (select 1 from public.vertice_alunos_eventos e where e.oportunidade_id = oportunidades.id and e.tipo = 'efetivada') order by confirmada_em loop
      perform privado.va_enfileirar(o.id, 'efetivada', '{}', 'inclusao'); n_incl := n_incl + 1;
    end loop;
  end if;
  perform privado.auditar(p_ies, 'vertice.configurar', 'ies', p_ies::text, jsonb_strip_nulls(jsonb_build_object('ativo', v_ativo,
    'cursos', case when n_cursos > 0 then n_cursos end, 'incluidos', case when p_dados ? 'incluir_desde' then n_incl end,
    'contrato_declarado', case when coalesce((p_dados->>'declaracao_contrato')::boolean, false) then true end)));
  return jsonb_build_object('ativo', v_ativo, 'cursos', n_cursos, 'incluidos', n_incl);
end $$;

create or replace function public.rpc_vertice_alunos_reenviar(p_ies bigint, p_ops bigint[])
returns jsonb language plpgsql security definer set search_path = '' as $$
declare n int := 0; v bigint;
begin
  perform privado.autorizar(p_ies, 'vertice.configurar');
  if not privado.va_ativa(p_ies) then perform privado.erro_http(409, '55000', 'Ligue a ponte com a Vértice antes de reenviar'); end if;
  if p_ops is null or cardinality(p_ops) not between 1 and 200 then raise exception 'Escolha de 1 a 200 alunos' using errcode = '22023'; end if;
  for v in select id from public.oportunidades where ies_id = p_ies and etapa = 'confirmado' and id = any (p_ops) loop
    perform privado.va_enfileirar(v, 'efetivada', '{}', 'reenvio'); n := n + 1;
  end loop;
  if n = 0 then raise exception 'Nenhuma matrícula efetivada entre os escolhidos' using errcode = '22023'; end if;
  perform privado.auditar(p_ies, 'vertice.reenviar', 'ies', p_ies::text, jsonb_build_object('quantidade', n));
  return jsonb_build_object('reenviados', n);
end $$;

-- ---------------------------------------------------------------- demonstração
-- Eventos fictícios sobre as matrículas efetivadas da demonstração: acolhidos (com convite enviado ou confirmado),
-- curso sem correspondência, aluno sem CPF, aguardando leitura e um cancelamento. A ponte continua desligada.
create or replace function privado.semear_demo_vertice(p_ies bigint) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare o record; k int := 0; v_cod text; v_id bigint; t timestamptz;
begin
  insert into public.vertice_alunos_config(ies_id) values (p_ies) on conflict (ies_id) do nothing;
  update public.cursos set codigo_vertice = upper(left(regexp_replace(translate(lower(nome), 'áàâãéêíóôõúç', 'aaaaeeiooouc'), '[^a-z]', '', 'g'), 3)) || '-' || upper(left(turno, 1))
   where ies_id = p_ies and codigo_vertice is null and modalidade <> 'ead';
  for o in select x.id, x.confirmada_em, c.codigo_vertice from public.oportunidades x join public.cursos c on c.id = x.curso_id
            where x.ies_id = p_ies and x.etapa = 'confirmado' order by x.confirmada_em nulls last, x.id limit 8 loop
    k := k + 1; t := coalesce(o.confirmada_em, now() - (k || ' days')::interval);
    insert into public.vertice_alunos_eventos(ies_id, oportunidade_id, tipo, origem, criado_em, lido_em, leituras, resultado, resultado_detalhe, resultado_em, vertice_ref, convite_fo, convite_fo_em)
    values (p_ies, o.id, 'efetivada', 'demonstracao', t,
      case when k = 8 then null else t + interval '40 minutes' end, case when k = 8 then 0 else 1 end,
      case when o.codigo_vertice is null and k <> 8 then 'pendente_curso' when k = 7 then 'erro' when k = 8 then null else 'acolhido' end,
      case when o.codigo_vertice is null and k <> 8 then 'Curso sem código da Vértice (exemplo fictício)' when k = 7 then 'Aluno sem CPF no cadastro (exemplo fictício)' end,
      case when k = 8 then null else t + interval '41 minutes' end,
      case when k < 7 and o.codigo_vertice is not null then 'demo-' || o.id end,
      case when k < 7 and o.codigo_vertice is not null then (case when k % 2 = 0 then 'confirmado' else 'enviado' end) end,
      case when k < 7 and o.codigo_vertice is not null then t + interval '42 minutes' end)
    returning id into v_id;
  end loop;
  return jsonb_build_object('alunos_vertice', k);
end $$;

create or replace function privado.limpar_demo(p_ies bigint) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare t text; n int; total int := 0; passe int; restam int; manter constant text[] := array['ies','campus','cursos','escopos','usuarios','matriz_permissoes','auditoria',
  'convites','convites_usos','automacoes','trilhas_intervencao','documentos_exigidos','contratos_modelo','modelos_mensagem','integracoes','formularios',
  'funis','funil_versoes','funil_etapas','funil_cadencias','funil_metas','trilhas','modulos','rubricas','rubrica_criterios','cenarios','avaliacoes','pdis','progresso_modulos',
  'planos','objetivos','acoes','concorrencia','protocolos','chaves_integracao','videos','wa_config','vertice_alunos_config'];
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
  r := r || privado.semear_demo_whatsapp(v_ies);
  r := r || privado.semear_demo_vertice(v_ies);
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
  r := r || privado.semear_demo_whatsapp(p_ies);
  r := r || privado.semear_demo_vertice(p_ies);
  perform privado.auditar(p_ies, 'demo.restaurar', 'ies', p_ies::text, a || r);
  return a || r;
end $$;

-- Demonstrações existentes: só acrescenta os eventos fictícios.
do $$ declare i record; begin
  for i in select id from public.ies where demonstracao and not exists (select 1 from public.vertice_alunos_eventos e where e.ies_id = ies.id) loop
    perform privado.semear_demo_vertice(i.id);
  end loop;
end $$;

revoke execute on function privado.va_ativa(bigint), privado.va_enfileirar(bigint, text, text[], text), privado.va_gatilho_op(), privado.va_gatilho_pessoa(),
  privado.va_gatilho_cadastro(), privado.va_gatilho_registro(), privado.va_aluno(bigint), privado.va_item(public.vertice_alunos_eventos),
  privado.va_resumo(public.vertice_alunos_eventos), privado.va_ve(public.vertice_alunos_eventos), privado.semear_demo_vertice(bigint),
  privado.limpar_demo(bigint) from public, anon, authenticated;
revoke execute on all functions in schema public from public, anon;
grant execute on function public.rpc_criar_chave_integracao(bigint, text, text[]), public.rpc_vertice_alunos(bigint, text),
  public.rpc_vertice_alunos_configurar(bigint, jsonb), public.rpc_vertice_alunos_reenviar(bigint, bigint[]),
  public.rpc_master_criar_demo(text), public.rpc_restaurar_demo(bigint) to authenticated;
select privado.conceder_publico();

commit;
