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

-- ================================================================ automação e demonstração
-- Vídeos de boas-vindas: lead novo recebe o institucional; passado o intervalo, o vídeo do curso (coordenação primeiro).
create or replace function privado.auto_videos(p_ies bigint, p_horas int) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare i public.ies; o record; v bigint; n_inst int := 0; n_curso int := 0; n_bloq int := 0; r jsonb; canal text; v_desde timestamptz;
begin
  select * into i from public.ies where id = p_ies;
  -- só leads que chegaram depois de a automação ser ligada (nada de disparo em massa para a base antiga), até 7 dias
  select greatest(now() - interval '7 days', coalesce(alterada_em, '-infinity')) into v_desde from public.automacoes where ies_id = p_ies and codigo = 'videos';
  if i.videos_link_rastreado and i.endereco_publico is null then return jsonb_build_object('sem_endereco_publico', 1); end if;
  for o in select x.id, x.curso_id from public.oportunidades x join public.pessoas p on p.id = x.pessoa_id
            where x.ies_id = p_ies and x.etapa in ('novo','contato','inscrito') and x.criado_em > coalesce(v_desde, now() - interval '7 days') and p.anonimizada_em is null
              and (select count(*) from public.videos_envios e where e.oportunidade_id = x.id and e.enviado_em > now() - interval '24 hours') = 0
            order by x.id limit 300 loop
    canal := case when privado.bloqueio_canal(o.id, 'whatsapp') is null then 'whatsapp' when privado.bloqueio_canal(o.id, 'email') is null then 'email' end;
    if canal is null then n_bloq := n_bloq + 1; continue; end if;
    v := null;
    if not exists (select 1 from public.videos_envios e join public.videos w on w.id = e.video_id where e.oportunidade_id = o.id and w.tipo = 'institucional') then
      select id into v from public.videos where ies_id = p_ies and ativo and aprovado_em is not null and tipo = 'institucional' order by ordem, id limit 1;
      if v is not null then
        begin r := privado.video_enviar(o.id, v, canal, 'automacao', null); n_inst := n_inst + 1;
        exception when others then n_bloq := n_bloq + 1; end;
        continue;
      end if;
    end if;
    if not exists (select 1 from public.videos_envios e join public.videos w on w.id = e.video_id where e.oportunidade_id = o.id and w.curso_id is not null)
       and not exists (select 1 from public.videos_envios e where e.oportunidade_id = o.id and e.enviado_em > now() - make_interval(hours => p_horas)) then
      select id into v from public.videos where ies_id = p_ies and ativo and aprovado_em is not null and curso_id = o.curso_id
       order by case tipo when 'coordenador' then 0 when 'curso' then 1 else 2 end, ordem, id limit 1;
      if v is not null then
        begin r := privado.video_enviar(o.id, v, canal, 'automacao', null); n_curso := n_curso + 1;
        exception when others then n_bloq := n_bloq + 1; end;
      end if;
    end if;
  end loop;
  return jsonb_build_object('institucionais', n_inst, 'do_curso', n_curso, 'bloqueados', n_bloq);
end $$;

do $$ begin
  alter table public.automacoes drop constraint if exists automacoes_codigo_check;
  alter table public.automacoes add constraint automacoes_codigo_check check (codigo in ('ciclo_maim','regua','expirar_propostas','rematricula',
    'escalonar_casos','casos_financeiros','bloqueio_inadimplentes','limpeza_tecnica','disparos','nutricao','reputacao','videos'));
end $$;

create or replace function privado.automacoes_padrao(p_ies bigint) returns void
language sql security definer set search_path = '' as $$
  insert into public.automacoes(ies_id, codigo, ativa, parametros) values
    (p_ies, 'ciclo_maim', true, '{}'), (p_ies, 'regua', true, '{}'), (p_ies, 'expirar_propostas', true, '{}'),
    (p_ies, 'rematricula', true, '{}'), (p_ies, 'escalonar_casos', true, '{"horas_vencido": 24}'),
    (p_ies, 'casos_financeiros', true, '{"dias_atraso": 30}'), (p_ies, 'bloqueio_inadimplentes', false, '{"dias_atraso": 60}'),
    (p_ies, 'limpeza_tecnica', true, '{}'), (p_ies, 'disparos', true, '{}'), (p_ies, 'nutricao', true, '{}'), (p_ies, 'reputacao', true, '{}'),
    (p_ies, 'videos', false, '{"horas_curso": 24}')
  on conflict (ies_id, codigo) do nothing;
$$;

create or replace function privado.executar_automacoes(p_ies bigint default null, p_origem text default 'agendador') returns jsonb
language plpgsql security definer set search_path = '' as $$
declare i record; a public.automacoes; r jsonb; tudo jsonb := '{}'::jsonb; por_ies jsonb; ex bigint; mudou boolean;
begin
  for i in select id from public.ies where status = 'ativa' and (p_ies is null or id = p_ies) loop
    perform privado.automacoes_padrao(i.id);
    insert into public.automacoes_execucoes(ies_id, origem, inicio) values (i.id, p_origem, clock_timestamp()) returning id into ex;
    por_ies := '{}'::jsonb; mudou := false;
    for a in select * from public.automacoes where ies_id = i.id and ativa order by codigo loop
      begin
        r := case a.codigo
          when 'ciclo_maim' then privado.auto_ciclo_maim(i.id)
          when 'regua' then privado.auto_regua(i.id)
          when 'expirar_propostas' then privado.auto_expirar_propostas(i.id)
          when 'rematricula' then privado.auto_rematricula(i.id)
          when 'escalonar_casos' then privado.auto_escalonar_casos(i.id, coalesce((a.parametros->>'horas_vencido')::int, 24))
          when 'casos_financeiros' then privado.auto_casos_financeiros(i.id, coalesce((a.parametros->>'dias_atraso')::int, 30))
          when 'bloqueio_inadimplentes' then privado.auto_bloqueio_inadimplentes(i.id, coalesce((a.parametros->>'dias_atraso')::int, 60))
          when 'limpeza_tecnica' then privado.auto_limpeza(i.id)
          when 'disparos' then privado.auto_disparos(i.id)
          when 'nutricao' then privado.auto_nutricao(i.id)
          when 'reputacao' then privado.auto_reputacao(i.id)
          when 'videos' then privado.auto_videos(i.id, least(greatest(coalesce((a.parametros->>'horas_curso')::int, 24), 1), 720)) end;
      exception when others then r := jsonb_build_object('erro', sqlerrm);
      end;
      update public.automacoes set ultima_execucao = now(), ultimo_resultado = r where ies_id = i.id and codigo = a.codigo;
      por_ies := por_ies || jsonb_build_object(a.codigo, r);
      if exists (select 1 from jsonb_each(r) e where e.key = 'erro' or (jsonb_typeof(e.value) = 'number' and (e.value)::text <> '0')) then mudou := true; end if;
    end loop;
    update public.automacoes_execucoes set fim = clock_timestamp(), resultado = por_ies where id = ex;
    if mudou or p_origem = 'manual' then perform privado.auditar(i.id, 'automacao.executar', 'ies', i.id::text, jsonb_build_object('origem', p_origem, 'resultado', por_ies)); end if;
    tudo := tudo || jsonb_build_object(i.id::text, por_ies);
  end loop;
  delete from public.automacoes_execucoes where inicio < now() - interval '90 days';
  return tudo;
end $$;

select privado.automacoes_padrao(id) from public.ies;

-- Parâmetro novo (horas_curso) aceito na configuração das automações.
create or replace function public.rpc_configurar_automacao(p_ies bigint, p_codigo text, p_ativa boolean, p_parametros jsonb default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v text;
begin
  perform privado.autorizar(p_ies, 'automacao.gerir');
  perform privado.automacoes_padrao(p_ies);
  if p_parametros is not null then
    for v in select jsonb_object_keys(p_parametros) loop
      if v not in ('dias_atraso','horas_vencido','horas_curso') or jsonb_typeof(p_parametros->v) <> 'number' or (p_parametros->>v)::int not between 1 and 365 then
        raise exception 'Parâmetro inválido: %', v using errcode = '22023'; end if;
    end loop;
  end if;
  update public.automacoes set ativa = p_ativa, parametros = coalesce(p_parametros, parametros), alterada_por = (select auth.uid()), alterada_em = now()
   where ies_id = p_ies and codigo = p_codigo;
  if not found then perform privado.erro_http(404, 'P0002', 'Automação não encontrada'); end if;
  perform privado.auditar(p_ies, 'automacao.configurar', 'ies', p_ies::text, jsonb_build_object('codigo', p_codigo, 'ativa', p_ativa, 'parametros', p_parametros));
  return jsonb_build_object('codigo', p_codigo, 'ativa', p_ativa);
end $$;

-- Demonstração: vídeos fictícios (link exemplo.invalid, a página pública avisa que é fictício), envios e aberturas fictícios.
-- Os vídeos ficam ao restaurar a demonstração (o apresentador pode trocar por links reais); os envios são recriados.
create or replace function privado.semear_demo_videos(p_ies bigint, p_usuario uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare c record; o record; v_inst bigint; v bigint; n_env int := 0; k int := 0;
begin
  if not exists (select 1 from public.videos where ies_id = p_ies) then
    insert into public.videos(ies_id, tipo, titulo, descricao, url, plataforma, duracao_seg, autorizacao_imagem, autorizacao_registro, ordem, aprovado_por, aprovado_em, criado_por, atualizado_por)
    values (p_ies, 'institucional', 'Conheça a instituição em 2 minutos (fictício)', 'Campus, laboratórios, biblioteca e apoio ao aluno.',
            'https://exemplo.invalid/videos/institucional', 'outro', 120, true, 'Demonstração: autorização fictícia', 0, p_usuario, now(), p_usuario, p_usuario),
           (p_ies, 'processo_seletivo', 'Como funciona o ingresso (fictício)', 'Vestibular, ENEM, transferência e documentos.',
            'https://exemplo.invalid/videos/ingresso', 'outro', 90, false, null, 1, p_usuario, now(), p_usuario, p_usuario);
    for c in select id, nome from public.cursos where ies_id = p_ies order by id limit 4 loop
      k := k + 1;
      insert into public.videos(ies_id, curso_id, tipo, titulo, descricao, url, plataforma, duracao_seg, apresentador, autorizacao_imagem, autorizacao_registro,
                                ordem, aprovado_por, aprovado_em, criado_por, atualizado_por)
      values (p_ies, c.id, 'coordenador', 'Recado da coordenação de ' || c.nome || ' (fictício)', 'A coordenação apresenta o curso, a rotina e o campo de atuação.',
              'https://exemplo.invalid/videos/curso-' || c.id, 'outro', 75 + 15 * k, 'Coordenação de ' || c.nome || ' (fictícia)', true,
              'Demonstração: autorização fictícia', 0, p_usuario, now(), p_usuario, p_usuario);
    end loop;
  end if;
  select id into v_inst from public.videos where ies_id = p_ies and tipo = 'institucional' and ativo and aprovado_em is not null order by ordem, id limit 1;
  for o in select x.id, x.curso_id, x.criado_em, row_number() over (order by x.id) rn from public.oportunidades x
            where x.ies_id = p_ies and x.etapa in ('contato','inscrito','pre_matricula') order by x.id limit 24 loop
    if v_inst is not null then
      insert into public.videos_envios(ies_id, video_id, oportunidade_id, canal, origem, usuario_id, token_hash, status, enviado_em, primeiro_clique_em, cliques)
      values (p_ies, v_inst, o.id, 'whatsapp', case when o.rn % 3 = 0 then 'agente' else 'automacao' end, null, privado.hash_token(privado.novo_token()), 'simulada',
              greatest(o.criado_em, now() - interval '20 days') + interval '2 hours',
              case when o.rn % 5 <> 0 then greatest(o.criado_em, now() - interval '20 days') + interval '5 hours' end, case when o.rn % 5 <> 0 then 1 + (o.rn % 3)::int else 0 end);
      n_env := n_env + 1;
    end if;
    select id into v from public.videos where ies_id = p_ies and curso_id = o.curso_id and ativo and aprovado_em is not null order by ordem, id limit 1;
    if v is not null and o.rn % 2 = 0 then
      insert into public.videos_envios(ies_id, video_id, oportunidade_id, canal, origem, usuario_id, token_hash, status, enviado_em, primeiro_clique_em, cliques)
      values (p_ies, v, o.id, 'manual', 'equipe', p_usuario, privado.hash_token(privado.novo_token()), 'registrado',
              greatest(o.criado_em, now() - interval '20 days') + interval '1 day 3 hours',
              case when o.rn % 4 <> 0 then greatest(o.criado_em, now() - interval '20 days') + interval '1 day 6 hours' end, case when o.rn % 4 <> 0 then 1 else 0 end);
      n_env := n_env + 1;
    end if;
  end loop;
  return jsonb_build_object('videos_envios', n_env);
end $$;

-- Limpeza da demonstração: igual à migração 39, mantendo a biblioteca de vídeos.
create or replace function privado.limpar_demo(p_ies bigint) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare t text; n int; total int := 0; passe int; restam int; manter constant text[] := array['ies','campus','cursos','escopos','usuarios','matriz_permissoes','auditoria',
  'convites','convites_usos','automacoes','trilhas_intervencao','documentos_exigidos','contratos_modelo','modelos_mensagem','integracoes','formularios',
  'funis','funil_versoes','funil_etapas','funil_cadencias','funil_metas','trilhas','modulos','rubricas','rubrica_criterios','cenarios','avaliacoes','pdis','progresso_modulos',
  'planos','objetivos','acoes','concorrencia','protocolos','chaves_integracao','videos'];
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
  perform privado.auditar(p_ies, 'demo.restaurar', 'ies', p_ies::text, a || r);
  return a || r;
end $$;

-- Demonstrações existentes: só acrescenta os vídeos e os envios (o movimento atual fica).
do $$ declare i record; v_master uuid := (select id from public.usuarios where master and revogado_em is null order by id limit 1); begin
  if v_master is null then return; end if;
  for i in select id from public.ies where demonstracao and not exists (select 1 from public.videos v where v.ies_id = ies.id) loop
    perform privado.semear_demo_videos(i.id, v_master);
  end loop;
end $$;

revoke execute on function privado.video_plataforma(text), privado.video_mensagem_padrao(text), privado.videos_op(bigint, boolean),
  privado.video_enviar(bigint, bigint, text, text, uuid), privado.auto_videos(bigint, int), privado.automacoes_padrao(bigint),
  privado.executar_automacoes(bigint, text), privado.semear_demo_videos(bigint, uuid), privado.limpar_demo(bigint) from public, anon, authenticated;
revoke execute on all functions in schema public from public, anon;
grant execute on function public.rpc_videos(bigint), public.rpc_salvar_video(bigint, jsonb, bigint), public.rpc_aprovar_video(bigint, boolean),
  public.rpc_configurar_videos(bigint, text, boolean), public.rpc_videos_op(bigint), public.rpc_enviar_video(bigint, bigint, text),
  public.rpc_master_criar_demo(text), public.rpc_restaurar_demo(bigint), public.rpc_configurar_automacao(bigint, text, boolean, jsonb) to authenticated;
select privado.conceder_publico();
