-- Matrícula 360° — migração 46 (atendimento WhatsApp nativo), PARTE A de 3: permissões, tabelas e funções de apoio.
-- Para o SQL Editor do projeto jbimijcvvekomovodfze. Requer as migrações anteriores (até a 045).
-- CONFIRA o projeto na URL antes de executar. Idempotente. Transação única. A última linha deve ser commit;
begin;
-- Matrícula 360° — migração 46: atendimento WhatsApp nativo (fase 1, robô determinístico, sem IA).
--   * Desenho aprovado pelo responsável em 07/12/2026 (docs/unitop/ATENDIMENTO-WHATSAPP.md): o canal WhatsApp passa a ser
--     peça do próprio Matrícula 360°; o sistema continua sendo a fonte da verdade e a memória da conversa.
--   * Robô por regra: identifica-se, envia o vídeo institucional, pergunta graduação ou pós, lista os cursos da oferta oficial,
--     cria o lead, manda a ficha e o vídeo do curso. Qualquer dúvida livre, pedido de atendente, reclamação, menor de idade,
--     Colégio/técnico, aproveitamento ou áudio vai para a fila da equipe, com as sugestões do Coach (migração 44).
--   * Link do portal só com proposta aprovada e vigente e "Sim" explícito do candidato; sem proposta, o pedido de inscrição
--     vai para a fila com prioridade alta (o consultor monta a proposta).
--   * Descadastro pela própria conversa ("sair", "parar"...), com confirmação; quem pediu para sair só volta com "Sim" explícito.
--   * Arquivos recebidos não são guardados (só o tipo): documentos vão só pelo portal.
--   * Nasce desligado: sem número da Meta configurado e ligado pelo gestor, nada sai. Enquanto desligado, o gestor testa o robô
--     pelo simulador da tela (mensagens "simuladas"). IA travada por restrição (wa_config_ia_desligada), como o Coach v2.
--   * Recepção e envio pela Meta ficam para as Edge Functions (etapa 2), que falam com o banco por chave de integração com o
--     escopo novo "whatsapp" (limite por minuto, auditoria e revogação já existentes).
--   * Texto das mensagens guardado por 180 dias [Não verificado: prazo a validar com o encarregado de dados].
-- Idempotente.

insert into public.matriz_permissoes(operacao, modulo, descricao, papeis, abrangencia_minima, rpc) values
  ('whatsapp.ver',        'CRM Educacional', 'Ver as conversas do atendimento WhatsApp', array['gestor','coordenador','comercial'], 'curso', 'rpc_wa_painel'),
  ('whatsapp.atender',    'CRM Educacional', 'Assumir, responder, enviar vídeo, devolver ao robô e encerrar conversas do WhatsApp', array['gestor','coordenador','comercial'], 'curso', 'rpc_wa_responder'),
  ('whatsapp.configurar', 'Governança Institucional', 'Configurar o número, o robô e o horário do WhatsApp; usar o simulador', array['gestor'], 'ies', 'rpc_wa_configurar')
on conflict (operacao) do update set modulo = excluded.modulo, descricao = excluded.descricao, papeis = excluded.papeis,
  abrangencia_minima = excluded.abrangencia_minima, rpc = excluded.rpc;

-- Nível do curso (o robô pergunta graduação ou pós). Padrão: graduação.
alter table public.cursos add column if not exists nivel text not null default 'graduacao' check (nivel in ('graduacao','pos'));

-- Escopo novo da chave de integração: whatsapp (usado pelas Edge Functions do canal).
do $$ begin
  alter table public.chaves_integracao drop constraint if exists chaves_integracao_escopos_check;
  alter table public.chaves_integracao add constraint chaves_integracao_escopos_check
    check (escopos <@ array['leads','agente','envio','conversoes','indicadores','whatsapp'] and cardinality(escopos) between 1 and 6
           and (not ('indicadores' = any (escopos)) or cardinality(escopos) = 1));
end $$;

create or replace function public.rpc_criar_chave_integracao(p_ies bigint, p_nome text, p_escopos text[])
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v text := 'm360_' || privado.novo_token(); v_id bigint;
begin
  perform privado.autorizar(p_ies, 'agente.configurar');
  if length(coalesce(trim(p_nome), '')) not between 3 and 80 then raise exception 'Dê um nome à chave (3 a 80 caracteres)' using errcode = '22023'; end if;
  if p_escopos is null or cardinality(p_escopos) = 0 or not (p_escopos <@ array['leads','agente','envio','conversoes','indicadores','whatsapp']) then
    raise exception 'Escopos válidos: leads, agente, envio, conversoes, indicadores, whatsapp' using errcode = '22023';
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

-- ---------------------------------------------------------------- tabelas
create table if not exists public.wa_config (
  ies_id bigint primary key references public.ies(id),
  ativo boolean not null default false,
  phone_number_id text check (phone_number_id ~ '^\d{6,20}$'),
  numero_exibido text check (length(numero_exibido) <= 30),
  coorte text check (coorte ~ '^\d{4}\.[12]$'),
  horario jsonb not null default '{"inicio":"08:00","fim":"20:00","dias":[1,2,3,4,5,6]}'::jsonb,
  boas_vindas text check (length(boas_vindas) between 10 and 500),
  aviso_privacidade_url text check (aviso_privacidade_url ~ '^https://[^\s/@]+\.[a-z]{2,}(/\S*)?$' and length(aviso_privacidade_url) <= 300),
  enviar_videos boolean not null default true,
  ia_ativo boolean not null default false constraint wa_config_ia_desligada check (not ia_ativo),
  atualizado_por uuid references public.usuarios(id),
  atualizado_em timestamptz not null default now(),
  check (not ativo or phone_number_id is not null)
);
create table if not exists public.wa_conversas (
  id bigint generated always as identity primary key,
  ies_id bigint not null references public.ies(id),
  wa_id text not null check (wa_id ~ '^\d{10,15}$'),
  telefone text not null check (telefone ~ '^\d{10,13}$'),
  nome_perfil text check (length(nome_perfil) <= 80),
  pessoa_id bigint references public.pessoas(id),
  oportunidade_id bigint references public.oportunidades(id),
  estado text not null default 'robo' check (estado in ('robo','fila','humano','encerrada')),
  passo text not null default 'inicio' check (passo in ('inicio','nivel','curso','menu','duvida','confirmar_link','optin')),
  contexto jsonb not null default '{}'::jsonb,
  motivo text check (length(motivo) <= 160),
  prioridade int not null default 0 check (prioridade between 0 and 2),
  fila_desde timestamptz,
  respondida_em timestamptz,
  atendente_id uuid references public.usuarios(id),
  coach_sugestao_id bigint references public.coach_sugestoes(id),
  optout_em timestamptz,
  simulada boolean not null default false,
  ultima_entrada_em timestamptz,
  janela_ate timestamptz,
  criado_em timestamptz not null default now(),
  atualizado_em timestamptz not null default now(),
  encerrada_em timestamptz,
  unique (ies_id, wa_id)
);
create table if not exists public.wa_mensagens (
  id bigint generated always as identity primary key,
  ies_id bigint not null references public.ies(id),
  conversa_id bigint not null references public.wa_conversas(id),
  direcao text not null check (direcao in ('entrada','saida')),
  autor text not null check (autor in ('candidato','robo','equipe','sistema')),
  tipo text not null check (tipo in ('texto','resposta','midia','botoes','lista','outro')),
  texto text check (length(texto) <= 4096),
  opcoes jsonb,
  midia text check (midia in ('imagem','documento','audio','video','figurinha','localizacao','contato','outro')),
  id_externo text check (length(id_externo) <= 160),
  status text not null check (status in ('recebida','simulada','pendente','reservada','enviada','entregue','lida','falhou')),
  erro text check (length(erro) <= 300),
  tentativas int not null default 0,
  usuario_id uuid references public.usuarios(id),
  video_id bigint references public.videos(id),
  em timestamptz not null default now(),
  enviada_em timestamptz,
  reservada_em timestamptz
);
create unique index if not exists wa_mensagens_externo on public.wa_mensagens(ies_id, id_externo) where id_externo is not null;
create index if not exists wa_mensagens_conversa on public.wa_mensagens(conversa_id, id);
create index if not exists wa_mensagens_pendentes on public.wa_mensagens(ies_id, status) where status in ('pendente','reservada');
create index if not exists wa_mensagens_em on public.wa_mensagens(ies_id, em);
create index if not exists wa_mensagens_usuario on public.wa_mensagens(usuario_id);
create index if not exists wa_mensagens_video on public.wa_mensagens(video_id);
create index if not exists wa_conversas_estado on public.wa_conversas(ies_id, estado, atualizado_em desc);
create index if not exists wa_conversas_pessoa on public.wa_conversas(pessoa_id);
create index if not exists wa_conversas_op on public.wa_conversas(oportunidade_id);
create index if not exists wa_conversas_atendente on public.wa_conversas(atendente_id);
create index if not exists wa_conversas_coach on public.wa_conversas(coach_sugestao_id);
create index if not exists wa_config_atualizado_por on public.wa_config(atualizado_por);
do $$ declare t text; begin
  foreach t in array array['wa_config','wa_conversas','wa_mensagens'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'privado' and p.proname = 'mfa_ok') then
      execute format('drop policy if exists mfa_obrigatorio on public.%I; create policy mfa_obrigatorio on public.%I as restrictive for all to authenticated using ((select privado.mfa_ok()))', t, t);
    end if;
  end loop;
end $$;

-- ---------------------------------------------------------------- apoio
-- Telefone do WhatsApp (55 + DDD + número) para o formato do cadastro (DDD + número).
create or replace function privado.wa_tel(p text) returns text
language sql immutable set search_path = '' as $$
  select case when d ~ '^55\d{10,11}$' then substr(d, 3) else d end
    from (select regexp_replace(coalesce(p, ''), '\D', '', 'g') d) x
$$;

-- Coorte do lead: a configurada; senão, a próxima entrada (jan–abr: AAAA.1; mai–out: AAAA.2; nov–dez: AAAA+1.1).
create or replace function privado.wa_coorte(p_ies bigint) returns text
language sql stable security definer set search_path = '' as $$
  select coalesce((select coorte from public.wa_config where ies_id = p_ies),
    case when m <= 4 then y::text || '.1' when m <= 10 then y::text || '.2' else (y + 1)::text || '.1' end)
    from (select extract(month from now() at time zone 'America/Sao_Paulo')::int m, extract(year from now() at time zone 'America/Sao_Paulo')::int y) d
$$;

create or replace function privado.wa_no_horario(p_ies bigint) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select extract(dow from (now() at time zone 'America/Sao_Paulo'))::text in (select jsonb_array_elements_text(c.horario->'dias'))
     and to_char(now() at time zone 'America/Sao_Paulo', 'HH24:MI') >= c.horario->>'inicio'
     and to_char(now() at time zone 'America/Sao_Paulo', 'HH24:MI') < c.horario->>'fim'
    from public.wa_config c where c.ies_id = p_ies), true)
$$;

create or replace function privado.wa_horario_texto(p_ies bigint) returns text
language sql stable security definer set search_path = '' as $$
  select coalesce((select string_agg(case d when '0' then 'dom' when '1' then 'seg' when '2' then 'ter' when '3' then 'qua' when '4' then 'qui' when '5' then 'sex' else 'sáb' end, ', ' order by d)
                      || ', das ' || (c.horario->>'inicio') || ' às ' || (c.horario->>'fim')
                     from public.wa_config c, jsonb_array_elements_text(c.horario->'dias') d where c.ies_id = p_ies group by c.horario), 'em horário comercial')
$$;

create or replace function privado.wa_reais(p_centavos int) returns text
language sql immutable set search_path = '' as $$
  select 'R$ ' || translate(to_char(p_centavos / 100.0, 'FM999,999,990.00'), ',.', '.,')
$$;

-- Grava uma mensagem de saída (robô, equipe ou sistema). Com o canal ligado fica pendente para a Edge Function; desligado, simulada.
create or replace function privado.wa_sair(p_conv bigint, p_autor text, p_tipo text, p_texto text, p_opcoes jsonb default null,
                                          p_usuario uuid default null, p_video bigint default null) returns bigint
language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas; v_id bigint; v_ativo boolean;
begin
  select * into cv from public.wa_conversas where id = p_conv;
  select coalesce(c.ativo, false) and not cv.simulada into v_ativo from public.ies i left join public.wa_config c on c.ies_id = i.id where i.id = cv.ies_id;
  insert into public.wa_mensagens(ies_id, conversa_id, direcao, autor, tipo, texto, opcoes, status, usuario_id, video_id)
  values (cv.ies_id, p_conv, 'saida', p_autor, p_tipo, left(p_texto, 4096), p_opcoes, case when v_ativo then 'pendente' else 'simulada' end, p_usuario, p_video)
  returning id into v_id;
  return v_id;
end $$;

-- Passa a conversa para a fila da equipe e avisa o candidato (com o horário, se fora dele).
create or replace function privado.wa_fila(p_conv bigint, p_motivo text, p_prioridade int, p_aviso text default null) returns void
language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas;
begin
  select * into cv from public.wa_conversas where id = p_conv;
  update public.wa_conversas set estado = 'fila', motivo = left(p_motivo, 160), prioridade = greatest(prioridade, p_prioridade), fila_desde = coalesce(fila_desde, now()),
         respondida_em = case when fila_desde is null then null else respondida_em end, atualizado_em = now() where id = p_conv;
  perform privado.wa_sair(p_conv, 'robo', 'texto',
    case when privado.wa_no_horario(cv.ies_id) then coalesce(p_aviso, 'Certo! Vou te passar para alguém da nossa equipe, que continua com você por aqui em instantes.')
         else coalesce(p_aviso, 'Certo! Vou te passar para a nossa equipe.') || ' Nosso atendimento funciona ' || privado.wa_horario_texto(cv.ies_id)
              || '. Sua mensagem ficou registrada e respondemos assim que o atendimento abrir.' end);
end $$;

-- Pergunta inicial (graduação ou pós; sem cursos de pós, vai direto aos cursos).
create or replace function privado.wa_perguntar_nivel(p_conv bigint, p_prefixo text default null) returns void
language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas; tem_pos boolean;
begin
  select * into cv from public.wa_conversas where id = p_conv;
  tem_pos := exists (select 1 from public.cursos where ies_id = cv.ies_id and nivel = 'pos');
  perform privado.wa_sair(p_conv, 'robo', 'botoes', coalesce(p_prefixo || ' ', '') || 'Como posso te ajudar?',
    case when tem_pos then '[{"id":"grad","titulo":"Graduação"},{"id":"pos","titulo":"Pós-graduação"},{"id":"equipe","titulo":"Falar com a equipe"}]'::jsonb
         else '[{"id":"cursos","titulo":"Ver os cursos"},{"id":"equipe","titulo":"Falar com a equipe"}]'::jsonb end);
  update public.wa_conversas set passo = 'nivel', atualizado_em = now() where id = p_conv;
end $$;

-- Lista de cursos (até 9 por página + "ver mais"), filtrada por nível e, se houver, por texto.
create or replace function privado.wa_listar_cursos(p_conv bigint, p_nivel text, p_offset int default 0, p_ids bigint[] default null) returns void
language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas; itens jsonb; total int;
begin
  select * into cv from public.wa_conversas where id = p_conv;
  select count(*) into total from public.cursos c where c.ies_id = cv.ies_id and (p_nivel is null or c.nivel = p_nivel) and (p_ids is null or c.id = any (p_ids));
  select coalesce(jsonb_agg(jsonb_build_object('id', 'curso:' || x.id, 'titulo', left(x.nome, 24),
           'descricao', left(case when x.turno = x.modalidade then x.turno else x.turno || ' · ' || x.modalidade end || ' · ' || x.campus, 72)) order by x.nome, x.turno), '[]'::jsonb)
    into itens
    from (select c.id, c.nome, c.turno, c.modalidade, cp.nome campus from public.cursos c join public.campus cp on cp.id = c.campus_id
           where c.ies_id = cv.ies_id and (p_nivel is null or c.nivel = p_nivel) and (p_ids is null or c.id = any (p_ids))
           order by c.nome, c.turno offset p_offset limit 9) x;
  if total > p_offset + 9 then itens := itens || jsonb_build_object('id', 'mais:' || (p_offset + 9), 'titulo', 'Ver mais cursos', 'descricao', ''); end if;
  perform privado.wa_sair(p_conv, 'robo', 'lista', case when p_offset = 0 then 'Escolha o curso que te interessa:' else 'Mais cursos:' end,
    jsonb_build_object('botao', 'Ver cursos', 'itens', itens));
  update public.wa_conversas set passo = 'curso', contexto = contexto || jsonb_build_object('nivel', p_nivel), atualizado_em = now() where id = p_conv;
end $$;

-- Liga a conversa ao cadastro: acha a pessoa pelo telefone (DDD + 8 últimos dígitos, por causa do nono dígito) ou cria;
-- acha ou cria a oportunidade do curso na coorte de captação. Base legal: o próprio candidato procurou a instituição.
create or replace function privado.wa_vincular(p_conv bigint, p_curso bigint) returns bigint
language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas; c public.cursos; p public.pessoas; o public.oportunidades; v_coorte text; v_resp uuid; v_nome text;
begin
  select * into cv from public.wa_conversas where id = p_conv for update;
  select * into c from public.cursos where id = p_curso and ies_id = cv.ies_id;
  v_coorte := privado.wa_coorte(cv.ies_id);
  if cv.pessoa_id is not null then select * into p from public.pessoas where id = cv.pessoa_id and anonimizada_em is null; end if;
  if p.id is null then
    select * into p from public.pessoas where ies_id = cv.ies_id and anonimizada_em is null and telefone is not null
       and (telefone = cv.telefone or (left(telefone, 2) = left(cv.telefone, 2) and right(telefone, 8) = right(cv.telefone, 8)))
     order by (telefone = cv.telefone) desc, id limit 1;
  end if;
  if p.id is null then
    v_nome := coalesce(nullif(regexp_replace(trim(coalesce(cv.nome_perfil, '')), '[[:cntrl:]]', '', 'g'), ''), '');
    if length(v_nome) < 3 then v_nome := 'Contato WhatsApp ' || right(cv.telefone, 4); end if;
    insert into public.pessoas(ies_id, nome, telefone, base_legal, origem)
    values (cv.ies_id, left(v_nome, 120), cv.telefone, 'procedimentos_preliminares_contrato', case when cv.simulada then 'WhatsApp (simulação)' else 'WhatsApp' end)
    returning * into p;
  end if;
  select * into o from public.oportunidades where pessoa_id = p.id and curso_id = c.id and coorte = v_coorte;
  if not found then
    v_resp := privado.distribuir(cv.ies_id, c.id);
    insert into public.oportunidades(ies_id, curso_id, pessoa_id, forma_ingresso, coorte, responsavel_id, origem_lead)
    values (cv.ies_id, c.id, p.id, case when c.nivel = 'pos' then 'pos_graduacao' else 'vestibular' end, v_coorte, v_resp,
            jsonb_build_object('canal', 'whatsapp', 'recebido_em', now()) || case when cv.simulada then '{"simulacao":true}'::jsonb else '{}'::jsonb end)
    returning * into o;
    perform privado.auditar(cv.ies_id, 'oportunidade.criar', 'oportunidade', o.id::text, jsonb_build_object('curso_id', c.id, 'coorte', v_coorte,
      'origem', 'whatsapp', 'base_legal', p.base_legal, 'responsavel_id', v_resp, 'simulacao', cv.simulada));
  end if;
  update public.wa_conversas set pessoa_id = p.id, oportunidade_id = o.id, atualizado_em = now() where id = p_conv;
  return o.id;
end $$;

-- Ficha do curso (só dados da oferta oficial) + vídeo do curso + próximos passos.
create or replace function privado.wa_apresentar_curso(p_conv bigint) returns void
language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas; o public.oportunidades; c public.cursos; i public.ies; cfg public.wa_config; v public.videos; t text; r jsonb;
begin
  select * into cv from public.wa_conversas where id = p_conv;
  select * into o from public.oportunidades where id = cv.oportunidade_id;
  select * into c from public.cursos where id = o.curso_id;
  select * into i from public.ies where id = cv.ies_id;
  select * into cfg from public.wa_config where ies_id = cv.ies_id;
  t := '*' || c.nome || '* (' || c.turno || ', ' || c.modalidade || ') · ' || (select nome from public.campus where id = c.campus_id)
       || E'\nMensalidade: ' || privado.wa_reais(c.mensalidade_centavos) || ' (valor oficial)';
  if nullif(c.ficha->>'duracao', '') is not null then t := t || E'\nDuração: ' || left(c.ficha->>'duracao', 200); end if;
  if nullif(c.ficha->>'inicio', '') is not null then t := t || E'\nInício: ' || left(c.ficha->>'inicio', 200); end if;
  if nullif(c.ficha->>'condicao_vigente', '') is not null then t := t || E'\nCondição vigente: ' || left(c.ficha->>'condicao_vigente', 300); end if;
  perform privado.wa_sair(p_conv, 'robo', 'texto', t);
  if coalesce(cfg.enviar_videos, true) then
    select * into v from public.videos where ies_id = cv.ies_id and curso_id = c.id and ativo and aprovado_em is not null
     order by case tipo when 'coordenador' then 0 when 'curso' then 1 else 2 end, ordem, id limit 1;
    if v.id is not null then
      if i.videos_link_rastreado and i.endereco_publico is null then
        perform privado.wa_sair(p_conv, 'robo', 'texto', privado.render(replace(coalesce(v.mensagem, privado.video_mensagem_padrao(v.tipo)), '{{video}}', v.url), o.id), null, null, v.id);
      else
        begin
          r := privado.video_enviar(o.id, v.id, 'manual', 'automacao', null);
          perform privado.wa_sair(p_conv, 'robo', 'texto', r->>'texto', null, null, v.id);
        exception when others then null;  -- limite de vídeos ou reenvio recente: segue sem o vídeo
        end;
      end if;
    end if;
  end if;
  perform privado.wa_sair(p_conv, 'robo', 'botoes', 'Como quer seguir?',
    '[{"id":"inscrever","titulo":"Quero me inscrever"},{"id":"duvida","titulo":"Tenho uma dúvida"},{"id":"equipe","titulo":"Falar com a equipe"}]'::jsonb);
  update public.wa_conversas set passo = 'menu', contexto = contexto - 'falhas', atualizado_em = now() where id = p_conv;
end $$;

-- Saudação: identificação, aviso de privacidade, vídeo institucional e a primeira pergunta.
create or replace function privado.wa_saudar(p_conv bigint) returns void
language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas; i public.ies; cfg public.wa_config; v public.videos; v_nome text;
begin
  select * into cv from public.wa_conversas where id = p_conv;
  select * into i from public.ies where id = cv.ies_id;
  select * into cfg from public.wa_config where ies_id = cv.ies_id;
  v_nome := coalesce((select split_part(x.nome, ' ', 1) from public.pessoas x where x.id = cv.pessoa_id and x.anonimizada_em is null and x.nome not like 'Contato WhatsApp%'),
                   nullif(split_part(regexp_replace(trim(coalesce(cv.nome_perfil, '')), '[[:cntrl:]]', '', 'g'), ' ', 1), ''));
  perform privado.wa_sair(p_conv, 'robo', 'texto',
    coalesce(replace(replace(cfg.boas_vindas, '{{nome}}', coalesce(v_nome, '')), '{{instituicao}}', i.nome),
             'Olá' || coalesce(', ' || left(v_nome, 40), '') || '! Aqui é o atendimento digital da ' || i.nome || '.')
    || coalesce(E'\nAviso de privacidade: ' || cfg.aviso_privacidade_url, ''));
  if coalesce(cfg.enviar_videos, true) then
    select * into v from public.videos where ies_id = cv.ies_id and curso_id is null and tipo = 'institucional' and ativo and aprovado_em is not null order by ordem, id limit 1;
    if v.id is not null then
      perform privado.wa_sair(p_conv, 'robo', 'texto', 'Para começar, um vídeo rápido sobre a ' || i.nome || ': ' || v.url, null, null, v.id);
    end if;
  end if;
  perform privado.wa_perguntar_nivel(p_conv);
end $$;

-- Link do portal (mesmas regras do agente: proposta aprovada e vigente, 5 links por dia, link pessoal).
create or replace function privado.wa_link_portal(p_conv bigint) returns text
language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas; o public.oportunidades; pr public.propostas; t text; v_end text;
begin
  select * into cv from public.wa_conversas where id = p_conv;
  select * into o from public.oportunidades where id = cv.oportunidade_id for update;
  select endereco_publico into v_end from public.ies where id = cv.ies_id;
  if v_end is null or o.etapa not in ('inscrito','pre_matricula','matricula_comercial') then return null; end if;
  if o.etapa = 'inscrito' then
    select * into pr from public.propostas where oportunidade_id = o.id and status = 'aprovada' and validade >= now() order by id desc limit 1;
    if not found then return null; end if;
    update public.oportunidades set etapa = 'pre_matricula', versao = versao + 1 where id = o.id;
    perform privado.auditar(cv.ies_id, 'oportunidade.etapa', 'oportunidade', o.id::text, jsonb_build_object('de', 'inscrito', 'para', 'pre_matricula', 'por', 'robo_whatsapp', 'proposta_id', pr.id));
  end if;
  if (select count(*) from public.auditoria where ies_id = cv.ies_id and acao = 'portal.gerar_acesso' and entidade_id = o.id::text and em > now() - interval '1 day') >= 5 then
    return null;
  end if;
  t := privado.emitir_acesso(o.pessoa_id, null);
  perform privado.auditar(cv.ies_id, 'portal.gerar_acesso', 'oportunidade', o.id::text, jsonb_build_object('validade_dias', 90, 'por', 'robo_whatsapp'));
  return v_end || '/portal#' || t;
end $$;

create or replace function privado.wa_pode_link(p_conv bigint) returns boolean
language sql stable security definer set search_path = '' as $$
  select i.endereco_publico is not null and (o.etapa in ('pre_matricula','matricula_comercial')
         or (o.etapa = 'inscrito' and exists (select 1 from public.propostas pr where pr.oportunidade_id = o.id and pr.status = 'aprovada' and pr.validade >= now())))
    from public.wa_conversas cv join public.oportunidades o on o.id = cv.oportunidade_id join public.ies i on i.id = cv.ies_id where cv.id = p_conv
$$;

-- permissões desta parte
do $$ declare f record; begin
  for f in select p.oid::regprocedure a from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'privado' and p.proname = any (array['wa_tel', 'wa_coorte', 'wa_no_horario', 'wa_horario_texto', 'wa_reais', 'wa_sair', 'wa_fila', 'wa_perguntar_nivel', 'wa_listar_cursos', 'wa_vincular', 'wa_apresentar_curso', 'wa_saudar', 'wa_link_portal', 'wa_pode_link']) loop
    execute format('revoke execute on function %s from public, anon', f.a);
  end loop;
end $$;
revoke execute on all functions in schema public from public, anon;
do $$ declare f record; begin
  for f in select p.oid::regprocedure a from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname = any (array['rpc_criar_chave_integracao']) loop
    execute format('grant execute on function %s to authenticated', f.a);
  end loop;
end $$;
select privado.conceder_publico();

commit;
