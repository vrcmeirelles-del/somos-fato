-- Testes da migração 41: scripts de situação e reputação online (convite para todas as notas; alerta para nota baixa).
\set ON_ERROR_STOP on
reset role;
create temp table rp (chave text primary key, v text);
grant all on rp to anon, authenticated;
select teste.ok((select count(*) = 4 from public.scripts_venda where ies_id = 1 and codigo in ('visualizou-sem-resposta','decisor-nao-responde','ameaca-avaliacao','reclamacao-publica')),
  'quatro scripts de situação em cada instituição');
select teste.ok((select resposta not ilike '%não avalie%' and evitar ilike '%desconto em troca de avaliação%' from public.scripts_venda where ies_id = 1 and codigo = 'ameaca-avaliacao'),
  'script de ameaça de avaliação não troca desconto por avaliação');

-- pessoas e oportunidades de teste
insert into public.pessoas(ies_id, nome, email, telefone, base_legal, origem) values
  (1, 'Rita Reputação (fictícia)', 'rita.rep@exemplo.invalid', '11944440001', 'consentimento', 'teste'),
  (1, 'Saulo Reputação (fictício)', 'saulo.rep@exemplo.invalid', '11944440002', 'consentimento', 'teste'),
  (1, 'Tina Reputação (fictícia)', 'tina.rep@exemplo.invalid', '11944440003', 'consentimento', 'teste');
insert into public.oportunidades(ies_id, curso_id, pessoa_id, forma_ingresso, coorte, etapa, confirmada_em, responsavel_id)
select 1, 1, id, 'vestibular', '2026.2', case when email like 'rita%' then 'confirmado' else 'contato' end,
       case when email like 'rita%' then now() end, teste.id('comercial_a')
  from public.pessoas where email in ('rita.rep@exemplo.invalid','saulo.rep@exemplo.invalid','tina.rep@exemplo.invalid');
insert into rp select 'rita', o.id::text from public.oportunidades o join public.pessoas p on p.id = o.pessoa_id where p.email = 'rita.rep@exemplo.invalid';
insert into rp select 'saulo', o.id::text from public.oportunidades o join public.pessoas p on p.id = o.pessoa_id where p.email = 'saulo.rep@exemplo.invalid';
insert into rp select 'tina', o.id::text from public.oportunidades o join public.pessoas p on p.id = o.pessoa_id where p.email = 'tina.rep@exemplo.invalid';
insert into public.pesquisas(ies_id, nome, publico, perguntas, status) values
  (1, 'Satisfação dos alunos (teste 41)', 'aluno', '[{"id":"nps","tipo":"nps","texto":"Nota de 0 a 10"}]', 'ativa'),
  (1, 'Atendimento a candidatos (teste 41)', 'candidato', '[{"id":"nps","tipo":"nps","texto":"Nota de 0 a 10"}]', 'ativa');
insert into rp select 'p_aluno', id::text from public.pesquisas where nome = 'Satisfação dos alunos (teste 41)';
insert into rp select 'p_cand', id::text from public.pesquisas where nome = 'Atendimento a candidatos (teste 41)';
insert into public.respostas_pesquisa(pesquisa_id, oportunidade_id, respostas, nps) values
  ((select v::bigint from rp where chave = 'p_aluno'), (select v::bigint from rp where chave = 'rita'), '{"nps":"3"}', 3),
  ((select v::bigint from rp where chave = 'p_aluno'), (select v::bigint from rp where chave = 'saulo'), '{"nps":"10"}', 10),
  ((select v::bigint from rp where chave = 'p_cand'), (select v::bigint from rp where chave = 'tina'), '{"nps":"4"}', 4);

-- sem link: ninguém é convidado, mas a nota baixa já gera atendimento
select privado.auto_reputacao(1);
select teste.ok((select count(*) = 2 from public.reputacao_respostas where ies_id = 1 and convite = 'sem_link')
            and (select convite = 'fora_do_publico' from public.reputacao_respostas where oportunidade_id = (select v::bigint from rp where chave = 'tina')),
  'sem link configurado não há convite; pesquisa de candidato fica fora do convite');
select teste.ok((select caso_id is not null from public.reputacao_respostas where oportunidade_id = (select v::bigint from rp where chave = 'rita'))
            and (select c.origem = 'automacao' and c.prioridade = 'alta' from public.casos c join public.reputacao_respostas r on r.caso_id = c.id where r.oportunidade_id = (select v::bigint from rp where chave = 'rita')),
  'aluno com nota 3 vira caso de prioridade alta');
select teste.ok((select t.tipo = 'agendamento' and t.status = 'aberta' from public.tarefas t join public.reputacao_respostas r on r.tarefa_id = t.id where r.oportunidade_id = (select v::bigint from rp where chave = 'tina')),
  'candidato com nota 4 vira tarefa para o responsável');
select teste.ok((privado.auto_reputacao(1)->>'respostas')::int = 0, 'respostas processadas não se repetem');
-- nova nota baixa do mesmo aluno com caso aberto: registra no mesmo caso (não trava a regra)
insert into public.pesquisas(ies_id, nome, publico, perguntas, status) values (1, 'Pulso do semestre (teste 41)', 'aluno', '[{"id":"nps","tipo":"nps","texto":"Nota"}]', 'ativa');
insert into public.respostas_pesquisa(pesquisa_id, oportunidade_id, respostas, nps)
values ((select id from public.pesquisas where nome = 'Pulso do semestre (teste 41)'), (select v::bigint from rp where chave = 'rita'), '{"nps":"2"}', 2);
insert into rp select 'segunda', privado.auto_reputacao(1)::text;
select teste.ok((select (v::jsonb->>'alertas')::int = 1 from rp where chave = 'segunda')
            and (select count(*) = 1 from public.casos where oportunidade_id = (select v::bigint from rp where chave = 'rita') and status in ('aberto','em_atendimento'))
            and (select count(*) >= 1 from public.casos_eventos e join public.casos c on c.id = e.caso_id where c.oportunidade_id = (select v::bigint from rp where chave = 'rita') and e.tipo = 'nota'),
  'segunda nota baixa entra no caso já aberto, sem duplicar');

-- configuração
set role authenticated;
select set_config('request.jwt.claims', '', false);
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
select teste.ok((public.rpc_reputacao(1)->>'pode_gerir')::boolean is false, 'comercial vê a reputação, sem configurar');
select teste.erro($q$select public.rpc_configurar_reputacao(1, '{"avaliacao_link":"https://g.page/r/teste/review"}')$q$, '42501', 'comercial não configura o link');
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select teste.erro($q$select public.rpc_configurar_reputacao(1, '{"avaliacao_link":"http://inseguro.exemplo"}')$q$, '22023', 'link sem https recusado');
select teste.erro($q$select public.rpc_configurar_reputacao(1, '{"avaliacao_texto":"Texto sem o link e sem a saída da lista, longo o bastante."}')$q$, '22023', 'texto sem {{link_avaliacao}} e {{descadastro}} recusado');
select public.rpc_configurar_reputacao(1, '{"avaliacao_link":"https://g.page/r/exemplo-ficticio/review","avaliacao_canal":"whatsapp"}');
reset role;

-- com link: convite a todas as notas (sem filtro por satisfação) e no máximo um por pessoa em 180 dias
delete from public.reputacao_respostas where oportunidade_id in (select v::bigint from rp where chave in ('rita','saulo','tina'));
delete from public.respostas_pesquisa where pesquisa_id = (select id from public.pesquisas where nome = 'Pulso do semestre (teste 41)');
select privado.auto_reputacao(1);
select teste.ok((select bool_and(convite in ('simulado','na_fila')) and count(*) = 2 from public.reputacao_respostas where oportunidade_id in (select v::bigint from rp where chave in ('rita','saulo'))),
  'convite para avaliar vai à nota 3 e à nota 10 (sem convite seletivo)');
select teste.ok((select count(*) = 2 and bool_and(corpo like '%https://g.page/r/exemplo-ficticio/review%' and corpo not like '%{{link%' and origem = 'reputacao')
                   from public.mensagens where oportunidade_id in (select v::bigint from rp where chave in ('rita','saulo')) and origem = 'reputacao'),
  'mensagem na caixa de saída com o link');
insert into public.pesquisas(ies_id, nome, publico, perguntas, status) values (1, 'Segunda pesquisa (teste 41)', 'aluno', '[{"id":"nps","tipo":"nps","texto":"Nota"}]', 'ativa');
insert into public.respostas_pesquisa(pesquisa_id, oportunidade_id, respostas, nps)
values ((select id from public.pesquisas where nome = 'Segunda pesquisa (teste 41)'), (select v::bigint from rp where chave = 'saulo'), '{"nps":"9"}', 9);
select privado.auto_reputacao(1);
select teste.ok((select convite = 'ja_convidado' from public.reputacao_respostas r join public.respostas_pesquisa x on x.id = r.resposta_id
                  join public.pesquisas p on p.id = x.pesquisa_id where p.nome = 'Segunda pesquisa (teste 41)'), 'a mesma pessoa não é convidada de novo em 180 dias');
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select teste.ok((select (r->'ultimos_90d'->>'convites')::int >= 2 and (r->'ultimos_90d'->>'detratores')::int >= 2 and jsonb_array_length(r->'alertas_abertos') >= 1
                   from (select public.rpc_reputacao(1) r) x), 'resumo da reputação com convites, detratores e alertas abertos');
reset role;
select teste.ok((select r->'1' ? 'reputacao' from (select privado.executar_automacoes(1, 'manual') r) x), 'regra de reputação roda nas automações');
