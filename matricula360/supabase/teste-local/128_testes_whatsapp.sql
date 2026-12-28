-- Testes da migração 46: atendimento WhatsApp nativo (robô determinístico, fila da equipe, API do canal, simulador, demonstração).
\set ON_ERROR_STOP on
reset role;
create temp table wz (chave text primary key, v text);
grant all on wz to anon, authenticated;
-- saídas do robô numa conversa, em ordem
create function pg_temp.saidas(p_wa text) returns text language sql security definer as $$
  select coalesce(string_agg(m.tipo || ':' || coalesce(m.texto, ''), ' || ' order by m.id), '') from public.wa_mensagens m join public.wa_conversas c on c.id = m.conversa_id
   where c.ies_id = 1 and c.wa_id = p_wa and m.direcao = 'saida' $$;
create function pg_temp.conv(p_wa text) returns public.wa_conversas language sql security definer as $$
  select * from public.wa_conversas where ies_id = 1 and wa_id = p_wa $$;

select teste.ok((select count(*) = 3 from public.matriz_permissoes where operacao like 'whatsapp.%'), 'permissões do WhatsApp na matriz');
select teste.ok(privado.wa_tel('5563999990000') = '63999990000' and privado.wa_tel('556399990000') = '6399990000' and privado.wa_tel('63999990000') = '63999990000',
  'telefone do WhatsApp convertido para DDD + número');
select teste.ok(privado.wa_coorte(1) ~ '^\d{4}\.[12]$', 'coorte de captação calculada');
select teste.ok(privado.wa_reais(129000) = 'R$ 1.290,00', 'valor em reais no padrão brasileiro');
select teste.erro($q$insert into public.wa_config(ies_id, ia_ativo) values (2, true)$q$, '23514', 'IA do WhatsApp travada por restrição');
select teste.ok(not has_function_privilege('anon', 'public.rpc_wa_painel(bigint,text)', 'execute')
  and has_function_privilege('anon', 'public.rpc_api_wa_receber(text,jsonb)', 'execute'), 'tela só autenticada; API do canal pela chave');

-- ---------------------------------------------------------------- simulador e robô
set role authenticated;
select set_config('request.jwt.claims', '', false);
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
select teste.erro($q$select public.rpc_wa_simular(1, '63900000101', 'Ana', 'Oi')$q$, '42501', 'comercial não usa o simulador');
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select teste.erro($q$select public.rpc_wa_simular(1, '123', 'Ana', 'Oi')$q$, '22023', 'simulador exige telefone válido');
select public.rpc_wa_simular(1, '63900000101', 'Ana Teste', 'Oi');
reset role;
select teste.ok((select c.simulada and c.estado = 'robo' and c.passo = 'nivel' from pg_temp.conv('5563900000101') c), 'primeira mensagem: conversa simulada aguardando a escolha');
select teste.ok(pg_temp.saidas('5563900000101') like 'texto:Olá, Ana! Aqui é o atendimento digital da %' and pg_temp.saidas('5563900000101') like '%botoes:Como posso te ajudar?%',
  'robô se identifica e pergunta como ajudar');
select teste.ok((select bool_and(m.status = 'simulada') from public.wa_mensagens m where m.conversa_id = (select id from pg_temp.conv('5563900000101')) and m.direcao = 'saida'),
  'canal desligado: nada sai do sistema (simulada)');
select teste.ok(not exists (select 1 from public.videos where ies_id = 1 and curso_id is null and tipo = 'institucional' and ativo and aprovado_em is not null)
  or exists (select 1 from public.wa_mensagens m where m.conversa_id = (select id from pg_temp.conv('5563900000101')) and m.video_id is not null),
  'vídeo institucional aprovado vai na saudação');
set role authenticated;
select public.rpc_wa_simular(1, '63900000101', null, null, 'cursos');
reset role;
select teste.ok((select c.passo = 'curso' from pg_temp.conv('5563900000101') c) and pg_temp.saidas('5563900000101') like '%lista:Escolha o curso%', 'lista de cursos da oferta oficial');
select teste.ok((select m.opcoes->'itens'->0->>'id' ~ '^curso:\d+$' from public.wa_mensagens m where m.conversa_id = (select id from pg_temp.conv('5563900000101')) and m.tipo = 'lista'),
  'itens da lista com o identificador do curso');
set role authenticated;
select public.rpc_wa_simular(1, '63900000101', null, 'Quero saber de direito');
reset role;
insert into wz select 'op1', oportunidade_id::text from pg_temp.conv('5563900000101');
update public.oportunidades set responsavel_id = teste.id('com_dir_a') where id = (select v::bigint from wz where chave = 'op1');
select teste.ok((select o.curso_id = 1 and o.origem_lead->>'canal' = 'whatsapp' and (o.origem_lead->>'simulacao')::boolean and p.base_legal = 'procedimentos_preliminares_contrato'
                   and p.telefone = '63900000101' and p.origem = 'WhatsApp (simulação)'
                   from public.oportunidades o join public.pessoas p on p.id = o.pessoa_id where o.id = (select v::bigint from wz where chave = 'op1')),
  'curso escolhido pelo texto: lead criado com origem WhatsApp e base legal registrada');
select teste.ok(pg_temp.saidas('5563900000101') like '%*Direito* (noturno, presencial)%Mensalidade: R$ 1.290,00 (valor oficial)%'
  and pg_temp.saidas('5563900000101') like '%botoes:Como quer seguir?', 'ficha oficial do curso e próximos passos');
select teste.ok(exists (select 1 from public.auditoria where acao = 'oportunidade.criar' and entidade_id = (select v from wz where chave = 'op1') and dados->>'origem' = 'whatsapp'),
  'criação do lead auditada');
set role authenticated;
select public.rpc_wa_simular(1, '63900000101', null, null, 'inscrever');
reset role;
select teste.ok((select c.estado = 'fila' and c.motivo = 'Quer se inscrever' and c.prioridade = 1 and c.fila_desde is not null from pg_temp.conv('5563900000101') c),
  'pedido de inscrição sem proposta aprovada vai para a fila com prioridade');
select teste.ok(not exists (select 1 from public.auditoria where acao = 'portal.gerar_acesso' and entidade_id = (select v from wz where chave = 'op1')),
  'sem proposta aprovada o robô não gera link do portal');
insert into wz select 'n_saidas', count(*)::text from public.wa_mensagens where conversa_id = (select id from pg_temp.conv('5563900000101')) and direcao = 'saida';
set role authenticated;
select public.rpc_wa_simular(1, '63900000101', null, 'Alô? Alguém aí?');
reset role;
select teste.ok((select count(*)::text = (select v from wz where chave = 'n_saidas') from public.wa_mensagens where conversa_id = (select id from pg_temp.conv('5563900000101')) and direcao = 'saida'),
  'na fila o robô fica mudo');

-- dúvida livre: Coach classifica, conversa vai para a fila com a sugestão pronta
set role authenticated;
select public.rpc_wa_simular(1, '63900000102', 'Bruno', 'Oi');
select public.rpc_wa_simular(1, '63900000102', null, null, 'cursos');
select public.rpc_wa_simular(1, '63900000102', null, null, 'curso:1');
select public.rpc_wa_simular(1, '63900000102', null, null, 'duvida');
select public.rpc_wa_simular(1, '63900000102', null, 'Achei a mensalidade muito cara, tem desconto?');
reset role;
select teste.ok((select c.estado = 'fila' and c.motivo = 'Dúvida (preço)' and c.coach_sugestao_id is not null and c.prioridade = 1 from pg_temp.conv('5563900000102') c),
  'dúvida de preço: fila com prioridade e sugestão do Coach');
select teste.ok((select s.autor = 'agente' and s.usuario_id is null from public.coach_sugestoes s where s.id = (select coach_sugestao_id from pg_temp.conv('5563900000102'))),
  'sugestão do Coach registrada como automática');
select teste.ok(pg_temp.saidas('5563900000102') not like '%desconto de%', 'robô não responde preço negociado nem desconto');

-- reconhece candidato já cadastrado (sem o nono dígito no WhatsApp)
insert into wz select 'pessoa_antiga', p.id::text from public.pessoas p where p.ies_id = 1 and p.anonimizada_em is null and p.id <> (select pessoa_id from pg_temp.conv('5563900000101'))
  and exists (select 1 from public.oportunidades o where o.pessoa_id = p.id and o.etapa not in ('perdido','cancelado')) order by p.id limit 1;
update public.pessoas set telefone = '63988887777', optout_whatsapp = false where id = (select v::bigint from wz where chave = 'pessoa_antiga');
set role authenticated;
select public.rpc_wa_simular(1, '6388887777', 'Outro nome', 'Boa tarde');
reset role;
select teste.ok((select c.pessoa_id::text = (select v from wz where chave = 'pessoa_antiga') and c.oportunidade_id is not null from pg_temp.conv('556388887777') c),
  'candidato do cadastro reconhecido pelo telefone, mesmo sem o nono dígito');

-- transferências obrigatórias
set role authenticated;
select public.rpc_wa_simular(1, '63900000103', 'Carla', 'Quero falar com um atendente');
select public.rpc_wa_simular(1, '63900000104', 'Davi', 'Vou fazer uma reclamação no Procon');
select public.rpc_wa_simular(1, '63900000105', 'Eva', 'Meu filho tem interesse em estudar aí');
select public.rpc_wa_simular(1, '63900000106', 'Fábio', 'Vocês aceitam aproveitamento de disciplinas?');
reset role;
select teste.ok((select c.estado = 'fila' and c.motivo = 'Pediu atendente' from pg_temp.conv('5563900000103') c)
  and pg_temp.saidas('5563900000103') like 'texto:Olá! Aqui é o atendimento digital%', 'pedido de atendente: identifica-se e transfere');
select teste.ok((select c.motivo = 'Reclamação ou tema jurídico' and c.prioridade = 2 from pg_temp.conv('5563900000104') c), 'reclamação: prioridade máxima');
select teste.ok((select c.motivo = 'Possível menor de idade' from pg_temp.conv('5563900000105') c), 'possível menor de idade transferido');
select teste.ok((select c.motivo = 'Aproveitamento ou transferência' from pg_temp.conv('5563900000106') c), 'aproveitamento transferido');
select teste.ok((select count(*) = 0 from public.wa_conversas where wa_id in ('5563900000103','5563900000104','5563900000105','5563900000106') and oportunidade_id is not null),
  'transferência antes da escolha não cria lead');

-- arquivos e mensagens que o robô não entende
set role authenticated;
select public.rpc_wa_simular(1, '63900000107', 'Gil', 'Oi');
select public.rpc_wa_simular(1, '63900000107', null, null, null, 'imagem');
select public.rpc_wa_simular(1, '63900000108', 'Hugo', 'Oi');
select public.rpc_wa_simular(1, '63900000108', null, null, null, 'audio');
select public.rpc_wa_simular(1, '63900000109', 'Íris', 'Oi');
select public.rpc_wa_simular(1, '63900000109', null, 'xyz qwe');
reset role;
select teste.ok((select m.texto is null and m.midia = 'imagem' from public.wa_mensagens m where m.conversa_id = (select id from pg_temp.conv('5563900000107')) and m.direcao = 'entrada' and m.tipo = 'midia')
  and pg_temp.saidas('5563900000107') like '%fotos e documentos não são recebidos por aqui%', 'imagem: não guarda o arquivo e orienta o portal');
select teste.ok((select c.estado = 'fila' and c.motivo = 'Áudio recebido' from pg_temp.conv('5563900000108') c), 'áudio vai para a equipe');
select teste.ok((select c.estado = 'robo' and (c.contexto->>'falhas')::int = 1 from pg_temp.conv('5563900000109') c), 'primeira mensagem incompreendida: tenta de novo');
set role authenticated;
select public.rpc_wa_simular(1, '63900000109', null, 'abc def');
reset role;
select teste.ok((select c.estado = 'fila' and c.motivo = 'O robô não entendeu a mensagem' from pg_temp.conv('5563900000109') c), 'segunda incompreendida: passa para a equipe');

-- descadastro pela conversa e volta só com sim explícito
set role authenticated;
select public.rpc_wa_simular(1, '63900000102', null, 'sair');
reset role;
select teste.ok((select c.estado = 'encerrada' and c.optout_em is not null and p.optout_whatsapp from pg_temp.conv('5563900000102') c join public.pessoas p on p.id = c.pessoa_id),
  'descadastro pela conversa vale mesmo na fila');
select teste.ok(exists (select 1 from public.auditoria where acao = 'titular.optout' and dados->>'por' = 'candidato no WhatsApp'), 'descadastro auditado');
select teste.ok(privado.bloqueio_canal((select oportunidade_id from pg_temp.conv('5563900000102')), 'whatsapp') is not null, 'caixa de saída também bloqueia o WhatsApp');
set role authenticated;
select public.rpc_wa_simular(1, '63900000102', null, 'oi de novo');
reset role;
select teste.ok((select c.passo = 'optin' from pg_temp.conv('5563900000102') c) and pg_temp.saidas('5563900000102') like '%Quer voltar a conversar com a gente?%',
  'quem saiu e escreve de novo recebe só a pergunta de retorno');
set role authenticated;
select public.rpc_wa_simular(1, '63900000102', null, null, 'optin_sim');
reset role;
select teste.ok((select c.optout_em is null and not p.optout_whatsapp and c.passo = 'nivel' from pg_temp.conv('5563900000102') c join public.pessoas p on p.id = c.pessoa_id)
  and exists (select 1 from public.auditoria where acao = 'titular.optin'), 'retorno com sim explícito, auditado');

-- ---------------------------------------------------------------- tela da equipe
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('comercial_b')::text, false);
select teste.erro(format('select public.rpc_wa_conversa(%s)', (select id from pg_temp.conv('5563900000101'))), 'P0002', 'outra instituição não vê a conversa');
select teste.erro($q$select public.rpc_wa_painel(1)$q$, 'P0002', 'outra instituição não abre o painel');
select set_config('request.jwt.claim.sub', teste.id('secretaria_a')::text, false);
select teste.erro($q$select public.rpc_wa_painel(1)$q$, '42501', 'secretaria não vê as conversas');
select set_config('request.jwt.claim.sub', teste.id('com_dir_a')::text, false);
select teste.ok((select bool_or((c->>'id')::bigint = (select id from pg_temp.conv('5563900000101'))) from jsonb_array_elements(public.rpc_wa_painel(1, 'fila')->'conversas') c),
  'comercial do curso vê a fila do curso');
select teste.ok((select (c->>'telefone') like '***%' from jsonb_array_elements(public.rpc_wa_painel(1, 'fila')->'conversas') c limit 1), 'telefone mascarado na lista');
insert into wz select 'resp1', public.rpc_wa_responder((select id from pg_temp.conv('5563900000101')), 'Oi, Ana! Sou da equipe. Vamos montar sua inscrição?')::text;
reset role;
select teste.ok((select c.estado = 'humano' and c.atendente_id = teste.id('com_dir_a') and c.respondida_em is not null from pg_temp.conv('5563900000101') c)
  and (select v::jsonb->>'status' = 'simulada' from wz where chave = 'resp1'), 'responder assume a conversa (simulada com o canal desligado)');
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
select teste.erro(format('select public.rpc_wa_responder(%s, %L)', (select id from pg_temp.conv('5563900000101')), 'Oi'), 'P0002',
  'comercial que não é responsável nem atendente não vê conversa já assumida');
select set_config('request.jwt.claim.sub', teste.id('coord_dir_a')::text, false);
select teste.erro(format('select public.rpc_wa_responder(%s, %L)', (select id from pg_temp.conv('5563900000101')), 'Oi'), '55000',
  'coordenação não responde conversa de outro atendente');
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select teste.ok((public.rpc_wa_responder((select id from pg_temp.conv('5563900000101')), 'Complementando a resposta.')->>'mensagem_id') is not null, 'gestor pode intervir');
select teste.erro(format('select public.rpc_wa_transferir(%s, %L)', (select id from pg_temp.conv('5563900000101')), teste.id('secretaria_a')), '22023',
  'não transfere para quem não atende o curso');
select teste.ok((public.rpc_wa_transferir((select id from pg_temp.conv('5563900000101')), teste.id('comercial_a'))->>'atendente_id')::uuid = teste.id('comercial_a'), 'transferência para alguém da equipe');
select teste.ok((select jsonb_array_length(public.rpc_wa_equipe((select id from pg_temp.conv('5563900000101')))) >= 3), 'lista da equipe para transferir');
-- vídeo do curso pela conversa
reset role;
insert into public.videos(ies_id, curso_id, tipo, titulo, url, autorizacao_imagem, aprovado_em) values (1, 1, 'curso', 'Direito em 1 minuto (teste WhatsApp)', 'https://youtu.be/wa0001', false, now());
insert into wz select 'vid', id::text from public.videos where url = 'https://youtu.be/wa0001';
update public.ies set endereco_publico = 'https://matricula.exemplo.com.br', videos_link_rastreado = true where id = 1;
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
insert into wz select 'envio', public.rpc_wa_enviar_video((select id from pg_temp.conv('5563900000101')), (select v::bigint from wz where chave = 'vid'))::text;
reset role;
select teste.ok((select m.texto like '%https://matricula.exemplo.com.br/v#%' and m.video_id::text = (select v from wz where chave = 'vid') and m.autor = 'equipe'
                   from public.wa_mensagens m where m.id = (select (v::jsonb->>'mensagem_id')::bigint from wz where chave = 'envio')), 'vídeo enviado na conversa com link rastreável');
-- janela de 24 horas
update public.wa_conversas set janela_ate = now() - interval '1 minute' where id = (select id from pg_temp.conv('5563900000101'));
set role authenticated;
select teste.erro(format('select public.rpc_wa_responder(%s, %L)', (select id from pg_temp.conv('5563900000101')), 'Oi?'), '55000', 'janela de 24 horas fechada bloqueia a resposta livre');
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select teste.ok((public.rpc_wa_devolver((select id from pg_temp.conv('5563900000101')))->>'estado') = 'robo', 'devolver ao robô');
select teste.ok((public.rpc_wa_encerrar((select id from pg_temp.conv('5563900000101')))->>'estado') = 'encerrada', 'encerrar a conversa');
select public.rpc_wa_simular(1, '63900000101', null, 'Oi, voltei');
reset role;
select teste.ok((select c.estado = 'robo' and c.passo = 'nivel' and c.atendente_id is null from pg_temp.conv('5563900000101') c), 'nova mensagem reabre a conversa no robô');
select teste.ok((select count(*) >= 3 from public.auditoria where acao in ('whatsapp.transferir','whatsapp.devolver','whatsapp.encerrar')), 'ações da equipe auditadas');
set role authenticated;
select teste.ok((select (r->'indicadores'->>'aguardando')::int >= 1 and (r->'indicadores'->>'leads')::int >= 1 and (r->>'pode_configurar')::boolean
                   from (select public.rpc_wa_painel(1, 'todas') r) x), 'painel com indicadores');

-- ---------------------------------------------------------------- configuração
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
select teste.erro($q$select public.rpc_wa_configurar(1, '{"enviar_videos":false}')$q$, '42501', 'comercial não configura o WhatsApp');
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select teste.erro($q$select public.rpc_wa_configurar(1, '{"ia_ativo":true}')$q$, '0A000', 'IA do WhatsApp não liga pela tela');
select teste.erro($q$select public.rpc_wa_configurar(1, '{"ativo":true}')$q$, '22023', 'ligar exige o número da Meta');
select teste.erro($q$select public.rpc_wa_configurar(1, '{"horario":{"inicio":"20:00","fim":"08:00","dias":[1]}}')$q$, '22023', 'horário inválido recusado');
select teste.erro($q$select public.rpc_wa_configurar(1, '{"aviso_privacidade_url":"http://exemplo.com"}')$q$, '22023', 'aviso de privacidade só https');
select public.rpc_wa_configurar(1, '{"cursos_pos":[2],"aviso_privacidade_url":"https://exemplo.com.br/privacidade","horario":{"inicio":"00:00","fim":"23:59","dias":[0,1,2,3,4,5,6]}}');
select public.rpc_wa_simular(1, '63900000110', 'João', 'Oi');
reset role;
select teste.ok(pg_temp.saidas('5563900000110') like '%Aviso de privacidade: https://exemplo.com.br/privacidade%'
  and (select m.opcoes->1->>'id' = 'pos' from public.wa_mensagens m where m.conversa_id = (select id from pg_temp.conv('5563900000110')) and m.tipo = 'botoes'),
  'com curso de pós: pergunta graduação ou pós e mostra o aviso de privacidade');
set role authenticated;
select public.rpc_wa_simular(1, '63900000110', null, null, 'pos');
reset role;
select teste.ok((select jsonb_array_length(m.opcoes->'itens') = 1 and m.opcoes->'itens'->0->>'id' = 'curso:2' from public.wa_mensagens m
                   where m.conversa_id = (select id from pg_temp.conv('5563900000110')) and m.tipo = 'lista'), 'lista só os cursos de pós');
set role authenticated;
select public.rpc_wa_simular(1, '63900000110', null, null, 'curso:2');
reset role;
select teste.ok((select o.forma_ingresso = 'pos_graduacao' from public.oportunidades o where o.id = (select oportunidade_id from pg_temp.conv('5563900000110'))), 'lead de pós com forma de ingresso própria');
update public.cursos set nivel = 'graduacao' where ies_id = 1;

-- ---------------------------------------------------------------- link do portal com proposta aprovada
reset role;
insert into public.propostas(ies_id, oportunidade_id, mensalidade_centavos, desconto_pct, valor_final_centavos, validade, status, criado_por)
select o.ies_id, o.id, 89000, 0, 89000, now() + interval '5 days', 'aprovada', teste.id('gestor_a') from public.oportunidades o where o.id = (select oportunidade_id from pg_temp.conv('5563900000110'));
update public.oportunidades set etapa = 'inscrito' where id = (select oportunidade_id from pg_temp.conv('5563900000110'));
set role authenticated;
select public.rpc_wa_simular(1, '63900000110', null, null, 'inscrever');
reset role;
select teste.ok((select c.passo = 'confirmar_link' from pg_temp.conv('5563900000110') c), 'com proposta aprovada o robô pede confirmação antes do link');
select teste.ok(not exists (select 1 from public.auditoria where acao = 'portal.gerar_acesso' and entidade_id = (select oportunidade_id::text from pg_temp.conv('5563900000110'))),
  'sem o sim explícito nenhum link é gerado');
set role authenticated;
select public.rpc_wa_simular(1, '63900000110', null, null, 'sim_link');
reset role;
select teste.ok(pg_temp.saidas('5563900000110') like '%link pessoal de inscrição: https://matricula.exemplo.com.br/portal#%'
  and (select etapa = 'pre_matricula' from public.oportunidades where id = (select oportunidade_id from pg_temp.conv('5563900000110')))
  and exists (select 1 from public.auditoria where acao = 'portal.gerar_acesso' and dados->>'por' = 'robo_whatsapp'), 'com o sim: link pessoal, pré-matrícula e auditoria');

-- ---------------------------------------------------------------- API do canal (Edge Functions)
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
insert into wz select 'chave', public.rpc_criar_chave_integracao(1, 'WhatsApp Edge', array['whatsapp'])->>'chave';
insert into wz select 'chave_ag', public.rpc_criar_chave_integracao(1, 'Agente sem WhatsApp', array['agente'])->>'chave';
set role anon;
select set_config('request.jwt.claim.sub', '', false);
select teste.erro(format('select public.rpc_api_wa_receber(%L, %L)', (select v from wz where chave = 'chave'), '{"phone_number_id":"123456789","wa_id":"5563900000201","texto":"Oi"}'),
  '57014', 'canal desligado: API recusa');
select teste.erro(format('select public.rpc_api_wa_receber(%L, %L)', (select v from wz where chave = 'chave_ag'), '{"phone_number_id":"123456789","wa_id":"5563900000201","texto":"Oi"}'),
  '42501', 'chave sem escopo whatsapp recusada');
reset role;
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select public.rpc_wa_configurar(1, '{"phone_number_id":"123456789","ativo":true}');
select teste.erro($q$select public.rpc_wa_simular(1, '63900000111', 'X', 'Oi')$q$, '55000', 'simulador desligado com o canal real ligado');
set role anon;
select set_config('request.jwt.claim.sub', '', false);
select teste.erro(format('select public.rpc_api_wa_receber(%L, %L)', (select v from wz where chave = 'chave'), '{"phone_number_id":"999999","wa_id":"5563900000201","texto":"Oi"}'),
  'P0002', 'número de outra conta recusado');
insert into wz select 'rec', public.rpc_api_wa_receber((select v from wz where chave = 'chave'),
  '{"phone_number_id":"123456789","wa_id":"5563900000201","nome":"Leo","id_externo":"wamid.TESTE1","tipo":"texto","texto":"Oi"}')::text;
select teste.ok((select jsonb_array_length(r->'saida') >= 2 and r->'saida'->0->>'para' = '5563900000201' and not (r->>'duplicada')::boolean
                   from (select v::jsonb r from wz where chave = 'rec') x), 'recepção devolve as respostas do robô para enviar');
select teste.ok((public.rpc_api_wa_receber((select v from wz where chave = 'chave'),
  '{"phone_number_id":"123456789","wa_id":"5563900000201","id_externo":"wamid.TESTE1","tipo":"texto","texto":"Oi"}')->>'duplicada')::boolean, 'reentrega da Meta não duplica');
reset role;
select teste.ok((select count(*) = 1 from public.wa_mensagens where id_externo = 'wamid.TESTE1')
  and (select bool_and(status = 'reservada') from public.wa_mensagens where conversa_id = (select id from pg_temp.conv('5563900000201')) and direcao = 'saida')
  and not (select simulada from pg_temp.conv('5563900000201')), 'mensagens reservadas para envio real');
insert into wz select 'm1', min(id)::text from public.wa_mensagens where conversa_id = (select id from pg_temp.conv('5563900000201')) and direcao = 'saida';
set role anon;
select public.rpc_api_wa_status((select v from wz where chave = 'chave'), jsonb_build_array(jsonb_build_object('id', (select v::bigint from wz where chave = 'm1'), 'status', 'enviada', 'id_externo', 'wamid.SAIDA1')));
select public.rpc_api_wa_status((select v from wz where chave = 'chave'), '[{"id_externo":"wamid.SAIDA1","status":"entregue"},{"id_externo":"wamid.SAIDA1","status":"lida"},{"id_externo":"nao.existe","status":"lida"}]');
reset role;
select teste.ok((select status = 'lida' and enviada_em is not null from public.wa_mensagens where id = (select v::bigint from wz where chave = 'm1')), 'status da Meta: enviada, entregue, lida');
-- resposta da equipe sai pelo lote; janela fechada vira falha
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
insert into wz select 'resp_real', public.rpc_wa_responder((select id from pg_temp.conv('5563900000201')), 'Oi, Leo! Aqui é da equipe.')->>'mensagem_id';
reset role;
select teste.ok((select status = 'pendente' from public.wa_mensagens where id = (select v::bigint from wz where chave = 'resp_real')), 'com o canal ligado a resposta fica pendente para envio');
set role anon;
select teste.ok((select bool_or((i->>'id')::text = (select v from wz where chave = 'resp_real'))
                   from jsonb_array_elements(public.rpc_api_wa_saida((select v from wz where chave = 'chave'))->'itens') i), 'lote de saída entrega a resposta da equipe');
reset role;
update public.wa_mensagens set status = 'pendente' where id = (select v::bigint from wz where chave = 'resp_real');
update public.wa_conversas set janela_ate = now() - interval '1 minute' where id = (select id from pg_temp.conv('5563900000201'));
set role anon;
select public.rpc_api_wa_saida((select v from wz where chave = 'chave'));
reset role;
select teste.ok((select status = 'falhou' and erro like 'Janela de 24 horas%' from public.wa_mensagens where id = (select v::bigint from wz where chave = 'resp_real')),
  'fora da janela de 24 horas a mensagem livre não é enviada');
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select public.rpc_wa_configurar(1, '{"ativo":false}');

-- ---------------------------------------------------------------- demonstração
select set_config('request.jwt.claim.sub', teste.id('master')::text, false);
insert into wz select 'demo', public.rpc_master_criar_demo('Demonstração 46 (fictícia)')->>'ies_id';
reset role;
select teste.ok((select count(*) = 6 and bool_and(simulada) and count(*) filter (where estado in ('fila','humano')) = 4 and count(*) filter (where estado = 'robo') = 1
                   and count(*) filter (where optout_em is not null) = 1 from public.wa_conversas where ies_id = (select v::bigint from wz where chave = 'demo')),
  'demonstração com seis conversas fictícias geradas pelo próprio robô');
select teste.ok((select bool_and(m.status = 'simulada') from public.wa_mensagens m where m.ies_id = (select v::bigint from wz where chave = 'demo') and m.direcao = 'saida'),
  'demonstração não envia nada');
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('master')::text, false);
select public.rpc_restaurar_demo((select v::bigint from wz where chave = 'demo'));
reset role;
select teste.ok((select count(*) = 6 from public.wa_conversas where ies_id = (select v::bigint from wz where chave = 'demo'))
  and exists (select 1 from public.wa_config where ies_id = (select v::bigint from wz where chave = 'demo')), 'restaurar recria as conversas e mantém a configuração');
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('master')::text, false);
select teste.erro(format('select public.rpc_wa_configurar(%s, %L)', (select v from wz where chave = 'demo'), '{"phone_number_id":"123","ativo":true}'), 'P0002',
  'master sem papel na demonstração não configura');
reset role;
