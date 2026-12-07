-- Matrícula 360° — migração 45 (vídeos para o candidato), PARTE A de 2: biblioteca, envio, link público e API do agente.
-- Para o SQL Editor do projeto jbimijcvvekomovodfze. Requer as migrações anteriores (até a 044).
-- CONFIRA o projeto na URL antes de executar. Idempotente. Transação única. A última linha deve ser commit;
begin;
-- Matrícula 360° — migração 45: vídeos para o candidato.
--   * Biblioteca por instituição: vídeo institucional (sem curso) e vídeos do curso (coordenação, apresentação do curso,
--     depoimento, infraestrutura). O vídeo fica hospedado fora (YouTube não listado, Vimeo, Google Drive ou site próprio):
--     o sistema guarda só o link. Nenhum armazenamento ou serviço pago.
--   * Só vídeo aprovado pelo gestor é enviado. Vídeo com pessoa (coordenação, depoimento) só é aprovado com a autorização de
--     uso de imagem e voz registrada [Não verificado: modelo de termo a validar com o jurídico].
--   * Envio pela ficha: WhatsApp ou e-mail pela caixa de saída (respeita descadastro e o modo simulação) ou "copiar" para o
--     atendente enviar. Cada envio tem link próprio (/v#código) que registra a abertura; a instituição pode trocar pelo link
--     direto do vídeo (melhor prévia no WhatsApp, sem medir abertura).
--   * Automação "Vídeos de boas-vindas" (desligada): lead novo recebe o institucional; depois, o vídeo do curso escolhido.
--   * Agente comercial (escopo agente): lista os vídeos da oportunidade e registra o envio que ele mesmo faz.
--   * Demonstração: vídeos fictícios (exemplo.invalid), envios e aberturas fictícios.
-- Idempotente.

insert into public.matriz_permissoes(operacao, modulo, descricao, papeis, abrangencia_minima, rpc) values
  ('videos.ver',     'CRM Educacional', 'Ver a biblioteca de vídeos e enviar ao candidato', array['gestor','reitoria','coordenador','comercial','secretaria'], 'curso', 'rpc_videos'),
  ('videos.gerir',   'CRM Educacional', 'Cadastrar e editar vídeos (institucional só o gestor; do curso, gestor e coordenação)', array['gestor','coordenador'], 'curso', 'rpc_salvar_video'),
  ('videos.aprovar', 'CRM Educacional', 'Aprovar vídeos para envio e configurar links', array['gestor'], 'ies', 'rpc_aprovar_video')
on conflict (operacao) do update set modulo = excluded.modulo, descricao = excluded.descricao, papeis = excluded.papeis,
  abrangencia_minima = excluded.abrangencia_minima, rpc = excluded.rpc;

-- Endereço público do site (para montar links completos) e preferência de link.
alter table public.ies add column if not exists endereco_publico text check (endereco_publico is null or (endereco_publico ~ '^https://[a-z0-9.-]+\.[a-z]{2,}(:[0-9]{2,5})?$' and length(endereco_publico) <= 120));
alter table public.ies add column if not exists videos_link_rastreado boolean not null default true;

create table if not exists public.videos (
  id bigint generated always as identity primary key,
  ies_id bigint not null references public.ies(id),
  curso_id bigint references public.cursos(id),
  tipo text not null check (tipo in ('institucional','processo_seletivo','infraestrutura','curso','coordenador','depoimento')),
  titulo text not null check (length(titulo) between 3 and 120),
  descricao text check (length(descricao) <= 500),
  url text not null check (url ~ '^https://[^\s/@]+\.[a-z]{2,}(/\S*)?$' and length(url) <= 500),
  plataforma text not null default 'outro' check (plataforma in ('youtube','vimeo','google_drive','instagram','outro')),
  duracao_seg int check (duracao_seg between 5 and 3600),
  apresentador text check (length(apresentador) <= 120),
  mensagem text check (length(mensagem) between 10 and 600),
  autorizacao_imagem boolean not null default false,
  autorizacao_registro text check (length(autorizacao_registro) <= 200),
  ativo boolean not null default true,
  ordem int not null default 0,
  versao int not null default 1,
  aprovado_por uuid references public.usuarios(id),
  aprovado_em timestamptz,
  criado_por uuid references public.usuarios(id),
  atualizado_por uuid references public.usuarios(id),
  atualizado_em timestamptz not null default now(),
  check (tipo not in ('curso','coordenador') or curso_id is not null),
  check (tipo not in ('institucional','processo_seletivo') or curso_id is null)
);
create table if not exists public.videos_envios (
  id bigint generated always as identity primary key,
  ies_id bigint not null references public.ies(id),
  video_id bigint not null references public.videos(id),
  oportunidade_id bigint not null references public.oportunidades(id),
  canal text not null check (canal in ('whatsapp','email','manual')),
  origem text not null check (origem in ('equipe','agente','automacao')),
  usuario_id uuid references public.usuarios(id),
  token_hash text unique,
  mensagem_id bigint references public.mensagens(id),
  status text not null default 'registrado' check (status in ('registrado','simulada','pendente','bloqueada')),
  enviado_em timestamptz not null default now(),
  primeiro_clique_em timestamptz,
  cliques int not null default 0
);
create index if not exists videos_ies on public.videos(ies_id, curso_id);
create index if not exists videos_curso on public.videos(curso_id);
create index if not exists videos_aprovado_por on public.videos(aprovado_por);
create index if not exists videos_criado_por on public.videos(criado_por);
create index if not exists videos_atualizado_por on public.videos(atualizado_por);
create index if not exists videos_envios_op on public.videos_envios(oportunidade_id, enviado_em);
create index if not exists videos_envios_video on public.videos_envios(video_id);
create index if not exists videos_envios_ies on public.videos_envios(ies_id, enviado_em);
create index if not exists videos_envios_usuario on public.videos_envios(usuario_id);
create index if not exists videos_envios_mensagem on public.videos_envios(mensagem_id);
do $$ declare t text; begin
  foreach t in array array['videos','videos_envios'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'privado' and p.proname = 'mfa_ok') then
      execute format('drop policy if exists mfa_obrigatorio on public.%I; create policy mfa_obrigatorio on public.%I as restrictive for all to authenticated using ((select privado.mfa_ok()))', t, t);
    end if;
  end loop;
end $$;

-- ---------------------------------------------------------------- apoio
create or replace function privado.video_plataforma(p_url text) returns text
language sql immutable set search_path = '' as $$
  select case when p_url ~* '^https://([a-z0-9-]+\.)?(youtube\.com|youtu\.be)/' then 'youtube'
              when p_url ~* '^https://([a-z0-9-]+\.)?vimeo\.com/' then 'vimeo'
              when p_url ~* '^https://drive\.google\.com/' then 'google_drive'
              when p_url ~* '^https://(www\.)?instagram\.com/' then 'instagram' else 'outro' end
$$;

create or replace function privado.video_mensagem_padrao(p_tipo text) returns text
language sql immutable set search_path = '' as $$
  select case p_tipo
    when 'coordenador' then 'Oi, {{nome}}! A coordenação de {{curso}} gravou um recado para você: {{video}}'
    when 'curso' then 'Oi, {{nome}}! Separei um vídeo curto sobre {{curso}}: {{video}}'
    when 'depoimento' then 'Oi, {{nome}}! Veja o que diz quem já estuda com a gente: {{video}}'
    when 'infraestrutura' then 'Oi, {{nome}}! Conheça a estrutura da {{instituicao}}: {{video}}'
    when 'processo_seletivo' then 'Oi, {{nome}}! Este vídeo explica como funciona o ingresso na {{instituicao}}: {{video}}'
    else 'Oi, {{nome}}! Separei um vídeo rápido para você conhecer a {{instituicao}}: {{video}}' end
$$;

-- Vídeos que servem a uma oportunidade: institucionais e do curso dela, com a situação de envio.
create or replace function privado.videos_op(p_op bigint, p_aprovados boolean) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'tipo', v.tipo, 'titulo', v.titulo, 'descricao', v.descricao, 'plataforma', v.plataforma,
      'duracao_seg', v.duracao_seg, 'apresentador', v.apresentador, 'do_curso', v.curso_id is not null, 'aprovado', v.aprovado_em is not null,
      'enviado_em', e.enviado_em, 'aberto_em', e.primeiro_clique_em, 'envios', coalesce(e.n, 0))
      order by (v.curso_id is not null), case v.tipo when 'institucional' then 0 when 'coordenador' then 1 when 'curso' then 2 else 3 end, v.ordem, v.id), '[]'::jsonb)
    from public.oportunidades o
    join public.videos v on v.ies_id = o.ies_id and v.ativo and (v.curso_id is null or v.curso_id = o.curso_id) and (not p_aprovados or v.aprovado_em is not null)
    left join lateral (select max(x.enviado_em) enviado_em, min(x.primeiro_clique_em) primeiro_clique_em, count(*) n from public.videos_envios x
                        where x.oportunidade_id = o.id and x.video_id = v.id) e on true
   where o.id = p_op
$$;

-- Registra o envio e devolve o texto pronto. p_canal: whatsapp ou email (caixa de saída), manual (o atendente ou o agente envia).
create or replace function privado.video_enviar(p_op bigint, p_video bigint, p_canal text, p_origem text, p_usuario uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare o public.oportunidades; v public.videos; i public.ies; t text; v_link text; v_texto text; v_status text := 'registrado'; v_msg bigint; v_id bigint; bloq text;
begin
  select * into o from public.oportunidades where id = p_op;
  select * into v from public.videos where id = p_video and ies_id = o.ies_id and ativo and (curso_id is null or curso_id = o.curso_id);
  if not found then perform privado.erro_http(404, 'P0002', 'Vídeo não encontrado para este candidato'); end if;
  if v.aprovado_em is null then perform privado.erro_http(409, '55000', 'Vídeo ainda não aprovado pelo gestor'); end if;
  if p_canal not in ('whatsapp','email','manual') then raise exception 'Canal: whatsapp, email ou manual' using errcode = '22023'; end if;
  if exists (select 1 from public.pessoas where id = o.pessoa_id and anonimizada_em is not null) then perform privado.erro_http(404, 'P0002', 'Oportunidade não encontrada'); end if;
  if exists (select 1 from public.videos_envios where oportunidade_id = p_op and video_id = p_video and enviado_em > now() - interval '7 days') then
    perform privado.erro_http(409, '23505', 'Este vídeo já foi enviado a este candidato nos últimos 7 dias');
  end if;
  if (select count(*) from public.videos_envios where oportunidade_id = p_op and enviado_em > now() - interval '24 hours') >= 3 then
    perform privado.erro_http(429, '54000', 'Limite de 3 vídeos por candidato em 24 horas');
  end if;
  bloq := privado.bloqueio_canal(p_op, case when p_canal = 'manual' then null else p_canal end);
  if p_canal <> 'manual' and bloq is not null then perform privado.erro_http(409, '55000', 'Canal indisponível: ' || bloq); end if;
  select * into i from public.ies where id = o.ies_id;
  if p_canal <> 'manual' and i.videos_link_rastreado and i.endereco_publico is null then
    perform privado.erro_http(409, '55000', 'Configure o endereço público do site (página Vídeos) para enviar pela caixa de saída, ou use Copiar');
  end if;
  if i.videos_link_rastreado then
    t := privado.novo_token();
    v_link := coalesce(i.endereco_publico, '') || '/v#' || t;
  else
    v_link := v.url;
  end if;
  v_texto := privado.render(replace(coalesce(v.mensagem, privado.video_mensagem_padrao(v.tipo)), '{{video}}', v_link), p_op);
  if position(v_link in v_texto) = 0 then v_texto := v_texto || ' ' || v_link; end if;
  if p_canal <> 'manual' then
    v_status := privado.enfileirar(p_op, p_canal, case when p_canal = 'email' then left(v.titulo, 150) end, v_texto, 'video');
    select id into v_msg from public.mensagens where oportunidade_id = p_op and origem = 'video' order by id desc limit 1;
  end if;
  insert into public.videos_envios(ies_id, video_id, oportunidade_id, canal, origem, usuario_id, token_hash, mensagem_id, status)
  values (o.ies_id, v.id, p_op, p_canal, p_origem, p_usuario, case when t is not null then privado.hash_token(t) end, v_msg, v_status)
  returning id into v_id;
  perform privado.auditar(o.ies_id, 'video.enviar', 'oportunidade', p_op::text, jsonb_build_object('video_id', v.id, 'canal', p_canal, 'origem', p_origem, 'status', v_status));
  return jsonb_build_object('envio_id', v_id, 'status', v_status, 'texto', v_texto, 'link', v_link, 'rastreado', i.videos_link_rastreado,
    'link_relativo', i.videos_link_rastreado and i.endereco_publico is null);
end $$;

-- ---------------------------------------------------------------- biblioteca
create or replace function public.rpc_videos(p_ies bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare i public.ies;
begin
  perform privado.autorizar(p_ies, 'videos.ver');
  select * into i from public.ies where id = p_ies;
  return jsonb_build_object(
    'pode_gerir', privado.pode(p_ies, 'videos.gerir'), 'pode_aprovar', privado.pode(p_ies, 'videos.aprovar'),
    'endereco_publico', i.endereco_publico, 'link_rastreado', i.videos_link_rastreado,
    'automacao_ativa', coalesce((select ativa from public.automacoes where ies_id = p_ies and codigo = 'videos'), false),
    'videos', (select coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'curso_id', v.curso_id, 'curso', c.nome || ' · ' || c.turno, 'tipo', v.tipo, 'titulo', v.titulo,
        'descricao', v.descricao, 'url', v.url, 'plataforma', v.plataforma, 'duracao_seg', v.duracao_seg, 'apresentador', v.apresentador,
        'mensagem', v.mensagem, 'mensagem_padrao', privado.video_mensagem_padrao(v.tipo), 'autorizacao_imagem', v.autorizacao_imagem,
        'autorizacao_registro', v.autorizacao_registro, 'ativo', v.ativo, 'ordem', v.ordem, 'versao', v.versao,
        'aprovado', v.aprovado_em is not null, 'aprovado_por', privado.nome_usuario(v.aprovado_por), 'aprovado_em', v.aprovado_em,
        'atualizado_em', v.atualizado_em, 'envios', coalesce(e.envios, 0), 'abertos', coalesce(e.abertos, 0), 'rastreados', coalesce(e.rastreados, 0))
        order by (v.curso_id is not null), c.nome, v.ordem, v.id), '[]'::jsonb)
      from public.videos v left join public.cursos c on c.id = v.curso_id
      left join lateral (select count(*) envios, count(*) filter (where x.primeiro_clique_em is not null) abertos, count(*) filter (where x.token_hash is not null) rastreados
                           from public.videos_envios x where x.video_id = v.id) e on true
     where v.ies_id = p_ies and (v.curso_id is null or privado.tem_acesso(p_ies, v.curso_id, array['gestor','reitoria','coordenador','comercial','secretaria']))));
end $$;

create or replace function public.rpc_salvar_video(p_ies bigint, p_dados jsonb, p_id bigint default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.videos; v_curso bigint := nullif(p_dados->>'curso_id', '')::bigint; v_tipo text := p_dados->>'tipo'; v_url text := trim(coalesce(p_dados->>'url', ''));
  v_id bigint; v_dur int := nullif(p_dados->>'duracao_seg', '')::int;
begin
  perform privado.autorizar(p_ies, 'videos.gerir');
  if p_id is not null then
    select * into v from public.videos where id = p_id and ies_id = p_ies for update;
    if not found then perform privado.erro_http(404, 'P0002', 'Vídeo não encontrado'); end if;
    if not privado.tem_acesso(p_ies, coalesce(v.curso_id, -1), array['gestor','coordenador']) and not privado.tem_acesso_ies(p_ies, array['gestor']) then
      raise exception 'Seu perfil não tem permissão para este vídeo' using errcode = '42501'; end if;
  end if;
  if v_tipo not in ('institucional','processo_seletivo','infraestrutura','curso','coordenador','depoimento') then raise exception 'Tipo de vídeo inválido' using errcode = '22023'; end if;
  if v_tipo in ('curso','coordenador') and v_curso is null then raise exception 'Escolha o curso do vídeo' using errcode = '22023'; end if;
  if v_tipo in ('institucional','processo_seletivo') then v_curso := null; end if;
  if v_curso is not null and not exists (select 1 from public.cursos where id = v_curso and ies_id = p_ies) then raise exception 'Curso inválido' using errcode = '22023'; end if;
  -- institucional: só o gestor; do curso: gestor ou coordenação daquele curso
  if v_curso is null and not privado.tem_acesso_ies(p_ies, array['gestor']) then raise exception 'Só o gestor cadastra vídeo institucional' using errcode = '42501'; end if;
  if v_curso is not null and not privado.tem_acesso(p_ies, v_curso, array['gestor','coordenador']) then raise exception 'Seu perfil não tem permissão para este curso' using errcode = '42501'; end if;
  if v_url !~ '^https://[^\s/@]+\.[a-z]{2,}(/\S*)?$' or length(v_url) > 500 then raise exception 'Informe o link do vídeo começando com https://' using errcode = '22023'; end if;
  if length(coalesce(trim(p_dados->>'titulo'), '')) not between 3 and 120 then raise exception 'Título com 3 a 120 caracteres' using errcode = '22023'; end if;
  if nullif(trim(p_dados->>'mensagem'), '') is not null and position('{{video}}' in p_dados->>'mensagem') = 0 then
    raise exception 'A mensagem precisa ter {{video}} no lugar do link' using errcode = '22023'; end if;
  if v_dur is not null and v_dur not between 5 and 3600 then raise exception 'Duração entre 5 segundos e 1 hora' using errcode = '22023'; end if;
  if p_id is null then
    insert into public.videos(ies_id, curso_id, tipo, titulo, descricao, url, plataforma, duracao_seg, apresentador, mensagem, autorizacao_imagem, autorizacao_registro,
                              ativo, ordem, criado_por, atualizado_por)
    values (p_ies, v_curso, v_tipo, trim(p_dados->>'titulo'), nullif(trim(p_dados->>'descricao'), ''), v_url, privado.video_plataforma(v_url), v_dur,
            nullif(trim(p_dados->>'apresentador'), ''), nullif(trim(p_dados->>'mensagem'), ''), coalesce((p_dados->>'autorizacao_imagem')::boolean, false),
            nullif(trim(p_dados->>'autorizacao_registro'), ''), coalesce((p_dados->>'ativo')::boolean, true), coalesce((p_dados->>'ordem')::int, 0),
            (select auth.uid()), (select auth.uid()))
    returning id into v_id;
  else
    update public.videos set curso_id = v_curso, tipo = v_tipo, titulo = trim(p_dados->>'titulo'), descricao = nullif(trim(p_dados->>'descricao'), ''), url = v_url,
      plataforma = privado.video_plataforma(v_url), duracao_seg = v_dur, apresentador = nullif(trim(p_dados->>'apresentador'), ''),
      mensagem = nullif(trim(p_dados->>'mensagem'), ''), autorizacao_imagem = coalesce((p_dados->>'autorizacao_imagem')::boolean, false),
      autorizacao_registro = nullif(trim(p_dados->>'autorizacao_registro'), ''), ativo = coalesce((p_dados->>'ativo')::boolean, true),
      ordem = coalesce((p_dados->>'ordem')::int, 0), versao = versao + 1, aprovado_por = null, aprovado_em = null,
      atualizado_por = (select auth.uid()), atualizado_em = now()
     where id = p_id returning id into v_id;
  end if;
  perform privado.auditar(p_ies, 'video.salvar', 'ies', p_ies::text, jsonb_build_object('video_id', v_id, 'tipo', v_tipo, 'curso_id', v_curso, 'titulo', trim(p_dados->>'titulo')));
  return jsonb_build_object('id', v_id, 'aprovado', false);
end $$;

create or replace function public.rpc_aprovar_video(p_id bigint, p_aprovar boolean default true)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.videos;
begin
  select * into v from public.videos where id = p_id for update;
  if not found then perform privado.erro_http(404, 'P0002', 'Vídeo não encontrado'); end if;
  perform privado.autorizar(v.ies_id, 'videos.aprovar');
  if p_aprovar and v.tipo in ('coordenador','depoimento') and not v.autorizacao_imagem then
    raise exception 'Registre a autorização de uso de imagem e voz antes de aprovar' using errcode = '22023'; end if;
  update public.videos set aprovado_por = case when p_aprovar then (select auth.uid()) end, aprovado_em = case when p_aprovar then now() end where id = p_id;
  perform privado.auditar(v.ies_id, 'video.aprovar', 'ies', v.ies_id::text, jsonb_build_object('video_id', p_id, 'titulo', v.titulo, 'aprovar', p_aprovar));
  return jsonb_build_object('id', p_id, 'aprovado', p_aprovar);
end $$;

create or replace function public.rpc_configurar_videos(p_ies bigint, p_endereco_publico text, p_link_rastreado boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_end text := nullif(rtrim(lower(trim(coalesce(p_endereco_publico, ''))), '/'), '');
begin
  perform privado.autorizar(p_ies, 'videos.aprovar');
  if v_end is not null and (v_end !~ '^https://[a-z0-9.-]+\.[a-z]{2,}(:[0-9]{2,5})?$' or length(v_end) > 120) then
    raise exception 'Endereço público: só https://dominio, sem caminho' using errcode = '22023'; end if;
  update public.ies set endereco_publico = v_end, videos_link_rastreado = coalesce(p_link_rastreado, true) where id = p_ies;
  perform privado.auditar(p_ies, 'videos.configurar', 'ies', p_ies::text, jsonb_build_object('endereco_publico', v_end, 'link_rastreado', coalesce(p_link_rastreado, true)));
  return jsonb_build_object('endereco_publico', v_end, 'link_rastreado', coalesce(p_link_rastreado, true));
end $$;

-- ---------------------------------------------------------------- ficha do candidato
create or replace function public.rpc_videos_op(p_op bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.oportunidades; i public.ies;
begin
  o := privado.carregar_op(p_op, array['comercial','gestor','coordenador','secretaria','reitoria']);
  select * into i from public.ies where id = o.ies_id;
  return jsonb_build_object('videos', privado.videos_op(p_op, false), 'endereco_publico', i.endereco_publico, 'link_rastreado', i.videos_link_rastreado,
    'pode_enviar', privado.ve_op(o.ies_id, o.curso_id, o.responsavel_id, array['comercial','gestor','coordenador']),
    'bloqueios', jsonb_build_object('whatsapp', privado.bloqueio_canal(p_op, 'whatsapp'), 'email', privado.bloqueio_canal(p_op, 'email')));
end $$;

create or replace function public.rpc_enviar_video(p_op bigint, p_video bigint, p_canal text default 'manual')
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.oportunidades;
begin
  o := privado.carregar_op(p_op, array['comercial','gestor','coordenador']);
  return privado.video_enviar(o.id, p_video, p_canal, 'equipe', (select auth.uid()));
end $$;

-- ---------------------------------------------------------------- link público
-- Abre o vídeo: registra a abertura e devolve só o link do vídeo e o nome da instituição (nenhum dado do candidato).
create or replace function public.rpc_publico_video(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare e public.videos_envios; v public.videos;
begin
  if p_token is null or p_token !~ '^[0-9a-f]{64}$' then perform privado.erro_http(404, 'P0002', 'Link inválido ou expirado'); end if;
  select * into e from public.videos_envios where token_hash = privado.hash_token(p_token) for update;
  if not found or e.enviado_em < now() - interval '365 days' then perform privado.erro_http(404, 'P0002', 'Link inválido ou expirado'); end if;
  select * into v from public.videos where id = e.video_id;
  if not v.ativo then perform privado.erro_http(410, 'P0002', 'Este vídeo não está mais disponível'); end if;
  update public.videos_envios set cliques = least(cliques + 1, 100000), primeiro_clique_em = coalesce(primeiro_clique_em, now()) where id = e.id;
  if e.mensagem_id is not null and e.primeiro_clique_em is null then
    insert into public.mensagens_eventos(mensagem_id, tipo) values (e.mensagem_id, 'clicada');
  end if;
  return jsonb_build_object('url', v.url, 'titulo', v.titulo, 'plataforma', v.plataforma,
    'instituicao', (select nome from public.ies where id = e.ies_id), 'demonstracao', v.url ~ '^https://[^/]+\.invalid(/|$)');
end $$;

-- ---------------------------------------------------------------- agente comercial
create or replace function public.rpc_api_videos(p_chave text, p_op bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ies bigint := privado.api_ies(p_chave, 'agente', 'videos'); o public.oportunidades;
begin
  o := privado.api_op(v_ies, p_op);
  return jsonb_build_object('videos', privado.videos_op(o.id, true),
    'regra', 'Envie no máximo um vídeo por vez, quando fizer sentido na conversa: o institucional para quem ainda não conhece a instituição; o do curso quando o candidato demonstrar interesse no curso. Registre cada envio em rpc_api_enviar_video e use o texto devolvido.');
end $$;

create or replace function public.rpc_api_enviar_video(p_chave text, p_op bigint, p_video bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ies bigint := privado.api_ies(p_chave, 'agente', 'enviar_video'); o public.oportunidades; bloq text;
begin
  o := privado.api_op(v_ies, p_op);
  bloq := privado.bloqueio_canal(o.id, 'whatsapp');
  if bloq is not null then perform privado.erro_http(409, '55000', 'Canal indisponível: ' || bloq); end if;
  return privado.video_enviar(o.id, p_video, 'manual', 'agente', null) || jsonb_build_object('canal', 'whatsapp');
end $$;

-- permissões desta parte
do $$ declare f record; begin
  for f in select p.oid::regprocedure a from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'privado' and p.proname = any (array['video_plataforma', 'video_mensagem_padrao', 'videos_op', 'video_enviar']) loop
    execute format('revoke execute on function %s from public, anon', f.a);
  end loop;
end $$;
revoke execute on all functions in schema public from public, anon;
do $$ declare f record; begin
  for f in select p.oid::regprocedure a from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname = any (array['rpc_videos', 'rpc_salvar_video', 'rpc_aprovar_video', 'rpc_configurar_videos', 'rpc_videos_op', 'rpc_enviar_video']) loop
    execute format('grant execute on function %s to authenticated', f.a);
  end loop;
end $$;
select privado.conceder_publico();

commit;
