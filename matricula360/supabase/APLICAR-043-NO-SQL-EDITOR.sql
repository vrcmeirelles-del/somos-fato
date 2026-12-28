-- Matrícula 360° — migração 43: indicadores agregados para a Vértice (escopo "indicadores" e rpc_api_indicadores).
-- Para o SQL Editor do projeto jbimijcvvekomovodfze. Requer as migrações anteriores (até a 042).
-- CONFIRA o projeto na URL antes de executar. Idempotente. Transação única. A última linha deve ser commit;
begin;
-- Matrícula 360° — migração 43: indicadores agregados para a Vértice (BI e área do reitor).
--   * Novo escopo de chave de integração "indicadores". A chave com esse escopo não pode ter outro escopo: ela fica guardada
--     em outro sistema (a Vértice) e só lê números.
--   * rpc_api_indicadores: por coorte e por curso, só contagens e taxas. Nenhum nome, e-mail, telefone, documento,
--     identificador de oportunidade ou texto livre sai daqui.
--   * NPS suprimido (N/D) abaixo de 5 respostas no recorte, como nas pesquisas (migração 28).
--   * Custos: institucionais por coorte, sem rateio por curso (mesmo método da Central, privado.realizado).
--   * Cada leitura fica registrada em api_chamadas (operação "indicadores"), com o limite de 300 por minuto da chave.
-- Idempotente.

do $$ begin
  alter table public.chaves_integracao drop constraint if exists chaves_integracao_escopos_check;
  alter table public.chaves_integracao add constraint chaves_integracao_escopos_check
    check (escopos <@ array['leads','agente','envio','conversoes','indicadores'] and cardinality(escopos) between 1 and 5
           and (not ('indicadores' = any (escopos)) or cardinality(escopos) = 1));
end $$;

create or replace function public.rpc_criar_chave_integracao(p_ies bigint, p_nome text, p_escopos text[])
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v text := 'm360_' || privado.novo_token(); v_id bigint;
begin
  perform privado.autorizar(p_ies, 'agente.configurar');
  if length(coalesce(trim(p_nome), '')) not between 3 and 80 then raise exception 'Dê um nome à chave (3 a 80 caracteres)' using errcode = '22023'; end if;
  if p_escopos is null or cardinality(p_escopos) = 0 or not (p_escopos <@ array['leads','agente','envio','conversoes','indicadores']) then
    raise exception 'Escopos válidos: leads, agente, envio, conversoes, indicadores' using errcode = '22023';
  end if;
  if 'indicadores' = any (p_escopos) and (select count(distinct e) from unnest(p_escopos) e) > 1 then
    raise exception 'A chave de indicadores não pode ter outro escopo: crie uma chave só para ela' using errcode = '22023';
  end if;
  if (select count(*) from public.chaves_integracao where ies_id = p_ies and revogada_em is null) >= 10 then raise exception 'Limite de 10 chaves ativas: revogue uma antes' using errcode = '22023'; end if;
  insert into public.chaves_integracao(ies_id, nome, escopos, chave_hash, prefixo, criado_por)
  values (p_ies, trim(p_nome), (select array_agg(distinct e order by e) from unnest(p_escopos) e), privado.hash_token(v), left(v, 12), (select auth.uid())) returning id into v_id;
  perform privado.auditar(p_ies, 'integracao.chave_criar', 'ies', p_ies::text, jsonb_build_object('chave_id', v_id, 'escopos', p_escopos, 'prefixo', left(v, 12)));
  return jsonb_build_object('id', v_id, 'chave', v, 'aviso', 'Copie a chave agora: ela não será mostrada de novo.');
end $$;

-- NPS de um recorte: N/D abaixo do mínimo de respostas.
create or replace function privado.nps_agregado(p_promotores bigint, p_neutros bigint, p_detratores bigint, p_minimo int default 5) returns jsonb
language sql immutable set search_path = '' as $$
  select jsonb_build_object('respostas', p_promotores + p_neutros + p_detratores,
    'nps', case when p_promotores + p_neutros + p_detratores < p_minimo then null
                else round(100.0 * (p_promotores - p_detratores) / (p_promotores + p_neutros + p_detratores)) end,
    'suprimido', p_promotores + p_neutros + p_detratores < p_minimo);
$$;

-- Indicadores de uma coorte: totais, custos institucionais e linhas por curso. Só números.
create or replace function privado.indicadores_coorte(p_ies bigint, p_coorte text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare r jsonb; t record; n record; v_custo bigint;
begin
  select count(*) leads,
         count(*) filter (where o.etapa in ('inscrito','pre_matricula','matricula_comercial','confirmado') or o.matricula_comercial_em is not null) inscritos,
         count(*) filter (where o.matricula_comercial_em is not null) matriculas,
         count(distinct o.pessoa_id) filter (where o.etapa = 'confirmado') ingressantes,
         count(*) filter (where o.etapa = 'perdido') perdidos,
         count(*) filter (where o.etapa = 'cancelado') cancelados
    into t from public.oportunidades o where o.ies_id = p_ies and o.coorte = p_coorte;
  select count(*) filter (where rp.nps >= 9) pro, count(*) filter (where rp.nps between 7 and 8) neu, count(*) filter (where rp.nps <= 6) det
    into n from public.respostas_pesquisa rp join public.oportunidades o on o.id = rp.oportunidade_id
   where o.ies_id = p_ies and o.coorte = p_coorte and rp.nps is not null;
  select coalesce(sum(cc.valor_centavos), 0) into v_custo from public.custos_campanha cc join public.campanhas k on k.id = cc.campanha_id
   where k.ies_id = p_ies and k.coorte = p_coorte and cc.estornado_em is null;
  r := jsonb_build_object(
    'coorte', p_coorte,
    'totais', jsonb_build_object('leads', t.leads, 'inscritos', t.inscritos, 'matriculas', t.matriculas, 'ingressantes', t.ingressantes,
      'perdidos', t.perdidos, 'cancelados', t.cancelados,
      'meta', (select sum(m.meta) from public.metas m where m.ies_id = p_ies and m.coorte = p_coorte),
      'conversao', case when t.leads = 0 then null else round(t.ingressantes::numeric / t.leads, 4) end,
      'nps', privado.nps_agregado(n.pro, n.neu, n.det)),
    'custos', jsonb_build_object(
      'investimento_centavos', case when v_custo = 0 then null else v_custo end,
      'custo_por_lead_centavos', privado.realizado(p_ies, p_coorte, 'cpl_centavos', null),
      'custo_por_matricula_centavos', privado.realizado(p_ies, p_coorte, 'custo_ingressante_centavos', null)),
    'cursos', (select coalesce(jsonb_agg(jsonb_build_object(
        'curso_id', c.id, 'curso', c.nome, 'turno', c.turno, 'modalidade', c.modalidade, 'campus', cp.nome,
        'leads', x.leads, 'inscritos', x.inscritos, 'matriculas', x.matriculas, 'ingressantes', x.ingressantes, 'perdidos', x.perdidos,
        'meta', m.meta,
        'atingimento_meta', case when coalesce(m.meta, 0) = 0 then null else round(x.ingressantes::numeric / m.meta, 4) end,
        'conversao', case when x.leads = 0 then null else round(x.ingressantes::numeric / x.leads, 4) end,
        'nps', privado.nps_agregado(x.pro, x.neu, x.det)) order by c.nome, c.turno, c.id), '[]'::jsonb)
      from public.cursos c join public.campus cp on cp.id = c.campus_id
      left join public.metas m on m.ies_id = p_ies and m.curso_id = c.id and m.coorte = p_coorte
      cross join lateral (
        select count(*) leads,
               count(*) filter (where o.etapa in ('inscrito','pre_matricula','matricula_comercial','confirmado') or o.matricula_comercial_em is not null) inscritos,
               count(*) filter (where o.matricula_comercial_em is not null) matriculas,
               count(distinct o.pessoa_id) filter (where o.etapa = 'confirmado') ingressantes,
               count(*) filter (where o.etapa = 'perdido') perdidos,
               (select count(*) from public.respostas_pesquisa rp join public.oportunidades o2 on o2.id = rp.oportunidade_id
                 where o2.curso_id = c.id and o2.coorte = p_coorte and rp.nps >= 9) pro,
               (select count(*) from public.respostas_pesquisa rp join public.oportunidades o2 on o2.id = rp.oportunidade_id
                 where o2.curso_id = c.id and o2.coorte = p_coorte and rp.nps between 7 and 8) neu,
               (select count(*) from public.respostas_pesquisa rp join public.oportunidades o2 on o2.id = rp.oportunidade_id
                 where o2.curso_id = c.id and o2.coorte = p_coorte and rp.nps <= 6) det
          from public.oportunidades o where o.ies_id = p_ies and o.curso_id = c.id and o.coorte = p_coorte) x
     where c.ies_id = p_ies and (x.leads > 0 or m.meta is not null)));
  return r;
end $$;

-- Leitura pela Vértice. p_coorte opcional (AAAA.1 ou AAAA.2); sem ela, as 3 coortes mais recentes com dados ou meta.
create or replace function public.rpc_api_indicadores(p_chave text default null, p_coorte text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ies bigint; v_coortes text[];
begin
  v_ies := privado.api_ies(p_chave, 'indicadores', 'indicadores');
  if p_coorte is not null and p_coorte !~ '^\d{4}\.[12]$' then raise exception 'Coorte no formato AAAA.1 ou AAAA.2' using errcode = '22023'; end if;
  if p_coorte is not null then v_coortes := array[p_coorte];
  else
    select coalesce(array_agg(k order by k desc), '{}') into v_coortes from (
      select k from (select coorte k from public.oportunidades where ies_id = v_ies union select coorte from public.metas where ies_id = v_ies) u
       order by k desc limit 3) z;
  end if;
  return jsonb_build_object(
    'contrato', 'm360.indicadores.v1',
    'instituicao', (select nome from public.ies where id = v_ies),
    'gerado_em', now(),
    'coortes', (select coalesce(jsonb_agg(privado.indicadores_coorte(v_ies, k) order by k desc), '[]'::jsonb) from unnest(v_coortes) k),
    'metodos', jsonb_build_object(
      'leads', 'Oportunidades abertas na coorte (uma pessoa pode ter uma por curso).',
      'inscritos', 'Oportunidades hoje em inscrito, pré-matrícula, matrícula comercial ou confirmado, mais as que tiveram matrícula comercial e foram canceladas.',
      'matriculas', 'Oportunidades com matrícula comercial registrada (inclui as canceladas depois).',
      'ingressantes', 'Pessoas com ingresso confirmado (validação documental, financeira e acadêmica).',
      'conversao', 'Ingressantes ÷ leads.',
      'atingimento_meta', 'Ingressantes ÷ meta do curso na coorte.',
      'nps', 'Promotores (9–10) menos detratores (0–6), sobre as respostas de pesquisas de pessoas da coorte. N/D abaixo de 5 respostas.',
      'custos', 'Institucionais por coorte, sem rateio por curso. Custo por matrícula = investimento ÷ ingressantes atribuídos a campanha. N/D sem custo lançado ou sem base.'),
    'privacidade', 'Só números agregados. Nenhum dado pessoal, identificador de pessoa ou texto livre.');
end $$;

revoke execute on function privado.nps_agregado(bigint, bigint, bigint, int), privado.indicadores_coorte(bigint, text) from public, anon, authenticated;
revoke execute on all functions in schema public from public, anon;
grant execute on function public.rpc_criar_chave_integracao(bigint, text, text[]) to authenticated;
select privado.conceder_publico();

commit;
