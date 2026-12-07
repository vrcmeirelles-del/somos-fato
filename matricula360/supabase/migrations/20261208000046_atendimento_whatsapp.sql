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


-- ---------------------------------------------------------------- robô (máquina de estados, sem IA)
-- Encaminha a dúvida livre: o Coach classifica (sem responder sozinho) e a conversa vai para a fila com as sugestões prontas.
create or replace function privado.wa_duvida(p_conv bigint, p_texto text) returns void
language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas; r jsonb; cat text;
begin
  select * into cv from public.wa_conversas where id = p_conv;
  if cv.oportunidade_id is not null and length(coalesce(trim(p_texto), '')) between 2 and 2000 then
    begin
      r := privado.coach_nucleo(cv.oportunidade_id, p_texto, 'whatsapp', null, true, 'agente');
      cat := r->'categorias'->0->>'categoria';
      update public.wa_conversas set coach_sugestao_id = (r->>'sugestao_id')::bigint where id = p_conv;
    exception when others then r := null;
    end;
  end if;
  perform privado.wa_fila(p_conv, 'Dúvida' || coalesce(' (' || case cat when 'preco' then 'preço' when 'horario' then 'horário' when 'distancia' then 'distância'
      when 'documentacao' then 'documentação' when 'concorrencia' then 'concorrência' when 'familia' then 'família' when 'vou_pensar' then 'vai pensar'
      when 'ead_qualidade' then 'qualidade do EaD' else replace(cat, '_', ' ') end || ')', ''), case when cat in ('preco','financiamento','vou_pensar') then 1 else 0 end,
    'Obrigado! Encaminhei sua dúvida para a nossa equipe, que responde por aqui.');
end $$;

-- Não entendeu: tenta de novo uma vez; na segunda, passa para a equipe.
create or replace function privado.wa_nao_entendi(p_conv bigint) returns void
language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas; f int;
begin
  select * into cv from public.wa_conversas where id = p_conv;
  f := coalesce((cv.contexto->>'falhas')::int, 0) + 1;
  if f >= 2 then
    update public.wa_conversas set contexto = contexto - 'falhas' where id = p_conv;
    perform privado.wa_fila(p_conv, 'O robô não entendeu a mensagem', 0, null);
    return;
  end if;
  update public.wa_conversas set contexto = contexto || jsonb_build_object('falhas', f) where id = p_conv;
  if cv.passo = 'curso' then
    perform privado.wa_sair(p_conv, 'robo', 'texto', 'Não encontrei esse curso. Escolha na lista ou escreva "atendente".');
    perform privado.wa_listar_cursos(p_conv, cv.contexto->>'nivel', 0, null);
  elsif cv.passo = 'confirmar_link' then
    perform privado.wa_sair(p_conv, 'robo', 'botoes', 'Não entendi. Posso gerar seu link pessoal de inscrição?',
      '[{"id":"sim_link","titulo":"Sim, enviar o link"},{"id":"nao_link","titulo":"Agora não"}]'::jsonb);
  elsif cv.passo in ('menu','duvida') and cv.oportunidade_id is not null then
    perform privado.wa_sair(p_conv, 'robo', 'botoes', 'Não entendi. Escolha uma opção ou escreva sua dúvida:',
      '[{"id":"inscrever","titulo":"Quero me inscrever"},{"id":"duvida","titulo":"Tenho uma dúvida"},{"id":"equipe","titulo":"Falar com a equipe"}]'::jsonb);
  else
    perform privado.wa_perguntar_nivel(p_conv, 'Não entendi.');
  end if;
end $$;

-- Cursos cujo nome casa com o texto (nome contido no texto, ou texto de 4+ letras contido no nome).
create or replace function privado.wa_cursos_texto(p_ies bigint, p_txt text, p_nivel text) returns bigint[]
language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(c.id order by c.nome, c.turno), '{}') from public.cursos c
   where c.ies_id = p_ies and (p_nivel is null or c.nivel = p_nivel) and p_txt <> ''
     and (position(privado.normalizar(c.nome) in p_txt) > 0 or (length(p_txt) >= 4 and position(p_txt in privado.normalizar(c.nome)) > 0))
$$;

create or replace function privado.wa_escolher(p_conv bigint, p_ids bigint[], p_nivel text) returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  if cardinality(p_ids) = 1 then
    perform privado.wa_vincular(p_conv, p_ids[1]);
    perform privado.wa_apresentar_curso(p_conv);
    return true;
  elsif cardinality(p_ids) > 1 then
    perform privado.wa_listar_cursos(p_conv, p_nivel, 0, p_ids);
    return true;
  end if;
  return false;
end $$;

create or replace function privado.wa_robo(p_conv bigint, p_msg bigint) returns void
language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas; m public.wa_mensagens; txt text; opc text; optado boolean; motivo text; prio int := 0; v_curso bigint; v_link text;
  tem_pos boolean; v_nivel text; ids bigint[];
begin
  select * into cv from public.wa_conversas where id = p_conv;
  select * into m from public.wa_mensagens where id = p_msg;
  txt := privado.normalizar(m.texto);
  opc := m.opcoes->>'id';
  optado := cv.optout_em is not null or exists (select 1 from public.pessoas where id = cv.pessoa_id and optout_whatsapp);

  -- 1. descadastro pela conversa (vale em qualquer estado, inclusive com atendente)
  if opc is null and (txt ~ '^(sair|parar|pare|stop|cancelar|descadastrar|remover|chega)$'
                      or txt ~ '(nao quero (mais )?(receber|mensage)|para de (me )?mandar|parem de (me )?mandar|me (tira|remove|tirem) (da|dessa|desta) lista)') then
    if not optado then
      update public.pessoas set optout_whatsapp = true where id = cv.pessoa_id;
      update public.wa_conversas set optout_em = now(), estado = 'encerrada', encerrada_em = now(), passo = 'inicio', atendente_id = null, fila_desde = null,
             contexto = '{}'::jsonb, atualizado_em = now() where id = p_conv;
      perform privado.auditar(cv.ies_id, 'titular.optout', case when cv.oportunidade_id is null then 'wa_conversa' else 'oportunidade' end,
        coalesce(cv.oportunidade_id, cv.id)::text, jsonb_build_object('canais', jsonb_build_array('whatsapp'), 'por', 'candidato no WhatsApp'));
      perform privado.wa_sair(p_conv, 'robo', 'texto', 'Pronto: você não vai mais receber mensagens nossas por aqui. Se mudar de ideia, é só escrever.');
    end if;
    return;
  end if;

  -- 2. quem pediu para sair só volta com "Sim" explícito
  if optado then
    if cv.passo = 'optin' then
      if opc = 'optin_sim' or (opc is null and txt ~ '^(sim|s|quero|pode)\M') then
        update public.pessoas set optout_whatsapp = false where id = cv.pessoa_id;
        update public.wa_conversas set optout_em = null, estado = 'robo', passo = 'inicio', atualizado_em = now() where id = p_conv;
        perform privado.auditar(cv.ies_id, 'titular.optin', case when cv.oportunidade_id is null then 'wa_conversa' else 'oportunidade' end,
          coalesce(cv.oportunidade_id, cv.id)::text, jsonb_build_object('canal', 'whatsapp', 'por', 'candidato no WhatsApp'));
        perform privado.wa_saudar(p_conv);
      else
        update public.wa_conversas set estado = 'encerrada', encerrada_em = now(), passo = 'inicio', atualizado_em = now() where id = p_conv;
        perform privado.wa_sair(p_conv, 'robo', 'texto', 'Combinado: não enviaremos mensagens.');
      end if;
      return;
    end if;
    update public.wa_conversas set estado = 'robo', passo = 'optin', encerrada_em = null, atualizado_em = now() where id = p_conv;
    perform privado.wa_sair(p_conv, 'robo', 'botoes', 'Você pediu para não receber nossas mensagens por aqui. Quer voltar a conversar com a gente?',
      '[{"id":"optin_sim","titulo":"Sim, quero"},{"id":"optin_nao","titulo":"Não"}]'::jsonb);
    return;
  end if;

  -- 3. com a equipe: o robô fica mudo
  if cv.estado in ('fila','humano') then return; end if;

  -- 4. conversa encerrada: reabre
  if cv.estado = 'encerrada' then
    update public.wa_conversas set estado = 'robo', passo = 'inicio', encerrada_em = null, motivo = null, prioridade = 0, fila_desde = null, respondida_em = null,
           atendente_id = null, coach_sugestao_id = null, contexto = '{}'::jsonb, atualizado_em = now() where id = p_conv;
    select * into cv from public.wa_conversas where id = p_conv;
  end if;

  -- 5. arquivos: não guarda; áudio vai para a equipe
  if m.tipo = 'midia' then
    if m.midia = 'audio' then
      perform privado.wa_fila(p_conv, 'Áudio recebido', 0, 'Recebi seu áudio. Vou passar para alguém da equipe ouvir e te responder.');
      return;
    end if;
    if m.midia in ('imagem','documento') then
      perform privado.wa_sair(p_conv, 'robo', 'texto', 'Por segurança, fotos e documentos não são recebidos por aqui: eles entram só pelo portal de inscrição.');
    end if;
    if cv.passo = 'inicio' then perform privado.wa_saudar(p_conv); end if;
    return;
  end if;

  -- 6. transferências obrigatórias (especificação do agente, §3)
  if opc is null and txt <> '' then
    if txt ~ '\m(reclama|procon|advogad|processar|processo judicial|denunci)' then motivo := 'Reclamação ou tema jurídico'; prio := 2;
    elsif txt ~ '\m(menor de idade|sou menor|meu filho|minha filha|tenho 1[3-7] anos)' then motivo := 'Possível menor de idade'; prio := 1;
    elsif txt ~ '\m(colegio|ensino medio|ensino fundamental|curso tecnico|tecnico em)' then motivo := 'Colégio ou curso técnico';
    elsif txt ~ '\m(aproveitamento|dispensa de disciplina|transferencia|transferir|segunda graduacao)' then motivo := 'Aproveitamento ou transferência';
    elsif txt ~ '\m(atendente|humano|pessoa de verdade|falar com alguem|falar com uma pessoa|consultor|consultora|me liga|ligacao|telefonema)' then motivo := 'Pediu atendente';
    end if;
    if motivo is not null then
      if cv.passo = 'inicio' then
        perform privado.wa_sair(p_conv, 'robo', 'texto', 'Olá! Aqui é o atendimento digital da ' || (select nome from public.ies where id = cv.ies_id) || '.');
      end if;
      perform privado.wa_fila(p_conv, motivo, prio, null);
      return;
    end if;
  end if;
  if opc = 'equipe' then perform privado.wa_fila(p_conv, 'Pediu atendente', 0, null); return; end if;

  tem_pos := exists (select 1 from public.cursos where ies_id = cv.ies_id and nivel = 'pos');

  -- 7. passos
  if cv.passo = 'inicio' then
    perform privado.wa_saudar(p_conv);

  elsif cv.passo = 'nivel' then
    if opc in ('grad','pos','cursos') then
      perform privado.wa_listar_cursos(p_conv, case opc when 'grad' then 'graduacao' when 'pos' then 'pos' end, 0, null);
    elsif not privado.wa_escolher(p_conv, privado.wa_cursos_texto(cv.ies_id, txt, null), null) then
      if tem_pos and txt ~ '\m(pos|especializacao|mba)\M' then perform privado.wa_listar_cursos(p_conv, 'pos', 0, null);
      elsif txt ~ '\m(graduacao|faculdade|bacharelado|licenciatura|tecnologo|curso|cursos|vestibular|enem)' then
        perform privado.wa_listar_cursos(p_conv, case when tem_pos then 'graduacao' end, 0, null);
      else perform privado.wa_nao_entendi(p_conv);
      end if;
    end if;

  elsif cv.passo = 'curso' then
    v_nivel := cv.contexto->>'nivel';
    if opc ~ '^curso:\d+$' then
      v_curso := substr(opc, 7)::bigint;
      if exists (select 1 from public.cursos where id = v_curso and ies_id = cv.ies_id) then
        perform privado.wa_vincular(p_conv, v_curso);
        perform privado.wa_apresentar_curso(p_conv);
      else perform privado.wa_nao_entendi(p_conv);
      end if;
    elsif opc ~ '^mais:\d+$' then
      perform privado.wa_listar_cursos(p_conv, v_nivel, least(substr(opc, 6)::int, 1000), null);
    else
      ids := privado.wa_cursos_texto(cv.ies_id, txt, v_nivel);
      if cardinality(ids) = 0 then ids := privado.wa_cursos_texto(cv.ies_id, txt, null); end if;
      if not privado.wa_escolher(p_conv, ids, v_nivel) then perform privado.wa_nao_entendi(p_conv); end if;
    end if;

  elsif cv.passo = 'menu' then
    if opc = 'inscrever' or (opc is null and txt ~ '\m(inscrever|inscricao|matricular|quero me inscrever|quero fazer)') then
      if privado.wa_pode_link(p_conv) then
        update public.wa_conversas set passo = 'confirmar_link', atualizado_em = now() where id = p_conv;
        perform privado.wa_sair(p_conv, 'robo', 'botoes', 'Posso gerar seu link pessoal de inscrição? Ele leva às etapas de dados, documentos e confirmação.',
          '[{"id":"sim_link","titulo":"Sim, enviar o link"},{"id":"nao_link","titulo":"Agora não"}]'::jsonb);
      else
        perform privado.wa_fila(p_conv, 'Quer se inscrever', 1, 'Ótimo! Vou chamar alguém da nossa equipe para montar sua inscrição com você.');
      end if;
    elsif opc = 'duvida' then
      update public.wa_conversas set passo = 'duvida', atualizado_em = now() where id = p_conv;
      perform privado.wa_sair(p_conv, 'robo', 'texto', 'Pode escrever sua dúvida.');
    elsif opc is null and txt ~ '\m(outro curso|outros cursos|ver cursos|mudar de curso|trocar de curso)' then
      perform privado.wa_perguntar_nivel(p_conv);
    elsif opc is null and txt <> '' then
      perform privado.wa_duvida(p_conv, m.texto);
    else perform privado.wa_nao_entendi(p_conv);
    end if;

  elsif cv.passo = 'duvida' then
    if opc is null and txt <> '' then perform privado.wa_duvida(p_conv, m.texto); else perform privado.wa_nao_entendi(p_conv); end if;

  elsif cv.passo = 'confirmar_link' then
    if opc = 'sim_link' or (opc is null and txt ~ '^(sim|s|pode|quero|claro|ok)\M') then
      v_link := privado.wa_link_portal(p_conv);
      update public.wa_conversas set passo = 'menu', atualizado_em = now() where id = p_conv;
      if v_link is null then
        perform privado.wa_fila(p_conv, 'Link do portal: verificar proposta ou limite', 1, 'Vou pedir para alguém da equipe gerar o seu link.');
      else
        perform privado.wa_sair(p_conv, 'robo', 'texto', 'Este é o seu link pessoal de inscrição: ' || v_link
          || E'\nEle é só seu: não compartilhe. Documentos entram só pelo portal, nunca por aqui.');
      end if;
    elsif opc = 'nao_link' or (opc is null and txt ~ '^(nao|n|agora nao|depois)\M') then
      update public.wa_conversas set passo = 'menu', atualizado_em = now() where id = p_conv;
      perform privado.wa_sair(p_conv, 'robo', 'texto', 'Tudo bem! Quando quiser, é só escrever.');
    else perform privado.wa_nao_entendi(p_conv);
    end if;

  else
    perform privado.wa_saudar(p_conv);
  end if;
end $$;

-- Entrada normalizada (a Edge Function traduz o JSON da Meta para este formato):
-- {wa_id, nome, id_externo, tipo: texto|resposta|midia|outro, texto, opcao_id, midia}
create or replace function privado.wa_entrada(p_ies bigint, p_evento jsonb, p_simulada boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_wa text := regexp_replace(coalesce(p_evento->>'wa_id', ''), '\D', '', 'g'); v_tel text; v_ext text := nullif(left(p_evento->>'id_externo', 160), '');
  v_tipo text := coalesce(p_evento->>'tipo', 'texto'); v_txt text := nullif(left(p_evento->>'texto', 4096), ''); v_opc text := nullif(left(p_evento->>'opcao_id', 40), '');
  v_midia text := p_evento->>'midia'; v_nome text := nullif(left(regexp_replace(trim(coalesce(p_evento->>'nome', '')), '[[:cntrl:]]', '', 'g'), 80), '');
  v_conv bigint; v_msg bigint; cv public.wa_conversas; p public.pessoas;
begin
  if v_wa !~ '^\d{10,15}$' then raise exception 'wa_id inválido' using errcode = '22023'; end if;
  v_tel := privado.wa_tel(v_wa);
  if v_tel !~ '^\d{10,13}$' then raise exception 'Telefone inválido' using errcode = '22023'; end if;
  if v_ext is not null and exists (select 1 from public.wa_mensagens where ies_id = p_ies and id_externo = v_ext) then
    return jsonb_build_object('duplicada', true, 'conversa_id', (select conversa_id from public.wa_mensagens where ies_id = p_ies and id_externo = v_ext));
  end if;
  if v_tipo not in ('texto','resposta','midia','outro') then v_tipo := 'outro'; end if;
  if v_tipo = 'resposta' and v_opc is null then v_tipo := 'texto'; end if;
  if v_tipo = 'midia' and (v_midia is null or v_midia not in ('imagem','documento','audio','video','figurinha','localizacao','contato')) then v_midia := 'outro'; end if;
  if v_tipo <> 'midia' then v_midia := null; end if;
  insert into public.wa_conversas(ies_id, wa_id, telefone, nome_perfil, simulada) values (p_ies, v_wa, v_tel, v_nome, p_simulada)
  on conflict (ies_id, wa_id) do update set nome_perfil = coalesce(excluded.nome_perfil, public.wa_conversas.nome_perfil), simulada = excluded.simulada
  returning id into v_conv;
  select * into cv from public.wa_conversas where id = v_conv for update;
  -- reconhece quem já está no cadastro (mesmo telefone) e a oportunidade mais recente em aberto
  if cv.pessoa_id is null then
    select * into p from public.pessoas where ies_id = p_ies and anonimizada_em is null and telefone is not null
       and (telefone = v_tel or (left(telefone, 2) = left(v_tel, 2) and right(telefone, 8) = right(v_tel, 8)))
     order by (telefone = v_tel) desc, id limit 1;
    if p.id is not null then
      update public.wa_conversas set pessoa_id = p.id,
             oportunidade_id = coalesce(oportunidade_id, (select o.id from public.oportunidades o where o.pessoa_id = p.id and o.etapa not in ('perdido','cancelado') order by o.id desc limit 1))
       where id = v_conv;
    end if;
  end if;
  insert into public.wa_mensagens(ies_id, conversa_id, direcao, autor, tipo, texto, opcoes, midia, id_externo, status)
  values (p_ies, v_conv, 'entrada', 'candidato', v_tipo, case when v_tipo = 'midia' then null else v_txt end,
          case when v_opc is not null then jsonb_build_object('id', v_opc) end, v_midia, v_ext, 'recebida')
  returning id into v_msg;
  update public.wa_conversas set ultima_entrada_em = now(), janela_ate = now() + interval '24 hours', atualizado_em = now() where id = v_conv;
  perform privado.wa_robo(v_conv, v_msg);
  if random() < 0.01 then delete from public.wa_mensagens where ies_id = p_ies and em < now() - interval '180 days'; end if;
  return jsonb_build_object('duplicada', false, 'conversa_id', v_conv, 'mensagem_id', v_msg);
end $$;

-- ---------------------------------------------------------------- API do canal (escopo "whatsapp", Edge Functions)
create or replace function privado.wa_api(p_chave text, p_operacao text) returns public.wa_config
language plpgsql security definer set search_path = '' as $$
declare v_ies bigint := privado.api_ies(p_chave, 'whatsapp', p_operacao); cfg public.wa_config;
begin
  select * into cfg from public.wa_config where ies_id = v_ies;
  if not found or not cfg.ativo then perform privado.erro_http(503, '57014', 'Atendimento WhatsApp desligado pela instituição'); end if;
  return cfg;
end $$;

-- Reserva as mensagens de saída (todas as pendentes da conversa, ou um lote geral) e devolve o que a Edge Function deve enviar.
create or replace function privado.wa_reservar(p_ies bigint, p_conv bigint, p_limite int) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare m record; itens jsonb := '[]'::jsonb;
begin
  for m in select x.id, x.tipo, x.texto, x.opcoes, c.wa_id, c.janela_ate from public.wa_mensagens x join public.wa_conversas c on c.id = x.conversa_id
            where x.id in (select y.id from public.wa_mensagens y where y.ies_id = p_ies and y.direcao = 'saida' and (p_conv is null or y.conversa_id = p_conv)
                             and (y.status = 'pendente' or (y.status = 'reservada' and y.reservada_em < now() - interval '2 minutes' and y.tentativas < 3))
                           order by y.id limit least(greatest(coalesce(p_limite, 50), 1), 200) for update skip locked)
            order by x.id loop
    if m.janela_ate is null or m.janela_ate < now() then
      update public.wa_mensagens set status = 'falhou', erro = 'Janela de 24 horas fechada: só mensagem-modelo aprovada' where id = m.id;
      continue;
    end if;
    update public.wa_mensagens set status = 'reservada', reservada_em = now(), tentativas = tentativas + 1 where id = m.id;
    itens := itens || jsonb_build_array(jsonb_build_object('id', m.id, 'para', m.wa_id, 'tipo', m.tipo, 'texto', m.texto, 'opcoes', m.opcoes));
  end loop;
  return itens;
end $$;

create or replace function public.rpc_api_wa_receber(p_chave text, p_evento jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cfg public.wa_config := privado.wa_api(p_chave, 'wa_receber'); r jsonb;
begin
  if p_evento is null or jsonb_typeof(p_evento) <> 'object' then raise exception 'Evento inválido' using errcode = '22023'; end if;
  if coalesce(p_evento->>'phone_number_id', '') <> cfg.phone_number_id then perform privado.erro_http(404, 'P0002', 'Número não configurado nesta instituição'); end if;
  r := privado.wa_entrada(cfg.ies_id, p_evento, false);
  return r || jsonb_build_object('saida', privado.wa_reservar(cfg.ies_id, (r->>'conversa_id')::bigint, 50));
end $$;

create or replace function public.rpc_api_wa_saida(p_chave text, p_limite int default 50)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cfg public.wa_config := privado.wa_api(p_chave, 'wa_saida'); itens jsonb;
begin
  itens := privado.wa_reservar(cfg.ies_id, null, p_limite);
  return jsonb_build_object('itens', itens, 'quantidade', jsonb_array_length(itens));
end $$;

-- Resultado do envio ({id, status: enviada|falhou, id_externo, erro}) e status da Meta ({id_externo, status: entregue|lida|falhou, erro}).
create or replace function public.rpc_api_wa_status(p_chave text, p_itens jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cfg public.wa_config := privado.wa_api(p_chave, 'wa_status'); x jsonb; m public.wa_mensagens; ok int := 0; ign int := 0; v text;
begin
  if p_itens is null or jsonb_typeof(p_itens) <> 'array' or jsonb_array_length(p_itens) > 500 then raise exception 'Itens: lista com até 500' using errcode = '22023'; end if;
  for x in select * from jsonb_array_elements(p_itens) loop
    m := null;
    if x ? 'id' then select * into m from public.wa_mensagens where id = (x->>'id')::bigint and ies_id = cfg.ies_id and direcao = 'saida' for update;
    elsif x ? 'id_externo' then select * into m from public.wa_mensagens where ies_id = cfg.ies_id and id_externo = left(x->>'id_externo', 160) and direcao = 'saida' for update;
    end if;
    if m.id is null then ign := ign + 1; continue; end if;
    v := x->>'status';
    if v = 'enviada' and m.status = 'reservada' and nullif(x->>'id_externo', '') is not null then
      update public.wa_mensagens set status = 'enviada', enviada_em = now(), id_externo = left(x->>'id_externo', 160), erro = null where id = m.id;
    elsif v = 'falhou' and m.status = 'reservada' then
      update public.wa_mensagens set status = case when m.tentativas >= 3 then 'falhou' else 'pendente' end, erro = left(coalesce(x->>'erro', 'falha sem detalhe'), 300) where id = m.id;
    elsif v = 'falhou' and m.status in ('enviada','entregue') then
      update public.wa_mensagens set status = 'falhou', erro = left(coalesce(x->>'erro', 'falha informada pela Meta'), 300) where id = m.id;
    elsif v = 'entregue' and m.status = 'enviada' then update public.wa_mensagens set status = 'entregue' where id = m.id;
    elsif v = 'lida' and m.status in ('enviada','entregue') then update public.wa_mensagens set status = 'lida' where id = m.id;
    else ign := ign + 1; continue;
    end if;
    ok := ok + 1;
  end loop;
  return jsonb_build_object('registrados', ok, 'ignorados', ign);
end $$;

-- ---------------------------------------------------------------- equipe
-- Quem vê a conversa: gestor e coordenação do curso; comercial do curso vê a fila, as suas e as dos seus candidatos.
-- Conversa ainda sem curso: equipe da instituição (só telefone mascarado e nome do perfil).
create or replace function privado.wa_membro(p_ies bigint) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.escopos e join public.usuarios u on u.id = e.usuario_id join public.ies i on i.id = e.ies_id
                  where e.usuario_id = (select auth.uid()) and e.revogado_em is null and u.revogado_em is null and i.status = 'ativa'
                    and e.ies_id = p_ies and e.papel in ('gestor','coordenador','comercial'))
$$;

create or replace function privado.wa_ve(p_conv bigint) returns boolean
language sql stable security definer set search_path = '' as $$
  select case when o.id is null then privado.tem_acesso_ies(cv.ies_id, array['gestor','coordenador','comercial'])
                                     or (privado.wa_membro(cv.ies_id) and (cv.estado = 'fila' or cv.atendente_id = (select auth.uid())))
              else privado.tem_acesso(cv.ies_id, o.curso_id, array['gestor','coordenador'])
                   or (privado.tem_acesso(cv.ies_id, o.curso_id, array['comercial'])
                       and (o.responsavel_id = (select auth.uid()) or cv.atendente_id = (select auth.uid()) or cv.estado = 'fila')) end
    from public.wa_conversas cv left join public.oportunidades o on o.id = cv.oportunidade_id where cv.id = p_conv
$$;

create or replace function privado.wa_carregar(p_conv bigint, p_operacao text) returns public.wa_conversas
language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas;
begin
  perform privado.exigir_usuario();
  select * into cv from public.wa_conversas where id = p_conv for update;
  if not found or not coalesce(privado.wa_ve(p_conv), false) then perform privado.erro_http(404, 'P0002', 'Conversa não encontrada'); end if;
  perform privado.autorizar(cv.ies_id, p_operacao);
  return cv;
end $$;

-- Atendente atual ou gestor; quem está livre assume ao responder.
create or replace function privado.wa_assumir(p_conv bigint) returns void
language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas;
begin
  select * into cv from public.wa_conversas where id = p_conv;
  if cv.estado = 'humano' and cv.atendente_id is not null and cv.atendente_id <> (select auth.uid()) and not privado.tem_acesso_ies(cv.ies_id, array['gestor']) then
    perform privado.erro_http(409, '55000', 'Conversa com outro atendente: peça a transferência');
  end if;
  update public.wa_conversas set estado = 'humano', atendente_id = case when cv.estado = 'humano' and cv.atendente_id is not null then cv.atendente_id else (select auth.uid()) end,
         atualizado_em = now() where id = p_conv;
end $$;

create or replace function privado.wa_janela(p_conv bigint) returns void
language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas;
begin
  select * into cv from public.wa_conversas where id = p_conv;
  if cv.optout_em is not null or exists (select 1 from public.pessoas where id = cv.pessoa_id and optout_whatsapp) then
    perform privado.erro_http(409, '55000', 'O candidato pediu para não receber mensagens pelo WhatsApp');
  end if;
  if cv.janela_ate is null or cv.janela_ate < now() then
    perform privado.erro_http(409, '55000', 'Janela de 24 horas fechada: o WhatsApp só aceita mensagem-modelo aprovada até o candidato escrever de novo');
  end if;
end $$;

create or replace function privado.wa_resumo_conversa(cv public.wa_conversas) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', cv.id, 'estado', cv.estado, 'passo', cv.passo, 'motivo', cv.motivo, 'prioridade', cv.prioridade,
    'nome', coalesce((select case when p.nome like 'Contato WhatsApp%' then coalesce(cv.nome_perfil, p.nome) else p.nome end from public.pessoas p where p.id = cv.pessoa_id), cv.nome_perfil, 'Contato sem nome'),
    'telefone', privado.mascarar_tel(cv.telefone), 'simulada', cv.simulada,
    'oportunidade_id', cv.oportunidade_id,
    'curso', (select c.nome || ' · ' || c.turno from public.oportunidades o join public.cursos c on c.id = o.curso_id where o.id = cv.oportunidade_id),
    'etapa', (select o.etapa from public.oportunidades o where o.id = cv.oportunidade_id),
    'atendente_id', cv.atendente_id, 'atendente', privado.nome_usuario(cv.atendente_id),
    'fila_desde', cv.fila_desde, 'janela_ate', cv.janela_ate, 'janela_aberta', cv.janela_ate is not null and cv.janela_ate > now(),
    'optout', cv.optout_em is not null or exists (select 1 from public.pessoas p where p.id = cv.pessoa_id and p.optout_whatsapp),
    'atualizado_em', cv.atualizado_em,
    'ultima', (select jsonb_build_object('texto', left(coalesce(m.texto, case when m.midia is not null then '[' || m.midia || ']' end), 140), 'direcao', m.direcao, 'autor', m.autor, 'em', m.em)
                 from public.wa_mensagens m where m.conversa_id = cv.id order by m.id desc limit 1))
$$;

create or replace function public.rpc_wa_painel(p_ies bigint, p_filtro text default 'fila')
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cfg public.wa_config; v_conf boolean; desde timestamptz := now() - interval '7 days';
begin
  perform privado.autorizar(p_ies, 'whatsapp.ver');
  if p_filtro not in ('fila','minhas','humano','robo','encerradas','todas') then raise exception 'Filtro inválido' using errcode = '22023'; end if;
  select * into cfg from public.wa_config where ies_id = p_ies;
  v_conf := privado.pode(p_ies, 'whatsapp.configurar');
  return jsonb_build_object(
    'pode_atender', privado.pode(p_ies, 'whatsapp.atender'), 'pode_configurar', v_conf,
    'demonstracao', coalesce((select demonstracao from public.ies where id = p_ies), false),
    'config', jsonb_build_object('ativo', coalesce(cfg.ativo, false), 'numero_exibido', cfg.numero_exibido, 'coorte', privado.wa_coorte(p_ies),
      'coorte_configurada', cfg.coorte, 'horario', coalesce(cfg.horario, '{"inicio":"08:00","fim":"20:00","dias":[1,2,3,4,5,6]}'::jsonb),
      'horario_texto', privado.wa_horario_texto(p_ies), 'no_horario', privado.wa_no_horario(p_ies),
      'boas_vindas', cfg.boas_vindas, 'aviso_privacidade_url', cfg.aviso_privacidade_url, 'enviar_videos', coalesce(cfg.enviar_videos, true),
      'ia_ativo', false, 'endereco_publico', (select endereco_publico from public.ies where id = p_ies),
      'phone_number_id', case when v_conf then cfg.phone_number_id end,
      'chave_whatsapp', exists (select 1 from public.chaves_integracao k where k.ies_id = p_ies and k.revogada_em is null and 'whatsapp' = any (k.escopos)),
      'cursos', case when v_conf then (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'nome', c.nome || ' · ' || c.turno, 'nivel', c.nivel) order by c.nome, c.turno), '[]'::jsonb)
                                         from public.cursos c where c.ies_id = p_ies) end),
    'indicadores', (select jsonb_build_object(
        'conversas', count(*) filter (where cv.ultima_entrada_em >= desde),
        'transferidas', count(*) filter (where cv.fila_desde >= desde),
        'aguardando', count(*) filter (where cv.estado = 'fila'),
        'em_atendimento', count(*) filter (where cv.estado = 'humano'),
        'primeira_resposta_min', round(avg(extract(epoch from (cv.respondida_em - cv.fila_desde)) / 60) filter (where cv.fila_desde >= desde and cv.respondida_em is not null)),
        'leads', (select count(*) from public.oportunidades o where o.ies_id = p_ies and o.origem_lead->>'canal' = 'whatsapp' and o.criado_em >= desde),
        'links', (select count(*) from public.auditoria a where a.ies_id = p_ies and a.acao = 'portal.gerar_acesso' and a.dados->>'por' = 'robo_whatsapp' and a.em >= desde),
        'descadastros', (select count(*) from public.auditoria a where a.ies_id = p_ies and a.acao = 'titular.optout' and a.dados->>'por' = 'candidato no WhatsApp' and a.em >= desde))
      from public.wa_conversas cv where cv.ies_id = p_ies),
    'conversas', (select coalesce(jsonb_agg(privado.wa_resumo_conversa(cv) order by
                     case when p_filtro = 'fila' then -cv.prioridade else 0 end, case when p_filtro = 'fila' then cv.fila_desde end, cv.atualizado_em desc), '[]'::jsonb)
      from (select * from public.wa_conversas x where x.ies_id = p_ies
              and case p_filtro when 'fila' then x.estado = 'fila'
                                when 'minhas' then x.estado = 'humano' and x.atendente_id = (select auth.uid())
                                when 'humano' then x.estado = 'humano'
                                when 'robo' then x.estado = 'robo' and x.atualizado_em >= desde
                                when 'encerradas' then x.estado = 'encerrada' and x.atualizado_em >= desde
                                else x.atualizado_em >= now() - interval '30 days' end
              and privado.wa_ve(x.id)
            order by x.atualizado_em desc limit 100) cv));
end $$;

create or replace function public.rpc_wa_conversa(p_id bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas := privado.wa_carregar(p_id, 'whatsapp.ver');
begin
  return privado.wa_resumo_conversa(cv) || jsonb_build_object(
    'pode_atender', privado.pode(cv.ies_id, 'whatsapp.atender'),
    'sou_atendente', cv.atendente_id = (select auth.uid()),
    'coach_sugestao_id', cv.coach_sugestao_id,
    'ultima_entrada', (select m.texto from public.wa_mensagens m where m.conversa_id = cv.id and m.direcao = 'entrada' and m.texto is not null order by m.id desc limit 1),
    'mensagens', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'direcao', x.direcao, 'autor', x.autor, 'tipo', x.tipo, 'texto', x.texto, 'opcoes', x.opcoes,
        'midia', x.midia, 'status', x.status, 'erro', x.erro, 'usuario', privado.nome_usuario(x.usuario_id), 'video_id', x.video_id, 'em', x.em) order by x.id), '[]'::jsonb)
      from (select * from public.wa_mensagens m where m.conversa_id = cv.id order by m.id desc limit 200) x));
end $$;

create or replace function public.rpc_wa_assumir(p_id bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas := privado.wa_carregar(p_id, 'whatsapp.atender');
begin
  perform privado.wa_assumir(cv.id);
  perform privado.auditar(cv.ies_id, 'whatsapp.assumir', 'wa_conversa', cv.id::text, jsonb_build_object('oportunidade_id', cv.oportunidade_id, 'de', cv.estado));
  return public.rpc_wa_conversa(cv.id);
end $$;

create or replace function public.rpc_wa_responder(p_id bigint, p_texto text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas := privado.wa_carregar(p_id, 'whatsapp.atender'); v_id bigint;
begin
  if length(coalesce(trim(p_texto), '')) not between 1 and 4096 then raise exception 'Escreva a mensagem (até 4096 caracteres)' using errcode = '22023'; end if;
  perform privado.wa_janela(cv.id);
  perform privado.wa_assumir(cv.id);
  update public.wa_conversas set respondida_em = coalesce(respondida_em, now()) where id = cv.id;
  v_id := privado.wa_sair(cv.id, 'equipe', 'texto', trim(p_texto), null, (select auth.uid()));
  return jsonb_build_object('mensagem_id', v_id, 'status', (select status from public.wa_mensagens where id = v_id));
end $$;

create or replace function public.rpc_wa_enviar_video(p_id bigint, p_video bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas := privado.wa_carregar(p_id, 'whatsapp.atender'); i public.ies; r jsonb; v_id bigint;
begin
  if cv.oportunidade_id is null then perform privado.erro_http(409, '55000', 'Conversa ainda sem curso: o vídeo do curso depende da escolha do candidato'); end if;
  perform privado.wa_janela(cv.id);
  select * into i from public.ies where id = cv.ies_id;
  if i.videos_link_rastreado and i.endereco_publico is null then
    perform privado.erro_http(409, '55000', 'Configure o endereço público do site (página Vídeos) ou use o link direto do vídeo');
  end if;
  perform privado.wa_assumir(cv.id);
  r := privado.video_enviar(cv.oportunidade_id, p_video, 'manual', 'equipe', (select auth.uid()));
  update public.wa_conversas set respondida_em = coalesce(respondida_em, now()) where id = cv.id;
  v_id := privado.wa_sair(cv.id, 'equipe', 'texto', r->>'texto', null, (select auth.uid()), p_video);
  return r || jsonb_build_object('mensagem_id', v_id);
end $$;

create or replace function public.rpc_wa_transferir(p_id bigint, p_usuario uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas := privado.wa_carregar(p_id, 'whatsapp.atender'); v_curso bigint;
begin
  if cv.estado = 'humano' and cv.atendente_id is not null and cv.atendente_id <> (select auth.uid()) and not privado.tem_acesso_ies(cv.ies_id, array['gestor']) then
    perform privado.erro_http(409, '55000', 'Só o atendente atual ou o gestor transfere a conversa');
  end if;
  select curso_id into v_curso from public.oportunidades where id = cv.oportunidade_id;
  if not exists (select 1 from public.escopos e join public.usuarios u on u.id = e.usuario_id
                  where e.usuario_id = p_usuario and e.ies_id = cv.ies_id and e.revogado_em is null and u.revogado_em is null
                    and e.papel in ('gestor','coordenador','comercial')
                    and (e.abrangencia = 'ies' or (v_curso is not null and privado.escopo_cobre(e.abrangencia, e.campus_id, e.curso_id, v_curso)))) then
    raise exception 'Escolha alguém da equipe com acesso a este curso' using errcode = '22023';
  end if;
  update public.wa_conversas set estado = 'humano', atendente_id = p_usuario, atualizado_em = now() where id = cv.id;
  perform privado.auditar(cv.ies_id, 'whatsapp.transferir', 'wa_conversa', cv.id::text, jsonb_build_object('de', cv.atendente_id, 'para', p_usuario));
  return public.rpc_wa_conversa(cv.id);
end $$;

-- Equipe com acesso ao curso da conversa (para transferir).
create or replace function public.rpc_wa_equipe(p_id bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas := privado.wa_carregar(p_id, 'whatsapp.atender'); v_curso bigint;
begin
  select curso_id into v_curso from public.oportunidades where id = cv.oportunidade_id;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'nome', u.nome) order by u.nome), '[]'::jsonb)
    from public.usuarios u where u.revogado_em is null and exists (select 1 from public.escopos e where e.usuario_id = u.id and e.ies_id = cv.ies_id and e.revogado_em is null
      and e.papel in ('gestor','coordenador','comercial') and (e.abrangencia = 'ies' or (v_curso is not null and privado.escopo_cobre(e.abrangencia, e.campus_id, e.curso_id, v_curso)))));
end $$;

create or replace function public.rpc_wa_devolver(p_id bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas := privado.wa_carregar(p_id, 'whatsapp.atender');
begin
  update public.wa_conversas set estado = 'robo', passo = case when oportunidade_id is null then 'inicio' else 'menu' end, atendente_id = null, motivo = null,
         prioridade = 0, fila_desde = null, contexto = contexto - 'falhas', atualizado_em = now() where id = cv.id;
  perform privado.auditar(cv.ies_id, 'whatsapp.devolver', 'wa_conversa', cv.id::text, jsonb_build_object('oportunidade_id', cv.oportunidade_id));
  return public.rpc_wa_conversa(cv.id);
end $$;

create or replace function public.rpc_wa_encerrar(p_id bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas := privado.wa_carregar(p_id, 'whatsapp.atender');
begin
  update public.wa_conversas set estado = 'encerrada', encerrada_em = now(), atendente_id = null, fila_desde = null, motivo = null, prioridade = 0,
         atualizado_em = now() where id = cv.id;
  perform privado.auditar(cv.ies_id, 'whatsapp.encerrar', 'wa_conversa', cv.id::text, jsonb_build_object('oportunidade_id', cv.oportunidade_id));
  return public.rpc_wa_conversa(cv.id);
end $$;

-- ---------------------------------------------------------------- configuração e simulador (gestor)
create or replace function public.rpc_wa_configurar(p_ies bigint, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cfg public.wa_config; h jsonb := p_dados->'horario'; v_url text; v_bv text; v_pos bigint[];
begin
  perform privado.autorizar(p_ies, 'whatsapp.configurar');
  if p_dados is null or jsonb_typeof(p_dados) <> 'object' then raise exception 'Dados inválidos' using errcode = '22023'; end if;
  if coalesce((p_dados->>'ia_ativo')::boolean, false) then
    perform privado.erro_http(409, '0A000', 'IA no WhatsApp travada: ativação depende de decisão formal (fornecedor, contrato, custo e base legal)');
  end if;
  insert into public.wa_config(ies_id) values (p_ies) on conflict (ies_id) do nothing;
  select * into cfg from public.wa_config where ies_id = p_ies for update;
  if p_dados ? 'phone_number_id' then cfg.phone_number_id := nullif(regexp_replace(coalesce(p_dados->>'phone_number_id', ''), '\s', '', 'g'), '');
    if cfg.phone_number_id is not null and cfg.phone_number_id !~ '^\d{6,20}$' then raise exception 'Identificador do número (Meta): só dígitos' using errcode = '22023'; end if; end if;
  if p_dados ? 'numero_exibido' then cfg.numero_exibido := nullif(left(trim(coalesce(p_dados->>'numero_exibido', '')), 30), ''); end if;
  if p_dados ? 'coorte' then cfg.coorte := nullif(p_dados->>'coorte', '');
    if cfg.coorte is not null and cfg.coorte !~ '^\d{4}\.[12]$' then raise exception 'Coorte no formato AAAA.1 ou AAAA.2' using errcode = '22023'; end if; end if;
  if h is not null then
    if coalesce(h->>'inicio', '') !~ '^([01]\d|2[0-3]):[0-5]\d$' or coalesce(h->>'fim', '') !~ '^([01]\d|2[0-3]):[0-5]\d$' or h->>'inicio' >= h->>'fim'
       or jsonb_typeof(h->'dias') <> 'array' or jsonb_array_length(h->'dias') = 0
       or exists (select 1 from jsonb_array_elements_text(h->'dias') d where d !~ '^[0-6]$') then
      raise exception 'Horário: início e fim HH:MM (início antes do fim) e dias de 0 (domingo) a 6 (sábado)' using errcode = '22023';
    end if;
    cfg.horario := jsonb_build_object('inicio', h->>'inicio', 'fim', h->>'fim', 'dias', (select jsonb_agg(distinct d::int order by d::int) from jsonb_array_elements_text(h->'dias') d));
  end if;
  if p_dados ? 'boas_vindas' then v_bv := nullif(trim(coalesce(p_dados->>'boas_vindas', '')), '');
    if v_bv is not null and length(v_bv) not between 10 and 500 then raise exception 'Boas-vindas com 10 a 500 caracteres' using errcode = '22023'; end if;
    cfg.boas_vindas := v_bv; end if;
  if p_dados ? 'aviso_privacidade_url' then v_url := nullif(trim(coalesce(p_dados->>'aviso_privacidade_url', '')), '');
    if v_url is not null and (v_url !~ '^https://[^\s/@]+\.[a-z]{2,}(/\S*)?$' or length(v_url) > 300) then raise exception 'Aviso de privacidade: link https://' using errcode = '22023'; end if;
    cfg.aviso_privacidade_url := v_url; end if;
  if p_dados ? 'enviar_videos' then cfg.enviar_videos := coalesce((p_dados->>'enviar_videos')::boolean, true); end if;
  if p_dados ? 'ativo' then cfg.ativo := coalesce((p_dados->>'ativo')::boolean, false); end if;
  if cfg.ativo then
    if coalesce((select demonstracao from public.ies where id = p_ies), false) then raise exception 'Instituição de demonstração não liga o WhatsApp real: use o simulador' using errcode = '22023'; end if;
    if cfg.phone_number_id is null then raise exception 'Informe o identificador do número na Meta antes de ligar' using errcode = '22023'; end if;
  end if;
  if p_dados ? 'cursos_pos' then
    if jsonb_typeof(p_dados->'cursos_pos') <> 'array' then raise exception 'cursos_pos: lista de cursos' using errcode = '22023'; end if;
    select coalesce(array_agg(x::bigint), '{}') into v_pos from jsonb_array_elements_text(p_dados->'cursos_pos') x;
    if exists (select 1 from unnest(v_pos) c where not exists (select 1 from public.cursos k where k.id = c and k.ies_id = p_ies)) then
      raise exception 'Curso inválido na lista de pós-graduação' using errcode = '22023'; end if;
    update public.cursos set nivel = case when id = any (v_pos) then 'pos' else 'graduacao' end where ies_id = p_ies;
  end if;
  update public.wa_config set ativo = cfg.ativo, phone_number_id = cfg.phone_number_id, numero_exibido = cfg.numero_exibido, coorte = cfg.coorte, horario = cfg.horario,
         boas_vindas = cfg.boas_vindas, aviso_privacidade_url = cfg.aviso_privacidade_url, enviar_videos = cfg.enviar_videos,
         atualizado_por = (select auth.uid()), atualizado_em = now() where ies_id = p_ies;
  perform privado.auditar(p_ies, 'whatsapp.configurar', 'ies', p_ies::text, jsonb_strip_nulls(jsonb_build_object('ativo', cfg.ativo, 'numero_exibido', cfg.numero_exibido,
    'coorte', cfg.coorte, 'horario', cfg.horario, 'enviar_videos', cfg.enviar_videos, 'cursos_pos', to_jsonb(v_pos),
    'boas_vindas_alterada', p_dados ? 'boas_vindas', 'phone_number_id_alterado', p_dados ? 'phone_number_id')));
  return jsonb_build_object('ativo', cfg.ativo, 'coorte', privado.wa_coorte(p_ies));
end $$;

-- Simulador: o gestor conversa com o robô como se fosse o candidato. Só com o canal desligado; nada sai do sistema.
create or replace function public.rpc_wa_simular(p_ies bigint, p_telefone text, p_nome text, p_texto text, p_opcao text default null, p_midia text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_tel text := regexp_replace(coalesce(p_telefone, ''), '\D', '', 'g'); r jsonb; v_titulo text;
begin
  perform privado.autorizar(p_ies, 'whatsapp.configurar');
  if coalesce((select ativo from public.wa_config where ies_id = p_ies), false) then
    perform privado.erro_http(409, '55000', 'Com o canal ligado, teste com um celular de verdade');
  end if;
  if length(v_tel) in (10, 11) then v_tel := '55' || v_tel; end if;
  if v_tel !~ '^\d{12,13}$' then raise exception 'Telefone de teste: DDD e número' using errcode = '22023'; end if;
  if nullif(trim(coalesce(p_texto, '')), '') is null and p_opcao is null and p_midia is null then raise exception 'Escreva a mensagem ou escolha uma opção' using errcode = '22023'; end if;
  if (select count(*) from public.wa_mensagens m join public.wa_conversas c on c.id = m.conversa_id
       where m.ies_id = p_ies and c.simulada and m.direcao = 'entrada' and m.em > now() - interval '1 minute') >= 60 then
    perform privado.erro_http(429, '54000', 'Muitas mensagens simuladas em um minuto');
  end if;
  if p_opcao is not null then
    select o->>'titulo' into v_titulo from public.wa_mensagens m join public.wa_conversas c on c.id = m.conversa_id,
           jsonb_array_elements(case when m.tipo = 'lista' then m.opcoes->'itens' else m.opcoes end) o
     where c.ies_id = p_ies and c.wa_id = v_tel and m.direcao = 'saida' and m.tipo in ('botoes','lista') and o->>'id' = p_opcao order by m.id desc limit 1;
  end if;
  r := privado.wa_entrada(p_ies, jsonb_build_object('wa_id', v_tel, 'nome', nullif(trim(coalesce(p_nome, '')), ''),
         'tipo', case when p_midia is not null then 'midia' when p_opcao is not null then 'resposta' else 'texto' end,
         'texto', coalesce(nullif(trim(coalesce(p_texto, '')), ''), v_titulo), 'opcao_id', p_opcao, 'midia', p_midia), true);
  return r;
end $$;

-- ---------------------------------------------------------------- demonstração
-- Conversas fictícias geradas pelo próprio robô (telefones fictícios, marcadas como simulação): fila com pedido de inscrição,
-- dúvida de preço com sugestões do Coach, pedido de atendente, uma em atendimento, uma resolvida pelo robô e um descadastro.
create or replace function privado.semear_demo_whatsapp(p_ies bigint) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare c1 bigint; c2 bigint; t text; k int; n int := 0; v_atend uuid; v_conv bigint;
  roteiros constant text[][] := array[
    array['Oi, boa noite', 'cursos', 'C1', 'inscrever', ''],
    array['Olá', 'cursos', 'C2', 'duvida', 'Achei a mensalidade cara, tem algum desconto?'],
    array['Bom dia! Quero falar com um atendente', '', '', '', ''],
    array['Oi', 'cursos', 'C1', 'duvida', 'Vocês têm estágio desde o começo do curso?'],
    array['Boa tarde', 'cursos', 'C2', '', ''],
    array['Oi', 'cursos', 'C1', '', 'sair']];
  nomes constant text[] := array['Mariana Lopes (fictício)','Carlos Eduardo (fictício)','Patrícia Gomes (fictício)','Rafael Souza (fictício)','Juliana Reis (fictício)','Bruno Alves (fictício)'];
begin
  insert into public.wa_config(ies_id, numero_exibido, enviar_videos) values (p_ies, '(00) 0000-0000 (fictício)', true) on conflict (ies_id) do nothing;
  select id into c1 from public.cursos where ies_id = p_ies order by id limit 1;
  select id into c2 from public.cursos where ies_id = p_ies order by id offset 1 limit 1;
  if c1 is null then return jsonb_build_object('wa_conversas', 0); end if;
  c2 := coalesce(c2, c1);
  for k in 1..6 loop
    t := '5500900000' || lpad(k::text, 3, '0');
    if exists (select 1 from public.wa_conversas where ies_id = p_ies and wa_id = t) then continue; end if;
    perform privado.wa_entrada(p_ies, jsonb_build_object('wa_id', t, 'nome', nomes[k], 'tipo', 'texto', 'texto', roteiros[k][1]), true);
    if roteiros[k][2] <> '' then perform privado.wa_entrada(p_ies, jsonb_build_object('wa_id', t, 'tipo', 'resposta', 'opcao_id', roteiros[k][2], 'texto', 'Ver os cursos'), true); end if;
    if roteiros[k][3] <> '' then
      perform privado.wa_entrada(p_ies, jsonb_build_object('wa_id', t, 'tipo', 'resposta', 'texto', 'Curso',
        'opcao_id', 'curso:' || case roteiros[k][3] when 'C1' then c1 else c2 end), true);
    end if;
    if roteiros[k][4] <> '' then perform privado.wa_entrada(p_ies, jsonb_build_object('wa_id', t, 'tipo', 'resposta', 'opcao_id', roteiros[k][4], 'texto', roteiros[k][4]), true); end if;
    if roteiros[k][5] <> '' then perform privado.wa_entrada(p_ies, jsonb_build_object('wa_id', t, 'tipo', 'texto', 'texto', roteiros[k][5]), true); end if;
    n := n + 1;
  end loop;
  -- contatos fictícios completos, como o resto da demonstração
  update public.pessoas p set email = 'whatsapp' || p.id || '@exemplo.invalid'
    from public.wa_conversas c where c.pessoa_id = p.id and c.ies_id = p_ies and c.wa_id like '5500900000%' and p.email is null;
  -- uma conversa em atendimento humano, com resposta da equipe (só se a demonstração já tiver alguém da equipe)
  select id into v_conv from public.wa_conversas where ies_id = p_ies and wa_id = '5500900000004' and estado = 'fila';
  select coalesce(o.responsavel_id, (select e.usuario_id from public.escopos e where e.ies_id = p_ies and e.revogado_em is null and e.papel in ('comercial','gestor')
                                       order by e.papel, e.usuario_id limit 1))
    into v_atend from public.wa_conversas cv join public.oportunidades o on o.id = cv.oportunidade_id where cv.id = v_conv;
  if v_conv is not null and v_atend is not null then
    update public.wa_conversas set estado = 'humano', atendente_id = v_atend, respondida_em = fila_desde + interval '4 minutes' where id = v_conv;
    insert into public.wa_mensagens(ies_id, conversa_id, direcao, autor, tipo, texto, status, usuario_id)
    values (p_ies, v_conv, 'saida', 'equipe', 'texto', 'Oi, Rafael! Temos sim: o estágio supervisionado começa no 1º ano, no núcleo de prática. Quer que eu te mande a grade?', 'simulada', v_atend);
  end if;
  -- espalha as conversas no tempo (as mensagens mantêm a ordem)
  update public.wa_mensagens m set em = m.em - make_interval(hours => (right(c.wa_id, 1)::int * 5))
    from public.wa_conversas c where c.id = m.conversa_id and c.ies_id = p_ies and c.wa_id like '5500900000%';
  update public.wa_conversas set ultima_entrada_em = ultima_entrada_em - make_interval(hours => (right(wa_id, 1)::int * 5)),
         fila_desde = fila_desde - make_interval(hours => (right(wa_id, 1)::int * 5)), respondida_em = respondida_em - make_interval(hours => (right(wa_id, 1)::int * 5)),
         atualizado_em = atualizado_em - make_interval(hours => (right(wa_id, 1)::int * 5))
   where ies_id = p_ies and wa_id like '5500900000%';
  return jsonb_build_object('wa_conversas', n);
end $$;

-- ================================================================ demonstração: limpeza e criação
-- Limpeza da demonstração: igual à migração 45, mantendo também a configuração do WhatsApp.
create or replace function privado.limpar_demo(p_ies bigint) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare t text; n int; total int := 0; passe int; restam int; manter constant text[] := array['ies','campus','cursos','escopos','usuarios','matriz_permissoes','auditoria',
  'convites','convites_usos','automacoes','trilhas_intervencao','documentos_exigidos','contratos_modelo','modelos_mensagem','integracoes','formularios',
  'funis','funil_versoes','funil_etapas','funil_cadencias','funil_metas','trilhas','modulos','rubricas','rubrica_criterios','cenarios','avaliacoes','pdis','progresso_modulos',
  'planos','objetivos','acoes','concorrencia','protocolos','chaves_integracao','videos','wa_config'];
begin
  if not coalesce((select demonstracao from public.ies where id = p_ies), false) then raise exception 'Só IES de demonstração podem ser restauradas' using errcode = '42501'; end if;
  update public.oportunidades set recuperada_de = null, egresso_origem_id = null, visita_id = null, campanha_id = null, indicacao_id = null where ies_id = p_ies;
  delete from public.casos_eventos where caso_id in (select id from public.casos where ies_id = p_ies);
  delete from public.documentos_conteudo where documento_id in (select id from public.documentos where ies_id = p_ies);
  delete from public.respostas_pesquisa where pesquisa_id in (select id from public.pesquisas where ies_id = p_ies)
     or oportunidade_id in (select id from public.oportunidades where ies_id = p_ies);
  delete from public.validacoes where oportunidade_id in (select id from public.oportunidades where ies_id = p_ies);
  delete from public.visitas_pagina where pagina_id in (select id from public.paginas_captacao where ies_id = p_ies);
  delete from public.mensagens_eventos where mensagem_id in (select id from public.mensagens where ies_id = p_ies);
  for passe in 1..20 loop
    restam := 0;
    for t in select c.table_name::text from information_schema.columns c join pg_tables p on p.schemaname = 'public' and p.tablename = c.table_name
              where c.table_schema = 'public' and c.column_name = 'ies_id' and not (c.table_name::text = any (manter)) order by c.table_name loop
      begin
        execute format('delete from public.%I where ies_id = $1', t) using p_ies;
        get diagnostics n = row_count; total := total + n;
      exception when foreign_key_violation then restam := restam + 1;
      end;
    end loop;
    exit when restam = 0;
  end loop;
  if restam > 0 then raise exception 'Não foi possível limpar a demonstração por completo (dependências restantes)'; end if;
  return jsonb_build_object('registros_apagados', total);
end $$;

create or replace function public.rpc_master_criar_demo(p_nome text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ies bigint; r jsonb;
begin
  perform privado.exigir_usuario();
  if not privado.eh_master() then raise exception 'Operação restrita ao Master' using errcode = '42501'; end if;
  v_ies := (public.rpc_provisionar_ies(coalesce(nullif(trim(p_nome), ''), 'Instituição de Demonstração (fictícia)'), 'completo', 'Campus Demonstração',
    '[{"nome":"Direito","turno":"noturno","modalidade":"presencial","mensalidade_centavos":129000,"desconto_max_pct":30},
      {"nome":"Administração","turno":"noturno","modalidade":"presencial","mensalidade_centavos":89000,"desconto_max_pct":30},
      {"nome":"Psicologia","turno":"matutino","modalidade":"presencial","mensalidade_centavos":119000,"desconto_max_pct":25},
      {"nome":"Enfermagem","turno":"noturno","modalidade":"presencial","mensalidade_centavos":105000,"desconto_max_pct":25},
      {"nome":"Gestão de RH","turno":"ead","modalidade":"ead","mensalidade_centavos":32000,"desconto_max_pct":40}]'::jsonb)->>'id')::bigint;
  update public.ies set demonstracao = true where id = v_ies;
  r := privado.semear_demo(v_ies, (select auth.uid()));
  r := r || privado.semear_demo_extra(v_ies, (select auth.uid()));
  r := r || privado.semear_demo_reputacao(v_ies, (select auth.uid()));
  r := r || privado.semear_demo_videos(v_ies, (select auth.uid()));
  r := r || privado.semear_demo_whatsapp(v_ies);
  perform privado.auditar(v_ies, 'demo.criar', 'ies', v_ies::text, r);
  return jsonb_build_object('ies_id', v_ies) || r;
end $$;

create or replace function public.rpc_restaurar_demo(p_ies bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare a jsonb; r jsonb;
begin
  perform privado.exigir_usuario();
  if not (privado.eh_master() or privado.tem_acesso_ies(p_ies, array['gestor'])) then perform privado.erro_http(404, 'P0002', 'Não encontrado'); end if;
  if not coalesce((select demonstracao from public.ies where id = p_ies), false) then raise exception 'Só IES de demonstração podem ser restauradas' using errcode = '42501'; end if;
  a := privado.limpar_demo(p_ies);
  r := privado.semear_demo(p_ies, (select auth.uid()));
  r := r || privado.semear_demo_extra(p_ies, (select auth.uid()));
  r := r || privado.semear_demo_reputacao(p_ies, (select auth.uid()));
  r := r || privado.semear_demo_videos(p_ies, (select auth.uid()));
  r := r || privado.semear_demo_whatsapp(p_ies);
  perform privado.auditar(p_ies, 'demo.restaurar', 'ies', p_ies::text, a || r);
  return a || r;
end $$;


-- Demonstrações existentes: só acrescenta as conversas fictícias.
do $$ declare i record; begin
  for i in select id from public.ies where demonstracao and not exists (select 1 from public.wa_conversas c where c.ies_id = ies.id) loop
    perform privado.semear_demo_whatsapp(i.id);
  end loop;
end $$;

revoke execute on function privado.wa_tel(text), privado.wa_coorte(bigint), privado.wa_no_horario(bigint), privado.wa_horario_texto(bigint), privado.wa_reais(int),
  privado.wa_sair(bigint, text, text, text, jsonb, uuid, bigint), privado.wa_fila(bigint, text, int, text), privado.wa_perguntar_nivel(bigint, text),
  privado.wa_listar_cursos(bigint, text, int, bigint[]), privado.wa_vincular(bigint, bigint), privado.wa_apresentar_curso(bigint), privado.wa_saudar(bigint),
  privado.wa_link_portal(bigint), privado.wa_pode_link(bigint), privado.wa_duvida(bigint, text), privado.wa_nao_entendi(bigint),
  privado.wa_cursos_texto(bigint, text, text), privado.wa_escolher(bigint, bigint[], text), privado.wa_robo(bigint, bigint), privado.wa_entrada(bigint, jsonb, boolean),
  privado.wa_api(text, text), privado.wa_reservar(bigint, bigint, int), privado.wa_membro(bigint), privado.wa_ve(bigint), privado.wa_carregar(bigint, text),
  privado.wa_assumir(bigint), privado.wa_janela(bigint), privado.wa_resumo_conversa(public.wa_conversas), privado.semear_demo_whatsapp(bigint),
  privado.limpar_demo(bigint) from public, anon, authenticated;
revoke execute on all functions in schema public from public, anon;
grant execute on function public.rpc_criar_chave_integracao(bigint, text, text[]), public.rpc_wa_painel(bigint, text), public.rpc_wa_conversa(bigint),
  public.rpc_wa_assumir(bigint), public.rpc_wa_responder(bigint, text), public.rpc_wa_enviar_video(bigint, bigint), public.rpc_wa_transferir(bigint, uuid),
  public.rpc_wa_equipe(bigint), public.rpc_wa_devolver(bigint), public.rpc_wa_encerrar(bigint), public.rpc_wa_configurar(bigint, jsonb),
  public.rpc_wa_simular(bigint, text, text, text, text, text), public.rpc_master_criar_demo(text), public.rpc_restaurar_demo(bigint) to authenticated;
select privado.conceder_publico();
