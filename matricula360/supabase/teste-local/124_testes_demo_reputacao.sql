-- Testes da migração 42: demonstração da reputação online e restauração da demonstração depois da regra de reputação.
\set ON_ERROR_STOP on
reset role;
create temp table dr (chave text primary key, v text);
grant all on dr to anon, authenticated;
set role authenticated;
select set_config('request.jwt.claims', '', false);
select set_config('request.jwt.claim.sub', teste.id('master')::text, false);
insert into dr select 'ies', public.rpc_master_criar_demo('Demonstração 42 (fictícia)')->>'ies_id';
reset role;
select teste.ok((select avaliacao_link like 'https://exemplo.invalid/%' and envio_modo = 'simulacao' from public.ies where id = (select v::bigint from dr)),
  'demonstração com link de avaliação fictício e envio em simulação');
select teste.ok((select count(*) >= 40 from public.reputacao_respostas r join public.respostas_pesquisa rp on rp.id = r.resposta_id
                   join public.pesquisas p on p.id = rp.pesquisa_id where r.ies_id = (select v::bigint from dr) and p.publico in ('aluno','ingressante')),
  'respostas de alunos e ingressantes processadas');
select teste.ok((select count(*) filter (where r.convite = 'simulado') >= 30 and count(*) filter (where r.convite = 'simulado' and r.nps <= 6) >= 3
                   from public.reputacao_respostas r where r.ies_id = (select v::bigint from dr)),
  'convites simulados também para notas baixas (sem convite seletivo)');
select teste.ok((select bool_and(m.status in ('simulada','bloqueada')) from public.mensagens m where m.ies_id = (select v::bigint from dr) and m.origem = 'reputacao'),
  'nenhum convite sai: só simulados ou bloqueados');
select teste.ok((select count(*) filter (where caso_id is not null) >= 3 and count(*) filter (where tarefa_id is not null) >= 1 from public.reputacao_respostas where ies_id = (select v::bigint from dr)),
  'notas baixas viram casos (alunos) e tarefas (candidatos)');
select teste.ok((select count(distinct c.status) >= 3 from public.casos c join public.reputacao_respostas r on r.caso_id = c.id where r.ies_id = (select v::bigint from dr)),
  'atendimentos em estados diferentes (aberto, em atendimento, resolvido)');
select teste.ok((select min(processado_em) < now() - interval '10 days' from public.reputacao_respostas where ies_id = (select v::bigint from dr)),
  'respostas distribuídas nas últimas semanas');
select teste.ok((privado.auto_reputacao((select v::bigint from dr))->>'respostas')::int = 0, 'regra não reprocessa a carga da demonstração');
select teste.ok((select count(*) >= 2 from public.reputacao_respostas r join public.casos c on c.id = r.caso_id
                   where r.ies_id = (select v::bigint from dr) and c.status in ('aberto','em_atendimento')), 'notas baixas em aberto para a tela de reputação');
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('master')::text, false);
-- restaurar depois da regra de reputação não falha mais
select teste.ok((public.rpc_restaurar_demo((select v::bigint from dr))->>'registros_apagados')::int > 0, 'restaurar a demonstração funciona depois da regra de reputação');
reset role;
select teste.ok((select count(*) >= 40 from public.reputacao_respostas where ies_id = (select v::bigint from dr)), 'restauração recria a carga de reputação');
-- contagem de alertas: só nota baixa que gerou atendimento
insert into public.pesquisas(ies_id, nome, publico, perguntas, status) values ((select v::bigint from dr), 'Perdidos (teste 42)', 'perdido', '[{"id":"nps","tipo":"nps","texto":"Nota"}]', 'ativa');
insert into public.respostas_pesquisa(pesquisa_id, oportunidade_id, respostas, nps)
select (select id from public.pesquisas where nome = 'Perdidos (teste 42)'), o.id, '{"nps":"1"}', 1 from public.oportunidades o
 where o.ies_id = (select v::bigint from dr) and o.etapa = 'perdido' and not exists (select 1 from public.respostas_pesquisa x where x.oportunidade_id = o.id) limit 2;
select teste.ok((select (r->>'respostas')::int = 2 and (r->>'alertas')::int = 0 from (select privado.auto_reputacao((select v::bigint from dr)) r) x),
  'nota baixa de quem já se perdeu não conta como alerta');
