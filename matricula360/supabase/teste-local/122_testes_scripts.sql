-- Testes da migração 40: biblioteca de scripts de objeção.
\set ON_ERROR_STOP on
reset role;
create temp table sc (chave text primary key, v text);
grant all on sc to anon, authenticated;
select teste.ok((select count(*) >= 26 and count(distinct categoria) >= 12 from public.scripts_venda where ies_id = 1 and padrao), 'cada instituição recebe os scripts padrão em todas as categorias');
select teste.ok((select bool_and(aprovado_em is null) from public.scripts_venda where ies_id = 1 and padrao), 'scripts padrão chegam sem aprovação (o gestor aprova)');
insert into sc select 'op', id::text from public.oportunidades where ies_id = 1 and etapa in ('novo','contato','inscrito') and responsavel_id = teste.id('comercial_a') order by id limit 1;
insert into sc select 'preco', id::text from public.scripts_venda where ies_id = 1 and codigo = 'preco-caro';
insert into sc select 'fies', id::text from public.scripts_venda where ies_id = 1 and codigo = 'fin-depende-fies';

set role authenticated;
select set_config('request.jwt.claims', '', false);
select set_config('request.jwt.claim.sub', teste.id('comercial_b')::text, false);
select teste.erro('select public.rpc_scripts(1)', 'P0002', 'outra IES não vê os scripts');
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
select teste.ok((select jsonb_array_length(r->'scripts') >= 26 and not (r->>'pode_gerir')::boolean from (select public.rpc_scripts(1) r) x), 'comercial consulta os scripts, sem editar');
select teste.ok((select jsonb_array_length(public.rpc_scripts(1, 'vou_pensar')->'scripts') >= 1), 'filtro por categoria');
select teste.erro($q$select public.rpc_salvar_script(1, '{"categoria":"preco","titulo":"Teste","resposta":"Resposta com mais de vinte caracteres."}')$q$, '42501', 'comercial não cria script');
select teste.erro('select public.rpc_aprovar_scripts(1)', '42501', 'comercial não aprova script');
-- uso pelo atendente: cria a objeção, devolve o texto com o nome do candidato
insert into sc select 'uso', public.rpc_usar_script((select v::bigint from sc where chave = 'op'), (select v::bigint from sc where chave = 'preco'))::text;
reset role;
select teste.ok((select v::jsonb->>'texto' not like '%{{nome}}%' and (v::jsonb->>'objecao_id') is not null from sc where chave = 'uso'), 'uso devolve o texto com o nome preenchido e liga a uma objeção');
select teste.ok((select categoria = 'preco' and status = 'aberta' from public.objecoes where id = (select (v::jsonb->>'objecao_id')::bigint from sc where chave = 'uso')), 'objeção de preço aberta pelo uso');
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
select public.rpc_tratar_objecao((select (v::jsonb->>'objecao_id')::bigint from sc where chave = 'uso'), 'superada', 'Mostrei o que está incluso e a bolsa.');
reset role;
select teste.ok((select resultado = 'superada' from public.scripts_usos where id = (select (v::jsonb->>'uso_id')::bigint from sc where chave = 'uso')), 'resultado da objeção vai para o uso do script');
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
select teste.ok((select (s->>'usos')::int = 1 and (s->>'superadas')::int = 1 from jsonb_array_elements(public.rpc_scripts(1, 'preco')->'scripts') s where s->>'codigo' = 'preco-caro'),
  'taxa de superação por script');
select teste.ok((public.rpc_registrar_objecao((select v::bigint from sc where chave = 'op'), 'vou_pensar', 'Disse que vai pensar')->>'id') is not null, 'categoria nova de objeção aceita');

-- gestor: cria, edita (volta a não aprovado) e aprova
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select teste.erro($q$select public.rpc_salvar_script(1, '{"categoria":"astrologia","titulo":"Teste","resposta":"Resposta com mais de vinte caracteres."}')$q$, '22023', 'categoria inválida recusada');
insert into sc select 'novo', public.rpc_salvar_script(1, '{"categoria":"preco","titulo":"Teste de script próprio","resposta":"Olá {{nome}}, esta é uma resposta de teste.","gatilhos":["teste"]}')->>'id';
select teste.ok((public.rpc_aprovar_scripts(1)->>'atualizados')::int >= 27, 'gestor aprova todos os scripts de uma vez');
select public.rpc_salvar_script(1, '{"categoria":"preco","titulo":"Teste de script próprio (v2)","resposta":"Olá {{nome}}, esta é a segunda versão."}', (select v::bigint from sc where chave = 'novo'));
reset role;
select teste.ok((select aprovado_em is null and versao = 2 from public.scripts_venda where id = (select v::bigint from sc where chave = 'novo')), 'editar cria nova versão e exige nova aprovação');

-- agente: só scripts aprovados, e o uso entra na taxa
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
insert into sc select 'chave', public.rpc_criar_chave_integracao(1, 'Agente scripts', array['agente'])->>'chave';
select public.rpc_configurar_agente(1, '{"agente_ativo":true}');
set role anon;
select set_config('request.jwt.claim.sub', '', false);
select teste.ok((select bool_and(s->>'titulo' <> 'Teste de script próprio (v2)') and count(*) >= 20
                   from jsonb_array_elements(public.rpc_api_scripts((select v from sc where chave = 'chave'))->'scripts') s), 'agente recebe só scripts aprovados');
select public.rpc_api_registrar((select v from sc where chave = 'chave'), (select v::bigint from sc where chave = 'op'),
  jsonb_build_object('objecao', jsonb_build_object('categoria', 'financiamento', 'descricao', 'Só com FIES', 'script_id', (select v::bigint from sc where chave = 'fies'))));
reset role;
select teste.ok((select count(*) = 1 and bool_and(autor = 'agente') from public.scripts_usos where script_id = (select id from public.scripts_venda where ies_id = 1 and codigo = 'fin-depende-fies')),
  'uso do script pelo agente registrado');
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select public.rpc_configurar_agente(1, '{"agente_ativo":false}');
reset role;
