-- Testes da migração 45: vídeos para o candidato.
\set ON_ERROR_STOP on
reset role;
create temp table vd (chave text primary key, v text);
grant all on vd to anon, authenticated;
-- candidato de Direito (curso 1) com WhatsApp e e-mail disponíveis
insert into vd select 'op', o.id::text from public.oportunidades o join public.pessoas p on p.id = o.pessoa_id
  where o.ies_id = 1 and o.curso_id = 1 and o.etapa in ('novo','contato','inscrito') and p.anonimizada_em is null order by o.id limit 1;
insert into vd select 'pessoa', pessoa_id::text from public.oportunidades where id = (select v::bigint from vd where chave = 'op');
update public.pessoas set optout_whatsapp = false, optout_email = false, whatsapp_invalido_em = null, email_invalido_em = null,
  telefone = coalesce(telefone, '119' || lpad(id::text, 8, '0')), email = coalesce(email, 'candidato' || id || '@exemplo.invalid')
 where id = (select v::bigint from vd where chave = 'pessoa');
update public.ies set endereco_publico = null, videos_link_rastreado = true where id = 1;

select teste.ok(privado.video_plataforma('https://youtu.be/abc123') = 'youtube' and privado.video_plataforma('https://vimeo.com/1') = 'vimeo'
  and privado.video_plataforma('https://drive.google.com/file/d/x') = 'google_drive' and privado.video_plataforma('https://www.exemplo.com.br/v.mp4') = 'outro',
  'plataforma reconhecida pelo link');
select teste.ok((select count(*) = 3 from public.matriz_permissoes where operacao like 'videos.%'), 'permissões de vídeos na matriz');
select teste.ok((select not ativa from public.automacoes where ies_id = 1 and codigo = 'videos'), 'automação de vídeos nasce desligada');

-- cadastro
set role authenticated;
select set_config('request.jwt.claims', '', false);
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
select teste.erro($q$select public.rpc_salvar_video(1, '{"tipo":"institucional","titulo":"Teste","url":"https://youtu.be/abc"}')$q$, '42501', 'comercial não cadastra vídeo');
select set_config('request.jwt.claim.sub', teste.id('coord_dir_a')::text, false);
select teste.erro($q$select public.rpc_salvar_video(1, '{"tipo":"institucional","titulo":"Teste","url":"https://youtu.be/abc"}')$q$, '42501', 'coordenação não cadastra vídeo institucional');
select teste.erro($q$select public.rpc_salvar_video(1, '{"tipo":"coordenador","curso_id":2,"titulo":"Teste","url":"https://youtu.be/abc"}')$q$, '42501', 'coordenação só cadastra vídeo do próprio curso');
insert into vd select 'coord', public.rpc_salvar_video(1, '{"tipo":"coordenador","curso_id":1,"titulo":"Recado da coordenação de Direito","url":"https://www.youtube.com/watch?v=abc123","apresentador":"Coordenação"}')->>'id';
select teste.erro(format('select public.rpc_aprovar_video(%s)', (select v from vd where chave = 'coord')), '42501', 'coordenação não aprova vídeo');
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select teste.erro($q$select public.rpc_salvar_video(1, '{"tipo":"institucional","titulo":"Teste","url":"javascript:alert(1)"}')$q$, '22023', 'link que não é https recusado');
select teste.erro($q$select public.rpc_salvar_video(1, '{"tipo":"institucional","titulo":"Teste","url":"http://exemplo.com/v"}')$q$, '22023', 'http sem s recusado');
select teste.erro($q$select public.rpc_salvar_video(1, '{"tipo":"curso","titulo":"Teste","url":"https://youtu.be/abc"}')$q$, '22023', 'vídeo de curso exige o curso');
select teste.erro($q$select public.rpc_salvar_video(1, '{"tipo":"institucional","titulo":"Teste","url":"https://youtu.be/abc","mensagem":"Oi {{nome}}, veja o vídeo"}')$q$, '22023', 'mensagem sem {{video}} recusada');
insert into vd select 'inst', public.rpc_salvar_video(1, '{"tipo":"institucional","titulo":"Conheça a Faculdade Alfa","url":"https://youtu.be/inst001","duracao_seg":120}')->>'id';
select teste.erro(format('select public.rpc_aprovar_video(%s)', (select v from vd where chave = 'coord')), '22023', 'vídeo com pessoa não é aprovado sem autorização de imagem');
select public.rpc_salvar_video(1, '{"tipo":"coordenador","curso_id":1,"titulo":"Recado da coordenação de Direito","url":"https://www.youtube.com/watch?v=abc123","autorizacao_imagem":true,"autorizacao_registro":"Termo assinado em 01/12/2026"}',
  (select v::bigint from vd where chave = 'coord'));
reset role;
select teste.ok((select versao = 2 and plataforma = 'youtube' and aprovado_em is null from public.videos where id = (select v::bigint from vd where chave = 'coord')), 'edição gera nova versão e reconhece o YouTube');

-- envio antes da aprovação
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
select teste.erro(format('select public.rpc_enviar_video(%s, %s)', (select v from vd where chave = 'op'), (select v from vd where chave = 'inst')), '55000', 'vídeo não aprovado não é enviado');
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select public.rpc_aprovar_video((select v::bigint from vd where chave = 'inst'));
select public.rpc_aprovar_video((select v::bigint from vd where chave = 'coord'));

-- ficha
select set_config('request.jwt.claim.sub', teste.id('comercial_b')::text, false);
select teste.erro(format('select public.rpc_videos_op(%s)', (select v from vd where chave = 'op')), 'P0002', 'outra IES não vê os vídeos do candidato');
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
select teste.ok((select jsonb_array_length(r->'videos') >= 2 and r->'videos'->0->>'tipo' = 'institucional' and (r->>'pode_enviar')::boolean
                   from (select public.rpc_videos_op((select v::bigint from vd where chave = 'op')) r) x), 'ficha lista o institucional primeiro e o vídeo do curso');
select teste.erro(format('select public.rpc_enviar_video(%s, %s, %L)', (select v from vd where chave = 'op'), (select v from vd where chave = 'inst'), 'whatsapp'),
  '55000', 'caixa de saída exige o endereço público do site');
insert into vd select 'manual', public.rpc_enviar_video((select v::bigint from vd where chave = 'op'), (select v::bigint from vd where chave = 'inst'), 'manual')::text;
select teste.ok((select (r->>'link_relativo')::boolean and r->>'texto' like '%/v#%' and r->>'texto' not like '%{{%' and r->>'status' = 'registrado'
                   from (select v::jsonb r from vd where chave = 'manual') x), 'copiar: texto com o nome e o link rastreável');
select teste.erro(format('select public.rpc_enviar_video(%s, %s)', (select v from vd where chave = 'op'), (select v from vd where chave = 'inst')), '23505', 'mesmo vídeo não é reenviado em 7 dias');

-- configuração e caixa de saída
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
select teste.erro($q$select public.rpc_configurar_videos(1, 'https://matricula.exemplo.com.br', true)$q$, '42501', 'comercial não configura os links');
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select teste.erro($q$select public.rpc_configurar_videos(1, 'https://matricula.exemplo.com.br/caminho', true)$q$, '22023', 'endereço público sem caminho');
select public.rpc_configurar_videos(1, 'https://Matricula.Exemplo.com.br/', true);
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
insert into vd select 'wpp', public.rpc_enviar_video((select v::bigint from vd where chave = 'op'), (select v::bigint from vd where chave = 'coord'), 'whatsapp')::text;
reset role;
select teste.ok((select m.origem = 'video' and m.corpo like '%https://matricula.exemplo.com.br/v#%' and m.status in ('simulada','pendente') and e.mensagem_id = m.id and e.status = m.status
                   from public.videos_envios e join public.mensagens m on m.id = e.mensagem_id where e.id = (select (v::jsonb->>'envio_id')::bigint from vd where chave = 'wpp')),
  'WhatsApp pela caixa de saída, com link completo e modo simulação respeitado');

-- link público
insert into vd select 'tok_manual', substring((select v::jsonb->>'link' from vd where chave = 'manual') from '#([0-9a-f]{64})$');
insert into vd select 'tok_wpp', substring((select v::jsonb->>'link' from vd where chave = 'wpp') from '#([0-9a-f]{64})$');
set role anon;
select set_config('request.jwt.claim.sub', '', false);
select teste.ok((select r->>'url' = 'https://youtu.be/inst001' and not (r->>'demonstracao')::boolean and not (r ? 'nome') and not (r ? 'telefone')
                   from (select public.rpc_publico_video((select v from vd where chave = 'tok_manual')) r) x), 'link público devolve só o vídeo e a instituição');
select public.rpc_publico_video((select v from vd where chave = 'tok_manual'));
select public.rpc_publico_video((select v from vd where chave = 'tok_wpp'));
select teste.erro($q$select public.rpc_publico_video(repeat('a', 64))$q$, 'P0002', 'código inexistente');
select teste.erro($q$select public.rpc_publico_video('abc')$q$, 'P0002', 'código malformado');
reset role;
select teste.ok((select cliques = 2 and primeiro_clique_em is not null from public.videos_envios where id = (select (v::jsonb->>'envio_id')::bigint from vd where chave = 'manual')),
  'abertura registrada e contada');
select teste.ok((select count(*) = 1 from public.mensagens_eventos where tipo = 'clicada' and mensagem_id = (select mensagem_id from public.videos_envios
                   where id = (select (v::jsonb->>'envio_id')::bigint from vd where chave = 'wpp'))), 'abertura vira evento "clicada" da mensagem');
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select teste.ok((select (v->>'envios')::int = 1 and (v->>'abertos')::int = 1 from jsonb_array_elements(public.rpc_videos(1)->'videos') v where (v->>'id')::bigint = (select v::bigint from vd where chave = 'inst')),
  'biblioteca mostra envios e aberturas por vídeo');

-- limites e descadastro
reset role;
insert into public.videos(ies_id, tipo, titulo, url, aprovado_em, aprovado_por) values (1, 'processo_seletivo', 'Como funciona o ingresso', 'https://youtu.be/proc01', now(), teste.id('gestor_a'));
insert into public.videos(ies_id, tipo, titulo, url, aprovado_em, aprovado_por) values (1, 'infraestrutura', 'Tour pelo campus', 'https://youtu.be/tour01', now(), teste.id('gestor_a'));
insert into vd select 'proc', id::text from public.videos where url = 'https://youtu.be/proc01';
insert into vd select 'tour', id::text from public.videos where url = 'https://youtu.be/tour01';
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
select public.rpc_enviar_video((select v::bigint from vd where chave = 'op'), (select v::bigint from vd where chave = 'proc'), 'manual');
select teste.erro(format('select public.rpc_enviar_video(%s, %s)', (select v from vd where chave = 'op'), (select v::bigint from vd where chave = 'tour')),
  '54000', 'no máximo 3 vídeos por candidato em 24 horas');
reset role;
update public.videos_envios set enviado_em = enviado_em - interval '2 days' where oportunidade_id = (select v::bigint from vd where chave = 'op');
update public.pessoas set optout_whatsapp = true where id = (select v::bigint from vd where chave = 'pessoa');
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
select teste.erro(format('select public.rpc_enviar_video(%s, %s, %L)', (select v from vd where chave = 'op'), (select v::bigint from vd where chave = 'tour'), 'whatsapp'),
  '55000', 'candidato descadastrado do WhatsApp não recebe vídeo por ele');
reset role;
update public.pessoas set optout_whatsapp = false where id = (select v::bigint from vd where chave = 'pessoa');
update public.ies set videos_link_rastreado = false where id = 1;
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
insert into vd select 'direto', public.rpc_enviar_video((select v::bigint from vd where chave = 'op'), (select v::bigint from vd where chave = 'tour'), 'manual')::text;
reset role;
select teste.ok((select r->>'texto' like '%https://youtu.be/tour01%' and not (r->>'rastreado')::boolean
                   and (select token_hash is null from public.videos_envios where id = (r->>'envio_id')::bigint) from (select v::jsonb r from vd where chave = 'direto') x),
  'sem rastreio: vai o link direto do vídeo (prévia no WhatsApp)');
update public.ies set videos_link_rastreado = true where id = 1;

-- vídeo desativado: o link deixa de abrir
update public.videos set ativo = false where id = (select v::bigint from vd where chave = 'inst');
set role anon;
select set_config('request.jwt.claim.sub', '', false);
select teste.erro(format('select public.rpc_publico_video(%L)', (select v from vd where chave = 'tok_manual')), 'P0002', 'vídeo desativado não abre mais');
reset role;
update public.videos set ativo = true where id = (select v::bigint from vd where chave = 'inst');

-- agente comercial
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
insert into vd select 'chave', public.rpc_criar_chave_integracao(1, 'Agente vídeos', array['agente'])->>'chave';
select public.rpc_configurar_agente(1, '{"agente_ativo":true}');
reset role;
insert into vd select 'op2', o.id::text from public.oportunidades o join public.pessoas p on p.id = o.pessoa_id
  where o.ies_id = 1 and o.curso_id = 1 and o.id <> (select v::bigint from vd where chave = 'op') and o.etapa in ('novo','contato','inscrito')
    and p.anonimizada_em is null order by o.id limit 1;
update public.pessoas set optout_whatsapp = false, whatsapp_invalido_em = null, telefone = coalesce(telefone, '119' || lpad(id::text, 8, '0'))
 where id = (select pessoa_id from public.oportunidades where id = (select v::bigint from vd where chave = 'op2'));
insert into public.videos(ies_id, tipo, titulo, url) values (1, 'depoimento', 'Depoimento sem aprovação', 'https://youtu.be/dep01');
insert into vd select 'dep', id::text from public.videos where url = 'https://youtu.be/dep01';
set role anon;
select set_config('request.jwt.claim.sub', '', false);
select teste.ok((select bool_and((v->>'aprovado')::boolean) and count(*) >= 2 from jsonb_array_elements(
                   public.rpc_api_videos((select v from vd where chave = 'chave'), (select v::bigint from vd where chave = 'op2'))->'videos') v), 'agente vê só vídeos aprovados');
insert into vd select 'ag', public.rpc_api_enviar_video((select v from vd where chave = 'chave'), (select v::bigint from vd where chave = 'op2'), (select v::bigint from vd where chave = 'inst'))::text;
select teste.erro(format('select public.rpc_api_enviar_video(%L, %s, %s)', (select v from vd where chave = 'chave'), (select v from vd where chave = 'op2'),
  (select v::bigint from vd where chave = 'dep')), '55000', 'agente não envia vídeo não aprovado');
reset role;
select teste.ok((select origem = 'agente' and usuario_id is null and canal = 'manual' from public.videos_envios where id = (select (v::jsonb->>'envio_id')::bigint from vd where chave = 'ag')),
  'envio do agente registrado como agente');
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select public.rpc_configurar_agente(1, '{"agente_ativo":false}');

-- automação: só leads que chegaram depois de ligada; institucional primeiro, curso depois do intervalo
select teste.erro($q$select public.rpc_configurar_automacao(1, 'videos', true, '{"horas_curso": 0}')$q$, '22023', 'intervalo inválido recusado');
select public.rpc_configurar_automacao(1, 'videos', true, '{"horas_curso": 24}');
reset role;
update public.automacoes set alterada_em = now() - interval '1 hour' where ies_id = 1 and codigo = 'videos';
insert into vd select 'op3', o.id::text from public.oportunidades o join public.pessoas p on p.id = o.pessoa_id
  where o.ies_id = 1 and o.curso_id = 1 and o.id not in (select v::bigint from vd where chave in ('op','op2')) and o.etapa in ('novo','contato','inscrito')
    and p.anonimizada_em is null and not exists (select 1 from public.videos_envios e where e.oportunidade_id = o.id) order by o.id limit 1;
update public.pessoas set optout_whatsapp = false, whatsapp_invalido_em = null, telefone = coalesce(telefone, '119' || lpad(id::text, 8, '0'))
 where id = (select pessoa_id from public.oportunidades where id = (select v::bigint from vd where chave = 'op3'));
update public.oportunidades set criado_em = now() - interval '10 minutes' where id = (select v::bigint from vd where chave = 'op3');
update public.oportunidades set criado_em = least(criado_em, now() - interval '2 hours') where ies_id = 1 and id <> (select v::bigint from vd where chave = 'op3');
insert into vd select 'auto1', privado.auto_videos(1, 24)::text;
select teste.ok((select (v::jsonb->>'institucionais')::int = 1 and (v::jsonb->>'do_curso')::int = 0 from vd where chave = 'auto1'), 'automação: só o lead novo recebe, e o institucional primeiro');
select teste.ok((select w.tipo = 'institucional' and e.origem = 'automacao' and e.mensagem_id is not null from public.videos_envios e join public.videos w on w.id = e.video_id
                   where e.oportunidade_id = (select v::bigint from vd where chave = 'op3')), 'envio da automação pela caixa de saída');
select teste.ok((privado.auto_videos(1, 24)->>'institucionais')::int = 0, 'automação não repete');
update public.videos_envios set enviado_em = now() - interval '25 hours' where oportunidade_id = (select v::bigint from vd where chave = 'op3');
select teste.ok((privado.auto_videos(1, 24)->>'do_curso')::int = 1, 'passado o intervalo, vai o vídeo do curso');
select teste.ok((select count(*) = 2 and bool_or(w.tipo = 'coordenador') from public.videos_envios e join public.videos w on w.id = e.video_id
                   where e.oportunidade_id = (select v::bigint from vd where chave = 'op3')), 'coordenação primeiro entre os vídeos do curso');
update public.automacoes set ativa = false where ies_id = 1 and codigo = 'videos';
update public.ies set endereco_publico = null where id = 1;
select teste.ok((privado.auto_videos(1, 24)->>'sem_endereco_publico')::int = 1, 'automação não envia link quebrado sem endereço público');

-- demonstração (criada no teste 118): vídeos fictícios, envios e restauração que mantém a biblioteca
select teste.ok((select count(*) >= 3 and bool_and(url like 'https://exemplo.invalid/%') from public.videos v join public.ies i on i.id = v.ies_id where i.demonstracao),
  'demonstração com vídeos fictícios');
select teste.ok(exists (select 1 from public.videos_envios e join public.ies i on i.id = e.ies_id where i.demonstracao and e.primeiro_clique_em is not null),
  'demonstração com envios e aberturas');
insert into vd select 'demo', min(id)::text from public.ies where demonstracao;
insert into vd select 'demo_videos', count(*)::text from public.videos where ies_id = (select v::bigint from vd where chave = 'demo');
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('master')::text, false);
select public.rpc_restaurar_demo((select v::bigint from vd where chave = 'demo'));
reset role;
select teste.ok((select count(*)::text = (select v from vd where chave = 'demo_videos') from public.videos where ies_id = (select v::bigint from vd where chave = 'demo'))
  and exists (select 1 from public.videos_envios where ies_id = (select v::bigint from vd where chave = 'demo')), 'restaurar a demonstração mantém os vídeos e recria os envios');
insert into vd select 'tok_demo', privado.novo_token();
insert into public.videos_envios(ies_id, video_id, oportunidade_id, canal, origem, token_hash)
select w.ies_id, w.id, (select o.id from public.oportunidades o where o.ies_id = w.ies_id order by o.id limit 1), 'manual', 'equipe', privado.hash_token((select v from vd where chave = 'tok_demo'))
  from public.videos w where w.ies_id = (select v::bigint from vd where chave = 'demo') and w.tipo = 'institucional' order by w.id limit 1;
set role anon;
select set_config('request.jwt.claim.sub', '', false);
select teste.ok((public.rpc_publico_video((select v from vd where chave = 'tok_demo'))->>'demonstracao')::boolean, 'link da demonstração avisa que o vídeo é fictício');
reset role;
