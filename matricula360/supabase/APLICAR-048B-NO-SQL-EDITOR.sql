-- Matrícula 360° — migração 48 (vendedor externo e comissões), PARTE B de 2: área do vendedor, painel de comissões e demonstração.
-- Para o SQL Editor do projeto jbimijcvvekomovodfze. Requer a PARTE A da migração 48 já aplicada.
-- CONFIRA o projeto na URL antes de executar. Idempotente. Transação única. A última linha deve ser commit;
begin;
do $pre$
begin
  if to_regclass('public.vertice_student_registry') is not null then
    raise exception 'PROJETO ERRADO: este é o banco da Vértice. Abra o projeto jbimijcvvekomovodfze (Matrícula 360°) e rode de novo.';
  end if;
  if to_regclass('public.vendedores') is null or to_regclass('public.comissoes') is null
     or to_regprocedure('privado.vc_vendedor(bigint)') is null then
    raise exception 'Falta a PARTE A: aplique antes o arquivo APLICAR-048A-NO-SQL-EDITOR.sql (e confira que ele terminou sem erro).';
  end if;
end $pre$;
-- (continuação da migração 48)
-- ---------------------------------------------------------------- área do vendedor
create or replace function public.rpc_vendedor_cadastrar(p_ies bigint, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.vendedores; r record; res jsonb; d jsonb := coalesce(p_dados, '{}'::jsonb);
begin
  v := privado.vc_vendedor(p_ies);
  if not v.ativo then raise exception 'Seu cadastro de vendedor está suspenso. Fale com a instituição.' using errcode = '42501'; end if;
  r := privado.vc_link(v.codigo);
  if coalesce((d->>'autorizado_pelo_candidato')::boolean, false) is not true then
    raise exception 'Confirme que o candidato autorizou o cadastro e está ciente do contato da instituição' using errcode = '22023';
  end if;
  if (select count(*) from public.vendas_externas where vendedor_id = v.id and criado_em > now() - interval '1 hour') >= 30 then
    perform privado.erro_http(429, '54000', 'Limite de cadastros por hora atingido. Aguarde alguns minutos.');
  end if;
  res := privado.vc_registrar(v, r.f, d, 'vendedor');
  perform privado.auditar(v.ies_id, 'vendedor.cadastrar', 'oportunidade', res->>'oportunidade_id', jsonb_build_object('vendedor_id', v.id, 'situacao', res->>'situacao', 'duplicada', res->'duplicada'));
  return jsonb_build_object('situacao', coalesce(res->>'situacao', 'ja_atribuida'), 'portal', res->>'token',
    'mensagem', case when res->>'situacao' = 'atribuida' then 'Cadastro feito e atribuído a você.'
                     when res->>'situacao' = 'disputa' then 'O candidato já estava em atendimento na instituição. O gestor vai decidir a atribuição.'
                     else 'Este candidato já está atribuído a um vendedor.' end,
    'aviso', case when res->>'token' is not null then 'Entregue o link do portal ao candidato agora: ele não será exibido de novo. O portal é do candidato; não o use por ele.' end);
end $$;

create or replace function public.rpc_vendedor_painel(p_ies bigint default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.vendedores; cfg public.vendas_config;
begin
  v := privado.vc_vendedor(p_ies);
  perform privado.vc_liberar(v.ies_id);
  select * into cfg from public.vendas_config where ies_id = v.ies_id;
  return jsonb_build_object(
    'vendedor', jsonb_build_object('id', v.id, 'nome', v.nome, 'codigo', v.codigo, 'ativo', v.ativo, 'regiao', v.regiao),
    'ies_id', v.ies_id, 'instituicao', (select nome from public.ies where id = v.ies_id),
    'link_ativo', v.ativo and coalesce(cfg.ativo, false),
    'valores', privado.vc_vigentes(v.ies_id), 'dias_carencia', coalesce(cfg.dias_carencia, 7),
    'cursos', case when coalesce(cfg.ativo, false) then (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'nome', c.nome, 'modalidade', c.modalidade, 'nivel', c.nivel) order by c.nome), '[]'::jsonb)
               from public.cursos c join public.formularios fo on c.id = any (fo.cursos) where fo.id = cfg.formulario_id) else '[]'::jsonb end,
    'alunos', (select coalesce(jsonb_agg(x order by x->>'criado_em' desc), '[]'::jsonb) from (
      select jsonb_build_object('oportunidade_id', o.id, 'nome', p.nome, 'curso', c.nome, 'coorte', o.coorte, 'criado_em', ve.criado_em,
        'etapa', o.etapa, 'atribuicao', ve.situacao, 'origem', ve.origem,
        'documentos', (select coalesce(jsonb_agg(jsonb_build_object('descricao', de.descricao,
              'situacao', coalesce((select case when bool_or(d.status = 'aprovado') then 'aprovado' when bool_or(d.status = 'enviado') then 'enviado' else 'recusado' end
                                      from public.documentos d where d.oportunidade_id = o.id and d.tipo = de.tipo and d.status <> 'substituido'), 'pendente')) order by de.descricao), '[]'::jsonb)
            from public.documentos_exigidos de where de.ies_id = o.ies_id and de.forma_ingresso = o.forma_ingresso and de.ativo and de.obrigatorio),
        'comissao', (select jsonb_build_object('valor_centavos', cm.valor_centavos, 'situacao', cm.situacao, 'liberada_em', cm.liberada_em)
                       from public.comissoes cm where cm.oportunidade_id = o.id and cm.tipo = 'comissao' and cm.vendedor_id = v.id order by cm.id desc limit 1)) x
        from public.vendas_externas ve join public.oportunidades o on o.id = ve.oportunidade_id
        join public.pessoas p on p.id = o.pessoa_id join public.cursos c on c.id = o.curso_id
       where ve.vendedor_id = v.id and p.anonimizada_em is null
       order by ve.criado_em desc limit 300) s),
    'extrato', (select coalesce(jsonb_agg(jsonb_build_object('id', cm.id, 'tipo', cm.tipo, 'categoria', cm.categoria, 'valor_centavos', cm.valor_centavos,
          'situacao', cm.situacao, 'efetivada_em', cm.efetivada_em, 'liberada_em', cm.liberada_em, 'paga_em', cm.paga_em, 'pagamento_ref', cm.pagamento_ref,
          'motivo', cm.motivo, 'aluno', (select p.nome from public.oportunidades o join public.pessoas p on p.id = o.pessoa_id where o.id = cm.oportunidade_id and p.anonimizada_em is null))
          order by cm.criado_em desc, cm.id desc), '[]'::jsonb) from public.comissoes cm where cm.vendedor_id = v.id),
    'totais', (select jsonb_build_object(
        'carencia', coalesce(sum(valor_centavos) filter (where situacao = 'carencia'), 0),
        'a_pagar', coalesce(sum(valor_centavos) filter (where situacao = 'a_pagar'), 0),
        'pago', coalesce(sum(valor_centavos) filter (where situacao = 'paga'), 0),
        'matriculas', (select count(*) from public.vendas_externas ve join public.oportunidades o on o.id = ve.oportunidade_id
                        where ve.vendedor_id = v.id and ve.situacao = 'atribuida' and o.etapa = 'confirmado'))
      from public.comissoes where vendedor_id = v.id));
end $$;

-- ---------------------------------------------------------------- equipe: gestor e financeiro
create or replace function public.rpc_comissoes(p_ies bigint, p_filtro jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare fl jsonb := coalesce(p_filtro, '{}'::jsonb); cfg public.vendas_config; v_sit text := nullif(fl->>'situacao', ''); v_vend bigint := nullif(fl->>'vendedor_id', '')::bigint;
  v_de date := nullif(fl->>'de', '')::date; v_ate date := nullif(fl->>'ate', '')::date;
begin
  perform privado.autorizar(p_ies, 'comissoes.ver');
  perform privado.vc_liberar(p_ies);
  select * into cfg from public.vendas_config where ies_id = p_ies;
  return jsonb_build_object(
    'config', jsonb_build_object('ativo', coalesce(cfg.ativo, false), 'formulario_id', cfg.formulario_id,
       'formulario', (select titulo from public.formularios where id = cfg.formulario_id), 'dias_disputa', coalesce(cfg.dias_disputa, 90),
       'dias_carencia', coalesce(cfg.dias_carencia, 7), 'dias_estorno', coalesce(cfg.dias_estorno, 30),
       'contrato_declarado_em', cfg.contrato_declarado_em, 'contrato_declarado_por', privado.nome_usuario(cfg.contrato_declarado_por)),
    'pode_configurar', privado.pode(p_ies, 'comissoes.configurar'), 'pode_pagar', privado.pode(p_ies, 'comissoes.pagar'), 'pode_decidir', privado.pode(p_ies, 'vendas.decidir'),
    'formularios', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'titulo', titulo, 'coorte', coorte) order by titulo), '[]'::jsonb) from public.formularios where ies_id = p_ies and ativo),
    'valores', privado.vc_vigentes(p_ies),
    'tabela', (select coalesce(jsonb_agg(jsonb_build_object('categoria', categoria, 'valor_centavos', valor_centavos, 'vigente_desde', vigente_desde,
                 'criado_por', privado.nome_usuario(criado_por)) order by vigente_desde desc, categoria), '[]'::jsonb) from public.comissao_tabela where ies_id = p_ies),
    'vendedores', (select coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'nome', v.nome, 'codigo', v.codigo, 'regiao', v.regiao, 'ativo', v.ativo, 'com_login', v.usuario_id is not null,
         'acesso_ativo', exists (select 1 from public.escopos e where e.usuario_id = v.usuario_id and e.ies_id = p_ies and e.papel = 'vendedor_externo' and e.revogado_em is null),
         'cadastros', (select count(*) from public.vendas_externas ve where ve.vendedor_id = v.id),
         'matriculas', (select count(*) from public.vendas_externas ve join public.oportunidades o on o.id = ve.oportunidade_id where ve.vendedor_id = v.id and ve.situacao = 'atribuida' and o.etapa = 'confirmado'),
         'carencia', (select coalesce(sum(valor_centavos), 0) from public.comissoes where vendedor_id = v.id and situacao = 'carencia'),
         'a_pagar', (select coalesce(sum(valor_centavos), 0) from public.comissoes where vendedor_id = v.id and situacao = 'a_pagar'),
         'pago', (select coalesce(sum(valor_centavos), 0) from public.comissoes where vendedor_id = v.id and situacao = 'paga')) order by v.nome), '[]'::jsonb)
      from public.vendedores v where v.ies_id = p_ies),
    'disputas', (select coalesce(jsonb_agg(jsonb_build_object('oportunidade_id', ve.oportunidade_id, 'aluno', p.nome, 'curso', c.nome, 'etapa', o.etapa,
         'vendedor', vd.nome, 'vendedor_id', vd.id, 'origem', ve.origem, 'motivo', ve.motivo, 'criado_em', ve.criado_em,
         'responsavel', privado.nome_usuario(o.responsavel_id), 'oportunidade_criada_em', o.criado_em) order by ve.criado_em), '[]'::jsonb)
      from public.vendas_externas ve join public.oportunidades o on o.id = ve.oportunidade_id join public.pessoas p on p.id = o.pessoa_id
      join public.cursos c on c.id = o.curso_id join public.vendedores vd on vd.id = ve.vendedor_id
      where ve.ies_id = p_ies and ve.situacao = 'disputa'),
    'lancamentos', (select coalesce(jsonb_agg(x order by (x->>'id')::bigint desc), '[]'::jsonb) from (
      select jsonb_build_object('id', cm.id, 'tipo', cm.tipo, 'categoria', cm.categoria, 'valor_centavos', cm.valor_centavos, 'situacao', cm.situacao,
        'vendedor_id', cm.vendedor_id, 'vendedor', vd.nome, 'oportunidade_id', cm.oportunidade_id, 'aluno', p.nome, 'curso', c.nome,
        'efetivada_em', cm.efetivada_em, 'liberada_em', cm.liberada_em, 'paga_em', cm.paga_em, 'pagamento_ref', cm.pagamento_ref,
        'paga_por', privado.nome_usuario(cm.paga_por), 'motivo', cm.motivo, 'estorno_de', cm.estorno_de) x
        from public.comissoes cm join public.vendedores vd on vd.id = cm.vendedor_id
        left join public.oportunidades o on o.id = cm.oportunidade_id left join public.pessoas p on p.id = o.pessoa_id and p.anonimizada_em is null
        left join public.cursos c on c.id = o.curso_id
       where cm.ies_id = p_ies and (v_sit is null or cm.situacao = v_sit) and (v_vend is null or cm.vendedor_id = v_vend)
         and (v_de is null or cm.efetivada_em >= v_de) and (v_ate is null or cm.efetivada_em < v_ate + 1)
       order by cm.id desc limit 1000) s),
    'resumo', (select jsonb_build_object('carencia', coalesce(sum(valor_centavos) filter (where situacao = 'carencia'), 0),
        'a_pagar', coalesce(sum(valor_centavos) filter (where situacao = 'a_pagar'), 0),
        'pago', coalesce(sum(valor_centavos) filter (where situacao = 'paga'), 0),
        'disputas', (select count(*) from public.vendas_externas where ies_id = p_ies and situacao = 'disputa'))
      from public.comissoes where ies_id = p_ies));
end $$;

create or replace function public.rpc_comissoes_configurar(p_ies bigint, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d jsonb := coalesce(p_dados, '{}'::jsonb); cfg public.vendas_config; cat text; v_desde date := coalesce(nullif(d->>'vigente_desde', '')::date, current_date);
  mud jsonb := '{}'::jsonb; val int;
begin
  perform privado.autorizar(p_ies, 'comissoes.configurar');
  insert into public.vendas_config(ies_id) values (p_ies) on conflict (ies_id) do nothing;
  select * into cfg from public.vendas_config where ies_id = p_ies for update;
  if d ? 'valores' then
    if v_desde < current_date - 31 then raise exception 'A vigência não pode retroagir mais de 31 dias' using errcode = '22023'; end if;
    foreach cat in array array['pos','graduacao_presencial','graduacao_ead'] loop
      if d->'valores' ? cat then
        val := (d->'valores'->>cat)::int;
        if val is null or val < 0 or val > 10000000 then raise exception 'Valor de comissão inválido' using errcode = '22023'; end if;
        if val is distinct from privado.vc_valor(p_ies, cat, v_desde) or not exists (select 1 from public.comissao_tabela where ies_id = p_ies and categoria = cat) then
          insert into public.comissao_tabela(ies_id, categoria, valor_centavos, vigente_desde, criado_por) values (p_ies, cat, val, v_desde, (select auth.uid()))
          on conflict (ies_id, categoria, vigente_desde) do update set valor_centavos = excluded.valor_centavos, criado_por = excluded.criado_por, criado_em = now();
          mud := mud || jsonb_build_object(cat, val);
        end if;
      end if;
    end loop;
  end if;
  if d ? 'formulario_id' then
    if nullif(d->>'formulario_id', '') is not null and not exists (select 1 from public.formularios where id = (d->>'formulario_id')::bigint and ies_id = p_ies and ativo) then
      raise exception 'Formulário fora da instituição ou inativo' using errcode = '22023';
    end if;
    cfg.formulario_id := nullif(d->>'formulario_id', '')::bigint;
  end if;
  if d ? 'dias_disputa' then cfg.dias_disputa := (d->>'dias_disputa')::int; end if;
  if coalesce((d->>'declaracao_contrato')::boolean, false) then cfg.contrato_declarado_por := (select auth.uid()); cfg.contrato_declarado_em := now(); end if;
  if d ? 'ativo' then cfg.ativo := (d->>'ativo')::boolean; end if;
  if cfg.ativo then
    if cfg.formulario_id is null then raise exception 'Escolha o formulário de base (cursos, período e termo de consentimento)' using errcode = '22023'; end if;
    if cfg.contrato_declarado_em is null then raise exception 'Declare que a relação com os vendedores está formalizada em contrato' using errcode = '22023'; end if;
    if (select count(distinct categoria) from public.comissao_tabela where ies_id = p_ies) < 3 then raise exception 'Cadastre os valores das três categorias (pós, presencial, EAD)' using errcode = '22023'; end if;
  end if;
  update public.vendas_config set ativo = cfg.ativo, formulario_id = cfg.formulario_id, dias_disputa = cfg.dias_disputa,
         contrato_declarado_por = cfg.contrato_declarado_por, contrato_declarado_em = cfg.contrato_declarado_em, atualizado_em = now()
   where ies_id = p_ies;
  perform privado.auditar(p_ies, 'comissoes.configurar', 'ies', p_ies::text, jsonb_build_object('ativo', cfg.ativo, 'formulario_id', cfg.formulario_id,
    'dias_disputa', cfg.dias_disputa, 'valores', mud, 'vigente_desde', case when mud <> '{}'::jsonb then v_desde end,
    'declaracao_contrato', coalesce((d->>'declaracao_contrato')::boolean, false)));
  return jsonb_build_object('ativo', cfg.ativo, 'valores', privado.vc_vigentes(p_ies));
exception when check_violation then raise exception 'Configuração inválida' using errcode = '22023';
end $$;

create or replace function public.rpc_vendedor_atualizar(p_ies bigint, p_vendedor bigint, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d jsonb := coalesce(p_dados, '{}'::jsonb); v public.vendedores;
begin
  perform privado.autorizar(p_ies, 'comissoes.configurar');
  select * into v from public.vendedores where id = p_vendedor and ies_id = p_ies for update;
  if not found then perform privado.erro_http(404, 'P0002', 'Não encontrado'); end if;
  update public.vendedores set ativo = coalesce((d->>'ativo')::boolean, ativo),
         nome = coalesce(nullif(trim(d->>'nome'), ''), nome),
         regiao = case when d ? 'regiao' then nullif(trim(d->>'regiao'), '') else regiao end,
         codigo = case when coalesce((d->>'novo_codigo')::boolean, false) then left(privado.novo_token(), 10) else codigo end
   where id = v.id returning * into v;
  perform privado.auditar(p_ies, 'vendedor.atualizar', 'vendedor', v.id::text, jsonb_build_object('ativo', v.ativo, 'regiao', v.regiao,
    'novo_codigo', coalesce((d->>'novo_codigo')::boolean, false)));
  return jsonb_build_object('id', v.id, 'ativo', v.ativo, 'codigo', v.codigo);
exception when check_violation then raise exception 'Dados do vendedor inválidos' using errcode = '22023';
end $$;

create or replace function public.rpc_venda_decidir(p_op bigint, p_atribuir boolean, p_motivo text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare ve public.vendas_externas; v_com bigint;
begin
  select * into ve from public.vendas_externas where oportunidade_id = p_op for update;
  if not found then perform privado.exigir_usuario(); perform privado.erro_http(404, 'P0002', 'Não encontrado'); end if;
  perform privado.autorizar(ve.ies_id, 'vendas.decidir');
  if ve.situacao <> 'disputa' then raise exception 'Esta atribuição já foi decidida' using errcode = '22023'; end if;
  if length(coalesce(trim(p_motivo), '')) < 3 then raise exception 'Registre o motivo da decisão' using errcode = '22023'; end if;
  update public.vendas_externas set situacao = case when p_atribuir then 'atribuida' else 'recusada' end, motivo = left(trim(p_motivo), 300),
         decidido_por = (select auth.uid()), decidido_em = now() where oportunidade_id = p_op;
  if p_atribuir then v_com := privado.vc_lancar(p_op); end if;
  perform privado.auditar(ve.ies_id, 'venda.decidir', 'oportunidade', p_op::text, jsonb_build_object('vendedor_id', ve.vendedor_id, 'atribuida', p_atribuir,
    'motivo', left(trim(p_motivo), 300), 'comissao_id', v_com));
  return jsonb_build_object('situacao', case when p_atribuir then 'atribuida' else 'recusada' end, 'comissao_id', v_com);
end $$;

create or replace function public.rpc_comissoes_pagar(p_ies bigint, p_ids bigint[], p_data date, p_referencia text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare n int; vend bigint[]; total bigint;
begin
  perform privado.autorizar(p_ies, 'comissoes.pagar');
  perform privado.vc_liberar(p_ies);
  if p_ids is null or cardinality(p_ids) = 0 then raise exception 'Escolha os lançamentos a pagar' using errcode = '22023'; end if;
  if p_data is null or p_data > current_date or p_data < current_date - 365 then raise exception 'Data de pagamento inválida' using errcode = '22023'; end if;
  if length(coalesce(trim(p_referencia), '')) not between 3 and 120 then raise exception 'Informe a referência do pagamento (NF, RPA ou comprovante)' using errcode = '22023'; end if;
  perform 1 from public.comissoes where id = any (p_ids) for update;
  if (select count(*) from public.comissoes where id = any (p_ids) and ies_id = p_ies and situacao = 'a_pagar') <> (select count(distinct x) from unnest(p_ids) x) then
    raise exception 'Só lançamentos a pagar desta instituição podem ser pagos' using errcode = '22023';
  end if;
  select array_agg(distinct vendedor_id), sum(valor_centavos) into vend, total from public.comissoes where id = any (p_ids);
  if cardinality(vend) > 1 then raise exception 'Registre um pagamento por vendedor (uma NF/RPA por vez)' using errcode = '22023'; end if;
  if total < 0 then raise exception 'O total ficaria negativo: inclua comissões a pagar que cubram o estorno' using errcode = '22023'; end if;
  update public.comissoes set situacao = 'paga', paga_em = p_data, pagamento_ref = trim(p_referencia), paga_por = (select auth.uid()), pagamento_registrado_em = now()
   where id = any (p_ids);
  get diagnostics n = row_count;
  perform privado.auditar(p_ies, 'comissoes.pagar', 'vendedor', vend[1]::text, jsonb_build_object('quantidade', n, 'total_centavos', total, 'referencia', trim(p_referencia), 'paga_em', p_data));
  return jsonb_build_object('pagos', n, 'total_centavos', total);
end $$;

create or replace function public.rpc_comissao_cancelar(p_id bigint, p_motivo text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.comissoes;
begin
  select * into c from public.comissoes where id = p_id for update;
  if not found then perform privado.exigir_usuario(); perform privado.erro_http(404, 'P0002', 'Não encontrado'); end if;
  perform privado.autorizar(c.ies_id, 'comissoes.configurar');
  if c.situacao not in ('carencia','a_pagar') then raise exception 'Só lançamentos em carência ou a pagar podem ser cancelados' using errcode = '22023'; end if;
  if length(coalesce(trim(p_motivo), '')) < 3 then raise exception 'Registre o motivo do cancelamento' using errcode = '22023'; end if;
  update public.comissoes set situacao = 'cancelada', cancelada_em = now(), motivo = left(trim(p_motivo), 300) where id = c.id;
  perform privado.auditar(c.ies_id, 'comissao.cancelar', 'oportunidade', coalesce(c.oportunidade_id::text, ''), jsonb_build_object('comissao_id', c.id, 'tipo', c.tipo, 'motivo', left(trim(p_motivo), 300)));
  return jsonb_build_object('id', c.id, 'situacao', 'cancelada');
end $$;

-- ---------------------------------------------------------------- demonstração
-- Dois vendedores fictícios (sem login), tabela com os valores decididos, comissões em todos os estados e uma disputa.
create or replace function privado.semear_demo_vendedores(p_ies bigint) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare f bigint; a bigint; b bigint; o record; k int := 0; cat text; t timestamptz; v_id bigint;
begin
  select id into f from public.formularios where ies_id = p_ies and ativo order by id limit 1;
  insert into public.vendas_config(ies_id, ativo, formulario_id, contrato_declarado_em) values (p_ies, f is not null, f, case when f is not null then now() end)
  on conflict (ies_id) do nothing;
  insert into public.comissao_tabela(ies_id, categoria, valor_centavos, vigente_desde)
  values (p_ies, 'pos', 15000, current_date - 180), (p_ies, 'graduacao_presencial', 15000, current_date - 180), (p_ies, 'graduacao_ead', 7500, current_date - 180)
  on conflict (ies_id, categoria, vigente_desde) do nothing;
  insert into public.vendedores(ies_id, codigo, nome, regiao) values (p_ies, 'demo' || p_ies || '-ana', 'Ana Vendedora (fictícia)', 'Interior norte')
  on conflict (codigo) do nothing;
  insert into public.vendedores(ies_id, codigo, nome, regiao) values (p_ies, 'demo' || p_ies || '-bruno', 'Bruno Vendedor (fictício)', 'Região metropolitana')
  on conflict (codigo) do nothing;
  select id into a from public.vendedores where codigo = 'demo' || p_ies || '-ana';
  select id into b from public.vendedores where codigo = 'demo' || p_ies || '-bruno';
  for o in select x.id, x.curso_id, x.confirmada_em from public.oportunidades x where x.ies_id = p_ies and x.etapa = 'confirmado'
            and not exists (select 1 from public.vendas_externas ve where ve.oportunidade_id = x.id) order by x.confirmada_em nulls last, x.id limit 5 loop
    k := k + 1; cat := privado.vc_categoria(o.curso_id);
    t := case when k <= 2 then now() - interval '40 days' when k <= 4 then now() - interval '15 days' else now() - interval '2 days' end;
    insert into public.vendas_externas(oportunidade_id, ies_id, vendedor_id, origem, situacao, criado_em)
    values (o.id, p_ies, case when k % 2 = 1 then a else b end, 'demonstracao', 'atribuida', t - interval '20 days');
    insert into public.comissoes(ies_id, vendedor_id, oportunidade_id, tipo, categoria, valor_centavos, situacao, efetivada_em, liberada_em, paga_em, pagamento_ref, pagamento_registrado_em)
    values (p_ies, case when k % 2 = 1 then a else b end, o.id, 'comissao', cat, coalesce(privado.vc_valor(p_ies, cat, t::date), 0),
            case when k <= 2 then 'paga' when k <= 4 then 'a_pagar' else 'carencia' end, t, t + interval '7 days',
            case when k <= 2 then (t + interval '12 days')::date end, case when k <= 2 then 'RPA-DEMO-00' || k end, case when k <= 2 then t + interval '12 days' end);
  end loop;
  select x.id into v_id from public.oportunidades x where x.ies_id = p_ies and x.etapa in ('contato','inscrito')
     and not exists (select 1 from public.vendas_externas ve where ve.oportunidade_id = x.id) order by x.id limit 1;
  if v_id is not null then
    insert into public.vendas_externas(oportunidade_id, ies_id, vendedor_id, origem, situacao, motivo)
    values (v_id, p_ies, b, 'demonstracao', 'disputa', 'Candidato já estava em atendimento nos últimos 90 dias (exemplo fictício)');
  end if;
  return jsonb_build_object('vendedores_comissoes', k);
end $$;

create or replace function privado.limpar_demo(p_ies bigint) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare t text; n int; total int := 0; passe int; restam int; manter constant text[] := array['ies','campus','cursos','escopos','usuarios','matriz_permissoes','auditoria',
  'convites','convites_usos','automacoes','trilhas_intervencao','documentos_exigidos','contratos_modelo','modelos_mensagem','integracoes','formularios',
  'funis','funil_versoes','funil_etapas','funil_cadencias','funil_metas','trilhas','modulos','rubricas','rubrica_criterios','cenarios','avaliacoes','pdis','progresso_modulos',
  'planos','objetivos','acoes','concorrencia','protocolos','chaves_integracao','videos','wa_config','vertice_alunos_config',
  'vendas_config','comissao_tabela','vendedores'];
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
  delete from public.comissoes where ies_id = p_ies;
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
  r := r || privado.semear_demo_vendedores(v_ies);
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
  r := r || privado.semear_demo_vendedores(p_ies);
  perform privado.auditar(p_ies, 'demo.restaurar', 'ies', p_ies::text, a || r);
  return a || r;
end $$;

-- Demonstrações existentes: só acrescenta vendedores e comissões fictícios.
do $$ declare i record; begin
  for i in select id from public.ies where demonstracao and not exists (select 1 from public.vendedores v where v.ies_id = ies.id) loop
    perform privado.semear_demo_vendedores(i.id);
  end loop;
end $$;

revoke execute on function privado.vc_categoria(bigint), privado.vc_valor(bigint, text, date), privado.vc_vigentes(bigint), privado.vc_liberar(bigint),
  privado.vc_lancar(bigint), privado.vc_reverter(bigint, text), privado.vc_gatilho_op(), privado.vc_vendedor(bigint),
  privado.vc_registrar(public.vendedores, public.formularios, jsonb, text), privado.vc_link(text), privado.semear_demo_vendedores(bigint),
  privado.limpar_demo(bigint) from public, anon, authenticated;
revoke execute on all functions in schema public from public, anon;
grant execute on function public.rpc_vendedor_cadastrar(bigint, jsonb), public.rpc_vendedor_painel(bigint), public.rpc_comissoes(bigint, jsonb),
  public.rpc_comissoes_configurar(bigint, jsonb), public.rpc_vendedor_atualizar(bigint, bigint, jsonb), public.rpc_venda_decidir(bigint, boolean, text),
  public.rpc_comissoes_pagar(bigint, bigint[], date, text), public.rpc_comissao_cancelar(bigint, text),
  public.rpc_master_criar_demo(text), public.rpc_restaurar_demo(bigint) to authenticated;
select privado.conceder_publico();

select 'OK: migração 48 completa. Agora rode o VERIFICAR-048.' as resultado;

commit;
