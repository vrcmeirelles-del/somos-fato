-- Testes da migração 43: chave de indicadores e rpc_api_indicadores (números agregados para a Vértice).
\set ON_ERROR_STOP on
reset role;
create temp table ind (chave text primary key, v text);
grant all on ind to anon, authenticated;
-- abre espaço para novas chaves (limite de 10 ativas por instituição)
update public.chaves_integracao set revogada_em = now() where ies_id in (1, 2) and revogada_em is null;

-- pesquisa com respostas suficientes no curso 1 e insuficientes no curso 2 (coorte 2027.1)
insert into public.pesquisas(ies_id, nome, publico, perguntas, status)
values (1, 'Indicadores (teste 43)', 'candidato', '[{"id":"nps","tipo":"nps","texto":"Recomendaria?"}]', 'ativa');
insert into public.respostas_pesquisa(pesquisa_id, oportunidade_id, respostas, nps)
select (select id from public.pesquisas where nome = 'Indicadores (teste 43)'), o.id, '{}', (array[10, 9, 9, 7, 3, 10])[row_number() over (order by o.id)]
  from public.oportunidades o where o.ies_id = 1 and o.curso_id = 1 and o.coorte = '2027.1'
   and not exists (select 1 from public.respostas_pesquisa x where x.oportunidade_id = o.id) order by o.id limit 6;
insert into public.respostas_pesquisa(pesquisa_id, oportunidade_id, respostas, nps)
select (select id from public.pesquisas where nome = 'Indicadores (teste 43)'), o.id, '{}', 2
  from public.oportunidades o where o.ies_id = 1 and o.curso_id = 2 and o.coorte = '2027.1'
   and not exists (select 1 from public.respostas_pesquisa x where x.oportunidade_id = o.id) order by o.id limit 1;

set role authenticated;
select set_config('request.jwt.claims', '', false);
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
select teste.erro($q$select public.rpc_criar_chave_integracao(1, 'Vértice BI', array['indicadores'])$q$, '42501', 'comercial não cria chave de indicadores');
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select teste.erro($q$select public.rpc_criar_chave_integracao(1, 'Vértice BI', array['indicadores','leads'])$q$, '22023', 'chave de indicadores não acumula outro escopo');
insert into ind select 'ind', public.rpc_criar_chave_integracao(1, 'Vértice BI', array['indicadores'])->>'chave';
insert into ind select 'leads', public.rpc_criar_chave_integracao(1, 'Leads (teste 43)', array['leads'])->>'chave';
select set_config('request.jwt.claim.sub', teste.id('gestor_b')::text, false);
insert into ind select 'ind_b', public.rpc_criar_chave_integracao(2, 'Vértice BI Beta', array['indicadores'])->>'chave';
reset role;
select teste.erro($q$update public.chaves_integracao set escopos = array['indicadores','agente'] where nome = 'Vértice BI'$q$, '23514', 'o banco também impede indicadores junto com outro escopo');

set role anon;
select set_config('request.jwt.claim.sub', '', false);
select teste.erro($q$select public.rpc_api_indicadores(null)$q$, '28000', 'sem chave: 401');
select teste.erro(format('select public.rpc_api_indicadores(%L)', (select v from ind where chave = 'leads')), '42501', 'chave de leads não lê indicadores');
select teste.erro(format('select public.rpc_api_ofertas(%L)', (select v from ind where chave = 'ind')), '42501', 'chave de indicadores não usa a API do agente');
select teste.erro(format('select public.rpc_api_lead(%L, %L)', (select v from ind where chave = 'ind'), '{}'), '42501', 'chave de indicadores não envia leads');
select teste.erro(format('select public.rpc_api_indicadores(%L, %L)', (select v from ind where chave = 'ind'), '2027'), '22023', 'coorte em formato inválido');
insert into ind select 'r', public.rpc_api_indicadores((select v from ind where chave = 'ind'))::text;
insert into ind select 'r1', public.rpc_api_indicadores((select v from ind where chave = 'ind'), '2027.1')::text;
insert into ind select 'rb', public.rpc_api_indicadores((select v from ind where chave = 'ind_b'), '2027.1')::text;
reset role;

select teste.ok((select v::jsonb->>'contrato' = 'm360.indicadores.v1' and jsonb_array_length(v::jsonb->'coortes') between 1 and 3 from ind where chave = 'r'), 'contrato v1 com até 3 coortes');
select teste.ok((select jsonb_array_length(v::jsonb->'coortes') = 1 and v::jsonb->'coortes'->0->>'coorte' = '2027.1' from ind where chave = 'r1'), 'filtro por coorte');
select teste.ok((select v::jsonb->>'instituicao' = (select nome from public.ies where id = 1) from ind where chave = 'r1')
             and (select v::jsonb->>'instituicao' = (select nome from public.ies where id = 2) from ind where chave = 'rb'), 'cada chave lê só a própria instituição');
select teste.ok((select (t->>'leads')::int = (select count(*) from public.oportunidades where ies_id = 1 and coorte = '2027.1')
                    and (t->>'ingressantes')::int = (select count(distinct pessoa_id) from public.oportunidades where ies_id = 1 and coorte = '2027.1' and etapa = 'confirmado')
                    and (t->>'meta')::int = (select sum(meta) from public.metas where ies_id = 1 and coorte = '2027.1')
                 from (select v::jsonb->'coortes'->0->'totais' t from ind where chave = 'r1') x), 'totais batem com a base');
select teste.ok((select sum((c->>'leads')::int) = (select count(*) from public.oportunidades where ies_id = 1 and coorte = '2027.1')
                 from ind, jsonb_array_elements(v::jsonb->'coortes'->0->'cursos') c where chave = 'r1'), 'soma dos cursos = total da coorte');
select teste.ok((select (c->'nps'->>'respostas')::int >= 5 and not (c->'nps'->>'suprimido')::boolean and (c->'nps'->>'nps') is not null
                 from ind, jsonb_array_elements(v::jsonb->'coortes'->0->'cursos') c where chave = 'r1' and (c->>'curso_id')::int = 1), 'NPS do curso com 5 ou mais respostas aparece');
select teste.ok((select (c->'nps'->>'respostas')::int < 5 and (c->'nps'->>'suprimido')::boolean and (c->'nps'->>'nps') is null
                 from ind, jsonb_array_elements(v::jsonb->'coortes'->0->'cursos') c where chave = 'r1' and (c->>'curso_id')::int = 2), 'NPS com menos de 5 respostas fica N/D');
select teste.ok((select (c->'nps'->>'nps')::int = (select round(100.0 * (count(*) filter (where rp.nps >= 9) - count(*) filter (where rp.nps <= 6)) / count(*))::int
                   from public.respostas_pesquisa rp join public.oportunidades o on o.id = rp.oportunidade_id where o.curso_id = 1 and o.coorte = '2027.1' and rp.nps is not null)
                 from ind, jsonb_array_elements(v::jsonb->'coortes'->0->'cursos') c where chave = 'r1' and (c->>'curso_id')::int = 1), 'cálculo do NPS');
select teste.ok((select (c->>'atingimento_meta')::numeric = round((c->>'ingressantes')::numeric / 10, 4)
                 from ind, jsonb_array_elements(v::jsonb->'coortes'->0->'cursos') c where chave = 'r1' and (c->>'curso_id')::int = 1), 'atingimento da meta do curso');
-- nenhum dado pessoal: nem nome, e-mail ou telefone, nem identificador de oportunidade ou pessoa
select teste.ok(not exists (select 1 from public.pessoas p, ind where ind.chave in ('r', 'r1') and p.ies_id = 1
                  and (ind.v like '%' || p.nome || '%' or (p.email is not null and ind.v like '%' || p.email || '%')
                       or (p.telefone is not null and ind.v like '%' || p.telefone || '%'))), 'sem nome, e-mail ou telefone na resposta');
select teste.ok((select v not like '%oportunidade_id%' and v not like '%pessoa_id%' and v not like '%responsavel%' and v not like '%motivo%' from ind where chave = 'r'),
  'sem identificadores de pessoa ou oportunidade e sem texto livre');
select teste.ok((select count(*) = 2 from public.api_chamadas c join public.chaves_integracao k on k.id = c.chave_id
                  where k.nome = 'Vértice BI' and c.operacao = 'indicadores'), 'cada leitura fica registrada (a recusada não conta)');

-- revogada, para de funcionar na hora
insert into ind select 'id', id::text from public.chaves_integracao where nome = 'Vértice BI';
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select public.rpc_revogar_chave_integracao((select v::bigint from ind where chave = 'id'));
set role anon;
select set_config('request.jwt.claim.sub', '', false);
select teste.erro(format('select public.rpc_api_indicadores(%L)', (select v from ind where chave = 'ind')), '28000', 'chave revogada: 401');
reset role;
