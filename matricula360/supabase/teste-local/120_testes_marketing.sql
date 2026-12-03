-- Testes da migração 38: páginas de captação, atribuição, segmentos, disparos, fluxos, caixa de saída, descadastro, conversões,
-- importação da base do RD Station e relatório de marketing.
\set ON_ERROR_STOP on
reset role;
create temp table mk (chave text primary key, v text);
grant all on mk to anon, authenticated;
-- formulário e campanha de apoio (IES 1)
insert into public.formularios(ies_id, slug, titulo, cursos, coorte, texto_consentimento, versao_consentimento)
values (1, 'mk38-vestibular', 'Vestibular 2027 (teste 38)', array[1, 2]::bigint[], '2027.1',
        'Autorizo o UNITOP a entrar em contato por e-mail e WhatsApp sobre cursos e matrícula. Texto fictício de teste.', 1);
insert into mk select 'form', id::text from public.formularios where slug = 'mk38-vestibular';
insert into public.campanhas(ies_id, coorte, nome, codigo, canal, inicio, fim, criado_por)
values (1, '2027.1', 'Meta Ads Vestibular (teste 38)', 'mk38-meta', 'meta_ads', current_date - 10, current_date + 60, teste.id('gestor_a'));
insert into mk select 'camp', id::text from public.campanhas where codigo = 'mk38-meta';
insert into public.custos_campanha(ies_id, campanha_id, data, valor_centavos, descricao, lancado_por)
values (1, (select v::bigint from mk where chave = 'camp'), current_date, 100000, 'Mídia de teste', teste.id('gestor_a'));

-- ---------------------------------------------------------------- páginas
set role authenticated;
select set_config('request.jwt.claims', '', false);
select set_config('request.jwt.claim.sub', teste.id('comercial_b')::text, false);
select teste.erro('select public.rpc_paginas(1)', 'P0002', 'outra IES não vê as páginas');
select set_config('request.jwt.claim.sub', teste.id('secretaria_a')::text, false);
select teste.erro('select public.rpc_paginas(1)', '42501', 'secretaria não gerencia marketing');
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
select teste.erro(format($q$select public.rpc_salvar_pagina(1, '{"slug":"mk38-pagina","titulo":"Página","formulario_id":%s,"blocos":[{"tipo":"script","texto":"x"}]}')$q$,
  (select v from mk where chave = 'form')), '22023', 'tipo de bloco desconhecido recusado');
select teste.erro(format($q$select public.rpc_salvar_pagina(1, '{"slug":"MK 38","titulo":"Página","formulario_id":%s}')$q$, (select v from mk where chave = 'form')), '22023', 'endereço fora do padrão recusado');
insert into mk select 'pag', public.rpc_salvar_pagina(1, jsonb_build_object('slug', 'mk38-pagina', 'titulo', 'Vestibular 2027', 'formulario_id', (select v::bigint from mk where chave = 'form'),
  'blocos', '[{"tipo":"destaque","titulo":"Seu futuro começa aqui","texto":"Inscreva-se","botao":"Quero me inscrever"},
              {"tipo":"beneficios","itens":[{"titulo":"Prática desde o 1º período","texto":"Laboratórios"},{"titulo":"Bolsas","texto":"Programas institucionais"}]},
              {"tipo":"faq","itens":[{"titulo":"Tem vestibular?","texto":"Sim, online."}]}]'::jsonb))->>'id';
reset role;
insert into mk select 'blocos', blocos::text from public.paginas_captacao where id = (select v::bigint from mk where chave = 'pag');
set role anon;
select set_config('request.jwt.claim.sub', '', false);
select teste.erro($q$select public.rpc_publico_pagina('mk38-pagina')$q$, 'P0002', 'página não publicada não aparece');
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
select public.rpc_salvar_pagina(1, jsonb_build_object('slug', 'mk38-pagina', 'titulo', 'Vestibular 2027', 'formulario_id', (select v::bigint from mk where chave = 'form'),
  'blocos', (select v::jsonb from mk where chave = 'blocos'), 'publicada', true), (select v::bigint from mk where chave = 'pag'));
set role anon;
select teste.ok((select p->>'titulo' = 'Vestibular 2027' and jsonb_array_length(p->'blocos') = 3 and p->'formulario'->>'titulo' like 'Vestibular 2027%'
                   from (select public.rpc_publico_pagina('mk38-pagina', 'facebook') p) x), 'página publicada aparece com blocos e formulário');
select public.rpc_publico_pagina('mk38-pagina', 'facebook');
select public.rpc_publico_pagina('mk38-pagina', 'google');
select public.rpc_publico_pagina('mk38-pagina', '<script>');
reset role;
select teste.ok((select sum(visitas) = 4 and count(*) = 3 and bool_or(origem = 'outro') from public.visitas_pagina where pagina_id = (select v::bigint from mk where chave = 'pag')),
  'visitas agregadas por dia e origem; origem estranha vira "outro"');

-- ---------------------------------------------------------------- inscrição com atribuição
set role anon;
select set_config('request.headers', '{"x-forwarded-for":"10.38.0.1"}', false);
select public.rpc_publico_inscrever('mk38-vestibular', '{"nome":"Bia Marketing Teste (fictícia)","email":"bia.mk38@exemplo.invalid","telefone":"11955550001","curso_id":1,
  "aceite":true,"versao_consentimento":1,"tempo_ms":9000,"origem":{"pagina":"mk38-pagina","utm_source":"facebook","utm_medium":"cpc","utm_campaign":"mk38-meta","fbclid":"fb.1.abc"}}');
select set_config('request.headers', '', false);
reset role;
insert into mk select 'op1', o.id::text from public.oportunidades o join public.pessoas p on p.id = o.pessoa_id where p.email = 'bia.mk38@exemplo.invalid';
select teste.ok((select o.campanha_id = (select v::bigint from mk where chave = 'camp') and o.origem_lead->>'pagina' = 'mk38-pagina' and o.origem_lead->>'fbclid' = 'fb.1.abc'
                   and o.origem_lead->>'canal' = 'facebook' from public.oportunidades o where o.id = (select v::bigint from mk where chave = 'op1')),
  'inscrição grava página, UTM e fbclid; utm_campaign igual ao código liga à campanha');
-- mais dois leads para segmentar
insert into public.pessoas(ies_id, nome, email, telefone, base_legal, origem) values
  (1, 'Caio Marketing Teste (fictício)', 'caio.mk38@exemplo.invalid', '11955550002', 'consentimento', 'teste'),
  (1, 'Dora Marketing Teste (fictícia)', 'dora.mk38@exemplo.invalid', null, 'procedimentos_preliminares_contrato', 'teste');
update public.pessoas set optout_email = true where email = 'caio.mk38@exemplo.invalid';
insert into public.oportunidades(ies_id, curso_id, pessoa_id, forma_ingresso, coorte, origem_lead)
select 1, 1, id, 'vestibular', '2027.1', '{"canal":"facebook"}'::jsonb from public.pessoas where email in ('caio.mk38@exemplo.invalid', 'dora.mk38@exemplo.invalid');

-- ---------------------------------------------------------------- segmentos
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
select teste.erro($q$select public.rpc_salvar_segmento(1, 'Ruim', '{"senha":"x"}')$q$, '22023', 'filtro desconhecido recusado');
select teste.ok((select (r->>'total')::int = 3 and (r->>'aptos_email')::int = 2 and (r->>'aptos_whatsapp')::int = 2
                   from (select public.rpc_previa_segmento(1, '{"canais":["facebook"],"coortes":["2027.1"],"cursos":[1]}') r) x),
  'prévia do segmento: 3 pessoas; descadastro e falta de contato tiram dos aptos por canal');
insert into mk select 'seg', public.rpc_salvar_segmento(1, 'Facebook Direito 2027.1', '{"canais":["facebook"],"coortes":["2027.1"],"cursos":[1]}')->>'id';

-- ---------------------------------------------------------------- disparo em simulação
insert into mk select 'disp', public.rpc_salvar_disparo(1, jsonb_build_object('nome', 'Convite open house', 'segmento_id', (select v::bigint from mk where chave = 'seg'),
  'canal', 'email', 'assunto', 'Olá {{nome}}, venha conhecer o {{curso}}', 'corpo', 'Olá {{nome}}, venha ao open house. Para sair da lista: {{descadastro}}'))->>'id';
select teste.erro(format('select public.rpc_agendar_disparo(%s, now())', (select v from mk where chave = 'disp')), '42501', 'comercial não agenda disparo (só o gestor)');
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select public.rpc_agendar_disparo((select v::bigint from mk where chave = 'disp'), now());
reset role;
select teste.ok((privado.auto_disparos(1)->>'disparos')::int = 1, 'automação gera o disparo agendado');
select teste.ok((select count(*) filter (where status = 'simulada') = 2 and count(*) filter (where status = 'bloqueada') = 1
                   and bool_and(status <> 'simulada' or (assunto like 'Olá Bia%' or assunto like 'Olá Dora%')) from public.mensagens where disparo_id = (select v::bigint from mk where chave = 'disp')),
  'modo simulação: 2 simuladas com nome e curso preenchidos; descadastrada bloqueada');
select teste.ok((privado.auto_disparos(1)->>'disparos')::int = 0 and (select count(*) = 3 from public.mensagens where disparo_id = (select v::bigint from mk where chave = 'disp')),
  'disparo gerado não se repete');

-- ---------------------------------------------------------------- integrador: caixa de saída pela API
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
select teste.erro($q$select public.rpc_configurar_envios(1, '{"envio_modo":"integrador"}')$q$, '42501', 'comercial não liga o envio real');
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select teste.erro($q$select public.rpc_configurar_envios(1, '{"janela_envio":{"inicio":"20:00","fim":"08:00","dias":[1]}}')$q$, '22023', 'janela invertida recusada');
select public.rpc_configurar_envios(1, '{"envio_modo":"integrador","janela_envio":{"inicio":"00:00","fim":"23:59","dias":[0,1,2,3,4,5,6]}}');
insert into mk select 'k_envio', public.rpc_criar_chave_integracao(1, 'n8n envios', array['envio','conversoes'])->>'chave';
insert into mk select 'disp2', public.rpc_salvar_disparo(1, jsonb_build_object('nome', 'Lembrete inscrição', 'segmento_id', (select v::bigint from mk where chave = 'seg'),
  'canal', 'whatsapp', 'corpo', 'Oi {{nome}}! Suas inscrições estão abertas. Sair: {{descadastro}}'))->>'id';
select public.rpc_agendar_disparo((select v::bigint from mk where chave = 'disp2'), now());
reset role;
select privado.auto_disparos(1);
select teste.ok((select count(*) = 2 from public.mensagens where disparo_id = (select v::bigint from mk where chave = 'disp2') and status = 'pendente'),
  'modo integrador: mensagens ficam pendentes na caixa de saída');
set role anon;
select teste.erro('select public.rpc_api_saida(null)', '28000', 'sem chave de envio não retira nada');
insert into mk select 'lote', public.rpc_api_saida((select v from mk where chave = 'k_envio'), 'whatsapp', 10)::text;
select teste.ok((select bool_and((v::jsonb->>'quantidade')::int = 2) and bool_and(i->>'para' like '5511%' and i->>'corpo' like '%/descadastro#%' and i->>'corpo' not like '%{{%')
                   from mk, jsonb_array_elements(v::jsonb->'itens') i where chave = 'lote'),
  'integrador retira o lote com telefone em formato internacional, texto pronto e link de descadastro');
select teste.ok((public.rpc_api_saida((select v from mk where chave = 'k_envio'), 'whatsapp', 10)->>'quantidade')::int = 0, 'mensagem reservada não sai duas vezes');
select public.rpc_api_saida_resultado((select v from mk where chave = 'k_envio'),
  (select jsonb_agg(jsonb_build_object('id', (i->>'id')::bigint, 'status', case when i->>'nome' = 'Bia' then 'enviada' else 'devolvida' end, 'id_externo', 'wamid.1'))
     from mk, jsonb_array_elements(v::jsonb->'itens') i where chave = 'lote'));
reset role;
select teste.ok((select count(*) filter (where status = 'enviada') = 1 and count(*) filter (where status = 'devolvida') = 1
                   from public.mensagens where disparo_id = (select v::bigint from mk where chave = 'disp2')), 'resultado do envio registrado (enviada e devolvida)');
select teste.ok((select whatsapp_invalido_em is not null from public.pessoas where email = 'caio.mk38@exemplo.invalid')
            and privado.bloqueio_canal((select o.id from public.oportunidades o join public.pessoas p on p.id = o.pessoa_id where p.email = 'caio.mk38@exemplo.invalid'), 'whatsapp') is not null,
  'número devolvido fica marcado como inválido e deixa de receber');
-- descadastro em um clique pelo link
insert into mk select 'tok', split_part(i->>'caminho_descadastro', '#', 2) from mk, jsonb_array_elements(v::jsonb->'itens') i where chave = 'lote' and i->>'nome' = 'Bia';
set role anon;
select teste.erro($q$select public.rpc_publico_descadastro('x')$q$, 'P0002', 'link de descadastro inválido: 404');
select teste.ok((public.rpc_publico_descadastro((select v from mk where chave = 'tok'))->>'descadastrado')::boolean is false, 'abrir o link só mostra, não descadastra');
select teste.ok((public.rpc_publico_descadastro((select v from mk where chave = 'tok'), true)->>'descadastrado')::boolean, 'confirmar descadastra do canal');
reset role;
select teste.ok((select optout_whatsapp and not optout_email from public.pessoas where email = 'bia.mk38@exemplo.invalid'), 'descadastro só do canal da mensagem');

-- ---------------------------------------------------------------- fluxo de nutrição
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
select teste.erro(format($q$select public.rpc_salvar_fluxo(1, '{"nome":"Fluxo ruim","segmento_id":%s,"passos":[{"dia":3,"canal":"email","assunto":"a b c","corpo":"texto do passo"},{"dia":1,"canal":"email","assunto":"a b c","corpo":"texto do passo"}]}')$q$,
  (select v from mk where chave = 'seg')), '22023', 'passos fora de ordem recusados');
insert into mk select 'flx', public.rpc_salvar_fluxo(1, jsonb_build_object('nome', 'Nutrição Direito', 'segmento_id', (select v::bigint from mk where chave = 'seg'),
  'passos', '[{"dia":0,"canal":"email","assunto":"Bem-vindo, {{nome}}","corpo":"Conheça o curso de {{curso}}. Sair: {{descadastro}}"},
              {"dia":2,"canal":"email","assunto":"Bolsas e condições","corpo":"Veja as condições vigentes. Sair: {{descadastro}}"}]'::jsonb))->>'id';
select teste.erro(format('select public.rpc_ativar_fluxo(%s, true)', (select v from mk where chave = 'flx')), '42501', 'comercial não ativa fluxo');
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select public.rpc_ativar_fluxo((select v::bigint from mk where chave = 'flx'), true);
reset role;
select teste.ok((select (r->>'inscritos')::int = 3 and (r->>'mensagens')::int = 3 from (select privado.auto_nutricao(1) r) x), 'fluxo inscreve o segmento e manda o passo do dia 0');
select teste.ok((select count(*) filter (where status = 'pendente') = 2 and count(*) filter (where status = 'bloqueada') = 1 from public.mensagens where fluxo_id = (select v::bigint from mk where chave = 'flx')),
  'no passo, só quem pode receber e-mail fica pendente');
insert into public.interacoes(ies_id, oportunidade_id, tipo, resumo, usuario_id, direcao) values (1, (select v::bigint from mk where chave = 'op1'), 'whatsapp_manual', 'Respondeu ao fluxo', teste.id('comercial_a'), 'entrada');
select privado.auto_nutricao(1);
select teste.ok((select status = 'interrompida' and motivo = 'candidato respondeu' from public.fluxo_inscricoes where oportunidade_id = (select v::bigint from mk where chave = 'op1')),
  'resposta do candidato interrompe o fluxo');

-- ---------------------------------------------------------------- conversões
set role anon;
select teste.erro(format('select public.rpc_api_conversoes(%L, now() - interval ''1 day'')', (select v from mk where chave = 'k_envio')), '42501', 'conversões desligadas por padrão');
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select public.rpc_configurar_envios(1, '{"compartilhar_conversoes":true}');
set role anon;
insert into mk select 'conv', public.rpc_api_conversoes((select v from mk where chave = 'k_envio'), now() - interval '1 day')::text;
select teste.ok((select bool_and(c->>'email_sha256' ~ '^[0-9a-f]{64}$') and bool_or(c->>'fbclid' = 'fb.1.abc') and position('bia.mk38' in min(v)) = 0
                   from mk, jsonb_array_elements(v::jsonb->'conversoes') c where chave = 'conv'),
  'conversões com fbclid e e-mail em SHA-256, sem e-mail em claro');
reset role;
select teste.ok((select count(*) = 0 from jsonb_array_elements((select public.rpc_api_conversoes((select v from mk where chave = 'k_envio'), now() - interval '1 day'))->'conversoes') c
                   join public.oportunidades o on o.id = (c->>'oportunidade_id')::bigint join public.pessoas p on p.id = o.pessoa_id where p.base_legal <> 'consentimento'),
  'conversões só de quem deu consentimento');

-- ---------------------------------------------------------------- importação da base do RD
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
select teste.erro($q$select public.rpc_importar_leads(1, '[]', '{}')$q$, '42501', 'comercial não importa base');
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select teste.erro($q$select public.rpc_importar_leads(1, '[]', '{"base_sem_consentimento":"legitimo_interesse","justificativa":"curta"}')$q$, '22023', 'legítimo interesse exige justificativa');
insert into mk select 'imp', public.rpc_importar_leads(1, '[
  {"nome":"Eva Importada (fictícia)","email":"eva.rd@exemplo.invalid","telefone":"+55 (11) 95555-0003","curso":"Direito","consentimento":"Sim","optout_email":"sim"},
  {"nome":"Fábio Importado (fictício)","email":"fabio.rd@exemplo.invalid","curso":"Direito","consentimento":"não"},
  {"nome":"Gil Sem Contato (fictício)","email":"invalido","curso":"Direito","consentimento":"sim"},
  {"nome":"Hana Curso Errado (fictícia)","email":"hana.rd@exemplo.invalid","curso":"Astronomia","consentimento":"sim"},
  {"nome":"Bia Marketing Teste (fictícia)","email":"bia.mk38@exemplo.invalid","curso":"Direito","consentimento":"sim"}]',
  '{"coorte":"2027.1"}')::text;
reset role;
select teste.ok((select (v::jsonb->>'criados')::int = 1 and (v::jsonb->>'existentes')::int = 1 and (v::jsonb->>'ignorados')::int = 3 from mk where chave = 'imp'),
  'importação: 1 criado, 1 já existente, 3 ignorados (sem consentimento, sem contato, curso inexistente)');
select teste.ok((select optout_email and telefone = '11955550003' and base_legal = 'consentimento' from public.pessoas where email = 'eva.rd@exemplo.invalid'),
  'importado mantém o descadastro e normaliza o telefone');
select teste.ok((select o.origem_lead->>'importado' = 'rd_station' from public.oportunidades o join public.pessoas p on p.id = o.pessoa_id where p.email = 'eva.rd@exemplo.invalid'),
  'oportunidade importada marcada com a origem RD Station');

-- ---------------------------------------------------------------- relatório e automações
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
select teste.ok((select (select (p->>'visitas')::int = 4 and (p->>'leads')::int = 1 from jsonb_array_elements(r->'paginas') p where p->>'slug' = 'mk38-pagina')
                    and (select (c->>'custo_por_lead')::int = 100000 from jsonb_array_elements(r->'campanhas') c where c->>'codigo' = 'mk38-meta')
                   from (select public.rpc_marketing(1, current_date - 30, current_date) r) x),
  'relatório: visitas e leads da página; custo por lead da campanha');
reset role;
select teste.ok((select r->'1' ? 'disparos' and r->'1' ? 'nutricao' from (select privado.executar_automacoes(1, 'manual') r) x), 'automações incluem disparos e nutrição');
select set_config('request.headers', '', false);
