-- Testes da migração 39: a demonstração mostra agente, registro acadêmico e marketing, e "Restaurar" continua funcionando.
\set ON_ERROR_STOP on
reset role;
create temp table dx (chave text primary key, v text);
grant all on dx to anon, authenticated;
set role authenticated;
select set_config('request.jwt.claims', '', false);
select set_config('request.jwt.claim.sub', teste.id('master')::text, false);
insert into dx select 'ies', public.rpc_master_criar_demo('Demonstração 39 (fictícia)')->>'ies_id';
reset role;
insert into dx select 'slug', 'demo' || v || '-vestibular' from dx where chave = 'ies';
select teste.ok((select agente_ativo and formalizacao = 'pre_matricula' and modelo_score = 'playbook-2027' and envio_modo = 'simulacao' from public.ies where id = (select v::bigint from dx where chave = 'ies')),
  'demonstração com agente, pré-matrícula, pontuação do Playbook e envio em simulação');
select teste.ok((select bool_and(ficha ? 'duracao' and ficha ? 'requisitos') from public.cursos where ies_id = (select v::bigint from dx where chave = 'ies')), 'todos os cursos com ficha oficial');
select teste.ok((select count(*) > 50 from public.interacoes where ies_id = (select v::bigint from dx where chave = 'ies') and autor = 'agente'), 'conversas do agente registradas');
select teste.ok((select count(distinct situacao) >= 3 from public.registros_academicos where ies_id = (select v::bigint from dx where chave = 'ies')), 'fila de registro acadêmico em várias situações');
select teste.ok((select bool_and(privado.cpf_valido(cpf)) from public.cadastros_candidato where ies_id = (select v::bigint from dx where chave = 'ies')), 'CPFs fictícios com dígitos válidos');
select teste.ok((select count(*) = 3 from public.disparos where ies_id = (select v::bigint from dx where chave = 'ies'))
            and (select bool_and(status in ('simulada','bloqueada')) from public.mensagens where ies_id = (select v::bigint from dx where chave = 'ies') and origem in ('disparo','fluxo')),
  'disparos de exemplo; mensagens só simuladas ou bloqueadas (nada sai)');
set role anon;
select set_config('request.jwt.claim.sub', '', false);
select teste.ok((public.rpc_publico_pagina((select v from dx where chave = 'slug'))->>'titulo') like 'Vestibular%', 'página de captação da demonstração publicada');
reset role;
select teste.ok((select sum(visitas) > 100 from public.visitas_pagina v join public.paginas_captacao g on g.id = v.pagina_id where g.ies_id = (select v::bigint from dx where chave = 'ies')),
  'página com visitas dos últimos 30 dias');
-- eventos de mensagem não impedem a restauração
insert into public.mensagens_eventos(mensagem_id, tipo) select id, 'aberta' from public.mensagens where ies_id = (select v::bigint from dx where chave = 'ies') limit 3;
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('master')::text, false);
select teste.ok((public.rpc_restaurar_demo((select v::bigint from dx where chave = 'ies'))->>'pagina') is not null, 'restaurar recria a demonstração completa');
select teste.ok((public.rpc_restaurar_demo((select v::bigint from dx where chave = 'ies'))->>'conversas_agente')::int > 50, 'restaurar duas vezes seguidas funciona');
reset role;
select teste.ok((select count(*) = 1 from public.paginas_captacao where ies_id = (select v::bigint from dx where chave = 'ies'))
            and (select count(*) = 1 from public.formularios where slug = (select v from dx where chave = 'slug'))
            and (select count(*) = 1 from public.contratos_modelo where ies_id = (select v::bigint from dx where chave = 'ies') and ativo),
  'restaurar não duplica página, formulário nem termo');
