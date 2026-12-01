-- Matrícula 360° — migração 38: marketing próprio, para substituir o RD Station.
--   * Páginas de captação por blocos (texto puro, sem HTML), publicadas em /p/<slug>, com o formulário da instituição e
--     contagem de visitas agregada por dia e origem (sem cookie e sem dado pessoal).
--   * Atribuição: UTM, gclid, fbclid, página e referência gravados na oportunidade; utm_campaign igual ao código da campanha
--     liga o lead à campanha e aos custos (custo por lead e por matrícula).
--   * Segmentos por filtro (curso, etapa, coorte, origem, campanha, faixa de pontuação, tempo sem interação, data de entrada).
--   * Disparos (envio único para um segmento) e fluxos de nutrição (sequência de mensagens com parada automática quando o
--     candidato responde, avança de etapa ou se descadastra). Agendar disparo e ativar fluxo exigem o gestor.
--   * Caixa de saída única (tabela mensagens) para régua, disparos e fluxos. Modo "simulação" (padrão: nada sai) ou
--     "integrador": o n8n retira as mensagens pela chave de integração (escopo "envio"), dentro da janela de horário,
--     envia pelo canal autorizado e devolve o resultado (enviada, falhou, devolvida, aberta, clicada, descadastro).
--   * Descadastro em um clique por link próprio (/descadastro#<código>), sem login.
--   * Conversões para os anúncios (escopo "conversoes"): lead, pré-matrícula e matrícula efetivada com gclid/fbclid e
--     e-mail e telefone em SHA-256; desligado por padrão e só para quem deu consentimento.
--   * Importação da base exportada do RD Station (planilha), com base legal explícita e preservação dos descadastros.
--   * Relatório de marketing: páginas, origens, campanhas (custo por lead e por matrícula), envios e fluxos.
-- Idempotente.

-- ---------------------------------------------------------------- configuração
alter table public.ies add column if not exists envio_modo text not null default 'simulacao' check (envio_modo in ('simulacao','integrador'));
alter table public.ies add column if not exists janela_envio jsonb not null default '{"inicio":"08:00","fim":"20:00","dias":[1,2,3,4,5,6]}'::jsonb;
alter table public.ies add column if not exists compartilhar_conversoes boolean not null default false;
alter table public.pessoas add column if not exists email_invalido_em timestamptz;
alter table public.pessoas add column if not exists whatsapp_invalido_em timestamptz;

insert into public.matriz_permissoes(operacao, modulo, descricao, papeis, abrangencia_minima, rpc) values
  ('marketing.gerir',   'Marketing e Captação', 'Páginas de captação, segmentos, rascunhos de disparos e fluxos, relatório de marketing', array['gestor','coordenador','comercial'], 'ies', 'rpc_paginas'),
  ('marketing.aprovar', 'Marketing e Captação', 'Agendar disparos, ativar fluxos, configurar envios e conversões, importar base', array['gestor'], 'ies', 'rpc_agendar_disparo')
on conflict (operacao) do update set modulo = excluded.modulo, descricao = excluded.descricao, papeis = excluded.papeis,
  abrangencia_minima = excluded.abrangencia_minima, rpc = excluded.rpc;

do $$ begin
  alter table public.chaves_integracao drop constraint if exists chaves_integracao_escopos_check;
  alter table public.chaves_integracao add constraint chaves_integracao_escopos_check
    check (escopos <@ array['leads','agente','envio','conversoes'] and cardinality(escopos) between 1 and 4);
  alter table public.automacoes drop constraint if exists automacoes_codigo_check;
  alter table public.automacoes add constraint automacoes_codigo_check check (codigo in ('ciclo_maim','regua','expirar_propostas','rematricula',
    'escalonar_casos','casos_financeiros','bloqueio_inadimplentes','limpeza_tecnica','disparos','nutricao'));
  alter table public.mensagens drop constraint if exists mensagens_status_check;
  alter table public.mensagens add constraint mensagens_status_check
    check (status in ('simulada','bloqueada','copiada_manual','pendente','reservada','enviada','falhou','devolvida'));
end $$;

-- ---------------------------------------------------------------- tabelas
create table if not exists public.paginas_captacao (
  id bigint generated always as identity primary key,
  ies_id bigint not null references public.ies(id),
  slug text not null unique check (slug ~ '^[a-z0-9][a-z0-9-]{3,60}$'),
  titulo text not null check (length(titulo) between 3 and 120),
  formulario_id bigint not null references public.formularios(id),
  blocos jsonb not null default '[]'::jsonb,
  cor text not null default '#1b64be' check (cor ~ '^#[0-9a-fA-F]{6}$'),
  publicada boolean not null default false,
  criado_por uuid references public.usuarios(id),
  criado_em timestamptz not null default now(),
  atualizado_por uuid references public.usuarios(id),
  atualizado_em timestamptz not null default now()
);
create table if not exists public.visitas_pagina (
  pagina_id bigint not null references public.paginas_captacao(id),
  dia date not null,
  origem text not null,
  visitas int not null default 0,
  primary key (pagina_id, dia, origem)
);
create table if not exists public.segmentos (
  id bigint generated always as identity primary key,
  ies_id bigint not null references public.ies(id),
  nome text not null check (length(nome) between 3 and 80),
  filtro jsonb not null default '{}'::jsonb,
  criado_por uuid references public.usuarios(id),
  atualizado_em timestamptz not null default now(),
  unique (ies_id, nome)
);
create table if not exists public.disparos (
  id bigint generated always as identity primary key,
  ies_id bigint not null references public.ies(id),
  nome text not null check (length(nome) between 3 and 100),
  segmento_id bigint not null references public.segmentos(id),
  canal text not null check (canal in ('email','whatsapp')),
  assunto text check (length(assunto) <= 150),
  corpo text not null check (length(corpo) between 10 and 4000),
  agendado_para timestamptz,
  status text not null default 'rascunho' check (status in ('rascunho','agendado','gerado','cancelado')),
  gerados int not null default 0,
  bloqueados int not null default 0,
  criado_por uuid references public.usuarios(id),
  aprovado_por uuid references public.usuarios(id),
  gerado_em timestamptz,
  atualizado_em timestamptz not null default now()
);
create table if not exists public.fluxos_nutricao (
  id bigint generated always as identity primary key,
  ies_id bigint not null references public.ies(id),
  nome text not null check (length(nome) between 3 and 100),
  segmento_id bigint not null references public.segmentos(id),
  passos jsonb not null default '[]'::jsonb,
  ativo boolean not null default false,
  criado_por uuid references public.usuarios(id),
  ativado_por uuid references public.usuarios(id),
  atualizado_em timestamptz not null default now(),
  unique (ies_id, nome)
);
create table if not exists public.fluxo_inscricoes (
  fluxo_id bigint not null references public.fluxos_nutricao(id),
  oportunidade_id bigint not null references public.oportunidades(id),
  ies_id bigint not null references public.ies(id),
  inicio_em timestamptz not null default now(),
  passo int not null default 0,
  status text not null default 'ativa' check (status in ('ativa','concluida','interrompida')),
  motivo text,
  atualizado_em timestamptz not null default now(),
  primary key (fluxo_id, oportunidade_id)
);
create table if not exists public.mensagens_eventos (
  id bigint generated always as identity primary key,
  mensagem_id bigint not null references public.mensagens(id),
  tipo text not null check (tipo in ('entregue','aberta','clicada','descadastro','devolvida')),
  em timestamptz not null default now()
);
create table if not exists public.tokens_descadastro (
  token_hash text primary key,
  pessoa_id bigint not null references public.pessoas(id),
  ies_id bigint not null references public.ies(id),
  canal text not null check (canal in ('email','whatsapp')),
  mensagem_id bigint references public.mensagens(id),
  criado_em timestamptz not null default now(),
  usado_em timestamptz
);
alter table public.mensagens add column if not exists assunto text check (length(assunto) <= 150);
alter table public.mensagens add column if not exists origem text not null default 'regua';
alter table public.mensagens add column if not exists disparo_id bigint references public.disparos(id);
alter table public.mensagens add column if not exists fluxo_id bigint references public.fluxos_nutricao(id);
alter table public.mensagens add column if not exists reservada_em timestamptz;
alter table public.mensagens add column if not exists enviada_em timestamptz;
alter table public.mensagens add column if not exists tentativas int not null default 0;
alter table public.mensagens add column if not exists erro text check (length(erro) <= 300);
alter table public.mensagens add column if not exists id_externo text check (length(id_externo) <= 120);
drop index if exists public.mensagem_regua_unica;
create unique index if not exists mensagem_regua_unica on public.mensagens(oportunidade_id, modelo_id) where modelo_id is not null and status in ('simulada','enviada','pendente','reservada');
create unique index if not exists mensagem_disparo_unica on public.mensagens(disparo_id, oportunidade_id) where disparo_id is not null;
create index if not exists mensagens_fila on public.mensagens(ies_id, status, canal) where status in ('pendente','reservada');
create index if not exists mensagens_disparo on public.mensagens(disparo_id);
create index if not exists mensagens_fluxo on public.mensagens(fluxo_id);
create index if not exists paginas_ies on public.paginas_captacao(ies_id);
create index if not exists paginas_form on public.paginas_captacao(formulario_id);
create index if not exists paginas_criado on public.paginas_captacao(criado_por);
create index if not exists paginas_atual on public.paginas_captacao(atualizado_por);
create index if not exists segmentos_criado on public.segmentos(criado_por);
create index if not exists disparos_ies on public.disparos(ies_id, status);
create index if not exists disparos_seg on public.disparos(segmento_id);
create index if not exists disparos_criado on public.disparos(criado_por);
create index if not exists disparos_aprovado on public.disparos(aprovado_por);
create index if not exists fluxos_seg on public.fluxos_nutricao(segmento_id);
create index if not exists fluxos_criado on public.fluxos_nutricao(criado_por);
create index if not exists fluxos_ativado on public.fluxos_nutricao(ativado_por);
create index if not exists fluxo_insc_op on public.fluxo_inscricoes(oportunidade_id);
create index if not exists fluxo_insc_ies on public.fluxo_inscricoes(ies_id, status);
create index if not exists msg_eventos_msg on public.mensagens_eventos(mensagem_id);
create index if not exists tokens_desc_pessoa on public.tokens_descadastro(pessoa_id);
create index if not exists tokens_desc_ies on public.tokens_descadastro(ies_id);
create index if not exists tokens_desc_msg on public.tokens_descadastro(mensagem_id);
create index if not exists op_origem_canal on public.oportunidades(ies_id, (origem_lead->>'canal'));

do $$ declare t text; begin
  foreach t in array array['paginas_captacao','visitas_pagina','segmentos','disparos','fluxos_nutricao','fluxo_inscricoes','mensagens_eventos','tokens_descadastro'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'privado' and p.proname = 'mfa_ok') then
      execute format('drop policy if exists mfa_obrigatorio on public.%I; create policy mfa_obrigatorio on public.%I as restrictive for all to authenticated using ((select privado.mfa_ok()))', t, t);
    end if;
  end loop;
end $$;

-- ---------------------------------------------------------------- atribuição
-- Origem do lead a partir dos dados enviados pela página ou pela integração (campos limitados, sem HTML).
create or replace function privado.origem_lead(p jsonb) returns jsonb
language sql immutable set search_path = '' as $$
  select nullif(jsonb_strip_nulls(jsonb_build_object(
    'canal', left(nullif(trim(coalesce(p->>'canal', p->>'utm_source')), ''), 60), 'campanha', left(nullif(trim(p->>'campanha'), ''), 120),
    'anuncio', left(nullif(trim(coalesce(p->>'anuncio', p->>'utm_content')), ''), 120),
    'utm_source', left(nullif(trim(p->>'utm_source'), ''), 80), 'utm_medium', left(nullif(trim(p->>'utm_medium'), ''), 80),
    'utm_campaign', left(nullif(trim(p->>'utm_campaign'), ''), 120), 'utm_term', left(nullif(trim(p->>'utm_term'), ''), 120),
    'gclid', left(nullif(trim(p->>'gclid'), ''), 200), 'fbclid', left(nullif(trim(p->>'fbclid'), ''), 200),
    'pagina', left(nullif(trim(p->>'pagina'), ''), 61), 'referencia', left(nullif(trim(p->>'referencia'), ''), 200),
    'id_externo', left(nullif(trim(p->>'id_externo'), ''), 80))), '{}'::jsonb)
$$;
-- Campanha pelo código: utm_campaign = campanhas.codigo da mesma instituição.
create or replace function privado.campanha_por_codigo(p_ies bigint, p_codigo text) returns bigint
language sql stable security definer set search_path = '' as $$
  select id from public.campanhas where ies_id = p_ies and codigo = lower(trim(p_codigo)) order by id desc limit 1
$$;
create or replace function privado.atribuir_campanha() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.campanha_id is null and new.origem_lead ? 'utm_campaign' then
    new.campanha_id := privado.campanha_por_codigo(new.ies_id, new.origem_lead->>'utm_campaign');
  end if;
  return new;
end $$;
drop trigger if exists op_atribuir_campanha on public.oportunidades;
create trigger op_atribuir_campanha before insert or update of origem_lead on public.oportunidades for each row execute function privado.atribuir_campanha();

-- ---------------------------------------------------------------- páginas de captação
create or replace function privado.validar_blocos(p jsonb) returns jsonb
language plpgsql immutable set search_path = '' as $$
declare b jsonb; it jsonb; out jsonb := '[]'::jsonb; itens jsonb;
begin
  if p is null or jsonb_typeof(p) <> 'array' or jsonb_array_length(p) > 20 then raise exception 'Blocos: lista com até 20 itens' using errcode = '22023'; end if;
  for b in select * from jsonb_array_elements(p) loop
    if b->>'tipo' not in ('destaque','beneficios','numeros','cursos','depoimentos','faq','texto','chamada') then
      raise exception 'Tipo de bloco inválido: %', b->>'tipo' using errcode = '22023'; end if;
    if length(coalesce(b->>'titulo', '')) > 150 or length(coalesce(b->>'texto', '')) > 2000 or length(coalesce(b->>'botao', '')) > 60 then
      raise exception 'Texto do bloco acima do limite' using errcode = '22023'; end if;
    itens := '[]'::jsonb;
    if b ? 'itens' then
      if jsonb_typeof(b->'itens') <> 'array' or jsonb_array_length(b->'itens') > 12 then raise exception 'Itens do bloco: até 12' using errcode = '22023'; end if;
      for it in select * from jsonb_array_elements(b->'itens') loop
        if length(coalesce(it->>'titulo', '')) > 120 or length(coalesce(it->>'texto', '')) > 600 then raise exception 'Item do bloco acima do limite' using errcode = '22023'; end if;
        itens := itens || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('titulo', nullif(trim(it->>'titulo'), ''), 'texto', nullif(trim(it->>'texto'), ''))));
      end loop;
    end if;
    out := out || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('tipo', b->>'tipo', 'titulo', nullif(trim(b->>'titulo'), ''),
      'texto', nullif(trim(b->>'texto'), ''), 'botao', nullif(trim(b->>'botao'), ''), 'itens', case when jsonb_array_length(itens) > 0 then itens end)));
  end loop;
  return out;
end $$;

create or replace function public.rpc_paginas(p_ies bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform privado.autorizar(p_ies, 'marketing.gerir');
  return jsonb_build_object(
    'paginas', (select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'slug', g.slug, 'titulo', g.titulo, 'formulario_id', g.formulario_id,
        'formulario', f.titulo, 'blocos', g.blocos, 'cor', g.cor, 'publicada', g.publicada, 'atualizado_em', g.atualizado_em,
        'visitas_30d', (select coalesce(sum(v.visitas), 0) from public.visitas_pagina v where v.pagina_id = g.id and v.dia > current_date - 30),
        'leads_30d', (select count(*) from public.oportunidades o where o.ies_id = p_ies and o.origem_lead->>'pagina' = g.slug and o.criado_em > now() - interval '30 days'))
        order by g.atualizado_em desc), '[]'::jsonb)
      from public.paginas_captacao g join public.formularios f on f.id = g.formulario_id where g.ies_id = p_ies),
    'formularios', (select coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'titulo', f.titulo, 'slug', f.slug, 'ativo', f.ativo) order by f.titulo), '[]'::jsonb)
      from public.formularios f where f.ies_id = p_ies));
end $$;

create or replace function public.rpc_salvar_pagina(p_ies bigint, p_dados jsonb, p_id bigint default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_id bigint; v_blocos jsonb := privado.validar_blocos(coalesce(p_dados->'blocos', '[]'::jsonb)); v_slug text := lower(trim(p_dados->>'slug'));
begin
  perform privado.autorizar(p_ies, 'marketing.gerir');
  if not exists (select 1 from public.formularios where id = (p_dados->>'formulario_id')::bigint and ies_id = p_ies) then
    raise exception 'Escolha um formulário desta instituição' using errcode = '22023'; end if;
  if v_slug is null or v_slug !~ '^[a-z0-9][a-z0-9-]{3,60}$' then raise exception 'Endereço: 4 a 61 letras minúsculas, números ou hífen' using errcode = '22023'; end if;
  if exists (select 1 from public.paginas_captacao where slug = v_slug and id is distinct from p_id) then raise exception 'Endereço já usado' using errcode = '22023'; end if;
  if p_id is null then
    insert into public.paginas_captacao(ies_id, slug, titulo, formulario_id, blocos, cor, publicada, criado_por, atualizado_por)
    values (p_ies, v_slug, trim(p_dados->>'titulo'), (p_dados->>'formulario_id')::bigint, v_blocos, coalesce(p_dados->>'cor', '#1b64be'),
            coalesce((p_dados->>'publicada')::boolean, false), (select auth.uid()), (select auth.uid())) returning id into v_id;
  else
    update public.paginas_captacao set slug = v_slug, titulo = trim(p_dados->>'titulo'), formulario_id = (p_dados->>'formulario_id')::bigint, blocos = v_blocos,
      cor = coalesce(p_dados->>'cor', cor), publicada = coalesce((p_dados->>'publicada')::boolean, publicada), atualizado_por = (select auth.uid()), atualizado_em = now()
     where id = p_id and ies_id = p_ies returning id into v_id;
    if v_id is null then perform privado.erro_http(404, 'P0002', 'Página não encontrada'); end if;
  end if;
  perform privado.auditar(p_ies, 'pagina.salvar', 'ies', p_ies::text, jsonb_build_object('pagina_id', v_id, 'slug', v_slug, 'publicada', coalesce((p_dados->>'publicada')::boolean, false)));
  return jsonb_build_object('id', v_id, 'slug', v_slug);
end $$;

-- Página pública: conteúdo + formulário; conta a visita (agregada por dia e origem). Só páginas publicadas de IES ativa.
create or replace function public.rpc_publico_pagina(p_slug text, p_origem text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare g public.paginas_captacao; f public.formularios; v_origem text := lower(coalesce(nullif(trim(p_origem), ''), 'direto'));
begin
  select * into g from public.paginas_captacao where slug = lower(p_slug) and publicada;
  if not found or not exists (select 1 from public.ies where id = g.ies_id and status = 'ativa') then perform privado.erro_http(404, 'P0002', 'Página não encontrada'); end if;
  select * into f from public.formularios where id = g.formulario_id;
  if not f.ativo then perform privado.erro_http(404, 'P0002', 'Página não encontrada'); end if;
  if v_origem !~ '^[a-z0-9_.-]{1,40}$' then v_origem := 'outro'; end if;
  insert into public.visitas_pagina(pagina_id, dia, origem, visitas) values (g.id, (now() at time zone 'America/Sao_Paulo')::date, v_origem, 1)
  on conflict (pagina_id, dia, origem) do update set visitas = public.visitas_pagina.visitas + 1;
  return jsonb_build_object('slug', g.slug, 'titulo', g.titulo, 'cor', g.cor, 'blocos', g.blocos, 'formulario_slug', f.slug,
    'formulario', public.rpc_publico_formulario(f.slug));
end $$;

-- ---------------------------------------------------------------- segmentos
create or replace function privado.validar_filtro(p jsonb) returns jsonb
language plpgsql immutable set search_path = '' as $$
declare k text;
begin
  if p is null or jsonb_typeof(p) <> 'object' then raise exception 'Filtro inválido' using errcode = '22023'; end if;
  for k in select jsonb_object_keys(p) loop
    if k not in ('cursos','etapas','coortes','canais','campanhas','faixas','sem_interacao_dias','criado_desde','criado_ate','base_legal') then
      raise exception 'Filtro desconhecido: %', k using errcode = '22023'; end if;
    if k in ('cursos','etapas','coortes','canais','campanhas','faixas','base_legal') and jsonb_typeof(p->k) <> 'array' then
      raise exception 'Filtro % deve ser uma lista', k using errcode = '22023'; end if;
  end loop;
  if p ? 'sem_interacao_dias' and ((p->>'sem_interacao_dias')::int not between 1 and 3650) then raise exception 'Dias sem interação: 1 a 3650' using errcode = '22023'; end if;
  if p ? 'faixas' and exists (select 1 from jsonb_array_elements_text(p->'faixas') x where x not in ('quente','morno','frio')) then
    raise exception 'Faixas: quente, morno, frio' using errcode = '22023'; end if;
  return p;
end $$;

-- Uma oportunidade por pessoa (a mais recente que atende ao filtro), nunca de titular anonimizado.
create or replace function privado.segmento_ops(p_ies bigint, p_filtro jsonb) returns table(oportunidade_id bigint, pessoa_id bigint)
language sql stable security definer set search_path = '' as $$
  select distinct on (o.pessoa_id) o.id, o.pessoa_id
    from public.oportunidades o join public.pessoas p on p.id = o.pessoa_id
   where o.ies_id = p_ies and p.anonimizada_em is null
     and (not (p_filtro ? 'cursos') or o.curso_id in (select x::bigint from jsonb_array_elements_text(p_filtro->'cursos') x))
     and (not (p_filtro ? 'etapas') or o.etapa in (select jsonb_array_elements_text(p_filtro->'etapas')))
     and (not (p_filtro ? 'coortes') or o.coorte in (select jsonb_array_elements_text(p_filtro->'coortes')))
     and (not (p_filtro ? 'canais') or coalesce(o.origem_lead->>'canal', 'sem_origem') in (select jsonb_array_elements_text(p_filtro->'canais')))
     and (not (p_filtro ? 'campanhas') or o.campanha_id in (select x::bigint from jsonb_array_elements_text(p_filtro->'campanhas') x))
     and (not (p_filtro ? 'base_legal') or p.base_legal in (select jsonb_array_elements_text(p_filtro->'base_legal')))
     and (not (p_filtro ? 'sem_interacao_dias') or coalesce(o.ultima_interacao_em, o.criado_em) < now() - make_interval(days => (p_filtro->>'sem_interacao_dias')::int))
     and (not (p_filtro ? 'criado_desde') or o.criado_em >= (p_filtro->>'criado_desde')::date)
     and (not (p_filtro ? 'criado_ate') or o.criado_em < (p_filtro->>'criado_ate')::date + 1)
     and (not (p_filtro ? 'faixas') or (select case when s >= 70 then 'quente' when s >= 40 then 'morno' else 'frio' end
                                          from (select (privado.score_oportunidade(o.id)->>'score')::int s) z) in (select jsonb_array_elements_text(p_filtro->'faixas')))
   order by o.pessoa_id, o.criado_em desc
$$;

create or replace function public.rpc_segmentos(p_ies bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform privado.autorizar(p_ies, 'marketing.gerir');
  return jsonb_build_object(
    'segmentos', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'nome', s.nome, 'filtro', s.filtro, 'atualizado_em', s.atualizado_em,
        'total', (select count(*) from privado.segmento_ops(p_ies, s.filtro))) order by s.nome), '[]'::jsonb) from public.segmentos s where s.ies_id = p_ies),
    'cursos', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'nome', c.nome, 'turno', c.turno) order by c.nome, c.turno), '[]'::jsonb) from public.cursos c where c.ies_id = p_ies),
    'campanhas', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'nome', c.nome, 'codigo', c.codigo) order by c.inicio desc), '[]'::jsonb) from public.campanhas c where c.ies_id = p_ies),
    'canais', (select coalesce(jsonb_agg(distinct coalesce(o.origem_lead->>'canal', 'sem_origem')), '[]'::jsonb) from public.oportunidades o where o.ies_id = p_ies),
    'coortes', (select coalesce(jsonb_agg(distinct o.coorte), '[]'::jsonb) from public.oportunidades o where o.ies_id = p_ies));
end $$;

create or replace function public.rpc_salvar_segmento(p_ies bigint, p_nome text, p_filtro jsonb, p_id bigint default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_id bigint;
begin
  perform privado.autorizar(p_ies, 'marketing.gerir');
  perform privado.validar_filtro(p_filtro);
  if length(coalesce(trim(p_nome), '')) not between 3 and 80 then raise exception 'Nome do segmento: 3 a 80 caracteres' using errcode = '22023'; end if;
  if p_id is null then
    insert into public.segmentos(ies_id, nome, filtro, criado_por) values (p_ies, trim(p_nome), p_filtro, (select auth.uid())) returning id into v_id;
  else
    update public.segmentos set nome = trim(p_nome), filtro = p_filtro, atualizado_em = now() where id = p_id and ies_id = p_ies returning id into v_id;
    if v_id is null then perform privado.erro_http(404, 'P0002', 'Segmento não encontrado'); end if;
  end if;
  perform privado.auditar(p_ies, 'segmento.salvar', 'ies', p_ies::text, jsonb_build_object('segmento_id', v_id, 'filtro', p_filtro));
  return jsonb_build_object('id', v_id);
end $$;

-- Prévia: total, quantos podem receber por canal (consentimento, descadastro, contato válido) e amostra mascarada.
create or replace function public.rpc_previa_segmento(p_ies bigint, p_filtro jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform privado.autorizar(p_ies, 'marketing.gerir');
  perform privado.validar_filtro(p_filtro);
  return (select jsonb_build_object('total', count(*),
      'aptos_email', count(*) filter (where privado.bloqueio_canal(s.oportunidade_id, 'email') is null),
      'aptos_whatsapp', count(*) filter (where privado.bloqueio_canal(s.oportunidade_id, 'whatsapp') is null),
      'amostra', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (select split_part(p.nome, ' ', 1) || ' · ' || c.nome || ' · ' || o.etapa x
                    from privado.segmento_ops(p_ies, p_filtro) z join public.oportunidades o on o.id = z.oportunidade_id
                    join public.pessoas p on p.id = o.pessoa_id join public.cursos c on c.id = o.curso_id limit 5) a))
    from privado.segmento_ops(p_ies, p_filtro) s);
end $$;

-- ---------------------------------------------------------------- caixa de saída
create or replace function privado.bloqueio_canal(p_op bigint, p_canal text) returns text
language sql stable security definer set search_path = '' as $$
  select case when p.anonimizada_em is not null then 'Titular anonimizado'
              when p.base_legal not in ('consentimento','legitimo_interesse') and o.etapa in ('perdido','cancelado') then 'Base legal não permite contato após o encerramento'
              when p_canal = 'email' and (p.optout_email or p.email is null) then 'Opt-out ou sem e-mail'
              when p_canal = 'email' and p.email_invalido_em is not null then 'E-mail devolvido (inválido)'
              when p_canal = 'whatsapp' and (p.optout_whatsapp or p.telefone is null) then 'Opt-out ou sem telefone'
              when p_canal = 'whatsapp' and p.whatsapp_invalido_em is not null then 'WhatsApp inválido'
              when p_canal = 'sms' and (p.optout_telefone or p.telefone is null) then 'Opt-out ou sem telefone' end
    from public.oportunidades o join public.pessoas p on p.id = o.pessoa_id where o.id = p_op;
$$;

create or replace function privado.render(p_corpo text, p_op bigint) returns text
language sql stable security definer set search_path = '' as $$
  select replace(replace(replace(replace(p_corpo, '{{nome}}', split_part(p.nome, ' ', 1)), '{{curso}}', c.nome || ' · ' || c.turno), '{{instituicao}}', i.nome),
                 '{{primeiro_nome}}', split_part(p.nome, ' ', 1))
    from public.oportunidades o join public.pessoas p on p.id = o.pessoa_id join public.cursos c on c.id = o.curso_id join public.ies i on i.id = o.ies_id where o.id = p_op;
$$;

-- Coloca uma mensagem na caixa de saída: bloqueada (descadastro, base legal, contato inválido), simulada ou pendente (integrador).
create or replace function privado.enfileirar(p_op bigint, p_canal text, p_assunto text, p_corpo text, p_origem text,
                                              p_disparo bigint default null, p_fluxo bigint default null, p_modelo bigint default null) returns text
language plpgsql security definer set search_path = '' as $$
declare bloq text := privado.bloqueio_canal(p_op, p_canal); v_status text; v_modo text;
begin
  select i.envio_modo into v_modo from public.oportunidades o join public.ies i on i.id = o.ies_id where o.id = p_op;
  v_status := case when bloq is not null then 'bloqueada' when v_modo = 'integrador' then 'pendente' else 'simulada' end;
  insert into public.mensagens(ies_id, oportunidade_id, modelo_id, canal, destino_mascarado, assunto, corpo, status, motivo, origem, disparo_id, fluxo_id)
  select o.ies_id, o.id, p_modelo, p_canal, case when p_canal = 'email' then privado.mascarar_email(p.email) else privado.mascarar_tel(p.telefone) end,
         case when p_assunto is null then null else privado.render(p_assunto, o.id) end, privado.render(p_corpo, o.id), v_status,
         coalesce(bloq, case when v_status = 'simulada' then 'Modo simulação: envio externo desligado' end), p_origem, p_disparo, p_fluxo
    from public.oportunidades o join public.pessoas p on p.id = o.pessoa_id where o.id = p_op
  on conflict do nothing;
  return v_status;
end $$;

-- Régua (migração 21/31) passa a usar a caixa de saída: pendente quando a instituição usa integrador.
create or replace function privado.auto_regua(p_ies bigint) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare m public.modelos_mensagem; o record; st text; n_sim int := 0; n_fila int := 0; n_bloq int := 0;
begin
  for m in select * from public.modelos_mensagem where ies_id = p_ies and ativo and gatilho <> 'manual' loop
    for o in select x.id from public.oportunidades x where x.ies_id = p_ies
               and ((m.gatilho like 'etapa_%' and x.etapa = substr(m.gatilho, 7))
                 or (m.gatilho = 'documento_pendente' and x.etapa in ('pre_matricula','matricula_comercial') and not privado.checklist_completo(x.id))
                 or (m.gatilho = 'evento_inscrito' and exists (select 1 from public.inscricoes_evento i join public.eventos e on e.id = i.evento_id
                                                                where i.oportunidade_id = x.id and i.status = 'inscrito' and e.inicio > now())))
               and not exists (select 1 from public.mensagens g where g.oportunidade_id = x.id and g.modelo_id = m.id) limit 500 loop
      st := privado.enfileirar(o.id, m.canal, m.assunto, m.corpo, 'regua', null, null, m.id);
      if st = 'bloqueada' then n_bloq := n_bloq + 1; elsif st = 'pendente' then n_fila := n_fila + 1; else n_sim := n_sim + 1; end if;
    end loop;
  end loop;
  return jsonb_build_object('simuladas', n_sim, 'na_fila', n_fila, 'bloqueadas', n_bloq);
end $$;

-- ---------------------------------------------------------------- disparos
create or replace function public.rpc_disparos(p_ies bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform privado.autorizar(p_ies, 'marketing.gerir');
  return (select coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'nome', d.nome, 'segmento_id', d.segmento_id, 'segmento', s.nome, 'canal', d.canal,
      'assunto', d.assunto, 'corpo', d.corpo, 'agendado_para', d.agendado_para, 'status', d.status, 'gerados', d.gerados, 'bloqueados', d.bloqueados,
      'criado_por', privado.nome_usuario(d.criado_por), 'aprovado_por', privado.nome_usuario(d.aprovado_por), 'gerado_em', d.gerado_em,
      'resultado', (select jsonb_object_agg(status, n) from (select m.status, count(*) n from public.mensagens m where m.disparo_id = d.id group by 1) x))
      order by d.id desc), '[]'::jsonb)
    from public.disparos d join public.segmentos s on s.id = d.segmento_id where d.ies_id = p_ies);
end $$;

create or replace function public.rpc_salvar_disparo(p_ies bigint, p_dados jsonb, p_id bigint default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_id bigint;
begin
  perform privado.autorizar(p_ies, 'marketing.gerir');
  if not exists (select 1 from public.segmentos where id = (p_dados->>'segmento_id')::bigint and ies_id = p_ies) then raise exception 'Escolha um segmento' using errcode = '22023'; end if;
  if p_dados->>'canal' not in ('email','whatsapp') then raise exception 'Canal: e-mail ou WhatsApp' using errcode = '22023'; end if;
  if p_dados->>'canal' = 'email' and length(coalesce(trim(p_dados->>'assunto'), '')) < 3 then raise exception 'E-mail precisa de assunto' using errcode = '22023'; end if;
  if p_id is null then
    insert into public.disparos(ies_id, nome, segmento_id, canal, assunto, corpo, criado_por)
    values (p_ies, trim(p_dados->>'nome'), (p_dados->>'segmento_id')::bigint, p_dados->>'canal', nullif(trim(p_dados->>'assunto'), ''), trim(p_dados->>'corpo'), (select auth.uid()))
    returning id into v_id;
  else
    update public.disparos set nome = trim(p_dados->>'nome'), segmento_id = (p_dados->>'segmento_id')::bigint, canal = p_dados->>'canal',
      assunto = nullif(trim(p_dados->>'assunto'), ''), corpo = trim(p_dados->>'corpo'), atualizado_em = now()
     where id = p_id and ies_id = p_ies and status = 'rascunho' returning id into v_id;
    if v_id is null then raise exception 'Só rascunhos podem ser editados' using errcode = '22023'; end if;
  end if;
  perform privado.auditar(p_ies, 'disparo.salvar', 'ies', p_ies::text, jsonb_build_object('disparo_id', v_id));
  return jsonb_build_object('id', v_id);
end $$;

-- Agendar (gestor): a automação gera as mensagens na hora marcada. Cancelar só antes de gerar.
create or replace function public.rpc_agendar_disparo(p_id bigint, p_quando timestamptz)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.disparos;
begin
  select * into d from public.disparos where id = p_id for update;
  if not found then perform privado.erro_http(404, 'P0002', 'Disparo não encontrado'); end if;
  perform privado.autorizar(d.ies_id, 'marketing.aprovar');
  if d.status not in ('rascunho','agendado') then raise exception 'Disparo já gerado ou cancelado' using errcode = '22023'; end if;
  if p_quando is null or p_quando < now() - interval '5 minutes' or p_quando > now() + interval '180 days' then raise exception 'Data do disparo: de agora até 180 dias' using errcode = '22023'; end if;
  update public.disparos set status = 'agendado', agendado_para = p_quando, aprovado_por = (select auth.uid()), atualizado_em = now() where id = p_id;
  perform privado.auditar(d.ies_id, 'disparo.agendar', 'ies', d.ies_id::text, jsonb_build_object('disparo_id', p_id, 'quando', p_quando));
  return jsonb_build_object('id', p_id, 'status', 'agendado');
end $$;

create or replace function public.rpc_cancelar_disparo(p_id bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d public.disparos;
begin
  select * into d from public.disparos where id = p_id for update;
  if not found then perform privado.erro_http(404, 'P0002', 'Disparo não encontrado'); end if;
  perform privado.autorizar(d.ies_id, 'marketing.gerir');
  if d.status not in ('rascunho','agendado') then raise exception 'Disparo já gerado: cancele as mensagens pendentes na caixa de saída' using errcode = '22023'; end if;
  update public.disparos set status = 'cancelado', atualizado_em = now() where id = p_id;
  perform privado.auditar(d.ies_id, 'disparo.cancelar', 'ies', d.ies_id::text, jsonb_build_object('disparo_id', p_id));
  return jsonb_build_object('id', p_id, 'status', 'cancelado');
end $$;

create or replace function privado.auto_disparos(p_ies bigint) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare d public.disparos; s public.segmentos; x record; st text; n int; b int; tot_d int := 0; tot_m int := 0;
begin
  for d in select * from public.disparos where ies_id = p_ies and status = 'agendado' and agendado_para <= now() for update skip locked loop
    select * into s from public.segmentos where id = d.segmento_id;
    n := 0; b := 0;
    for x in select * from privado.segmento_ops(p_ies, s.filtro) loop
      st := privado.enfileirar(x.oportunidade_id, d.canal, d.assunto, d.corpo, 'disparo', d.id, null);
      if st = 'bloqueada' then b := b + 1; else n := n + 1; end if;
    end loop;
    update public.disparos set status = 'gerado', gerados = n, bloqueados = b, gerado_em = now() where id = d.id;
    tot_d := tot_d + 1; tot_m := tot_m + n;
  end loop;
  return jsonb_build_object('disparos', tot_d, 'mensagens', tot_m);
end $$;

-- ---------------------------------------------------------------- fluxos de nutrição
create or replace function privado.validar_passos(p jsonb) returns jsonb
language plpgsql immutable set search_path = '' as $$
declare x jsonb; ult int := -1; out jsonb := '[]'::jsonb;
begin
  if p is null or jsonb_typeof(p) <> 'array' or jsonb_array_length(p) not between 1 and 12 then raise exception 'Fluxo: 1 a 12 passos' using errcode = '22023'; end if;
  for x in select * from jsonb_array_elements(p) loop
    if (x->>'dia')::int is null or (x->>'dia')::int not between 0 and 365 or (x->>'dia')::int <= ult then
      raise exception 'Dias dos passos: de 0 a 365, em ordem crescente' using errcode = '22023'; end if;
    if x->>'canal' not in ('email','whatsapp') then raise exception 'Canal do passo: e-mail ou WhatsApp' using errcode = '22023'; end if;
    if length(coalesce(trim(x->>'corpo'), '')) not between 10 and 4000 then raise exception 'Texto do passo: 10 a 4000 caracteres' using errcode = '22023'; end if;
    if x->>'canal' = 'email' and length(coalesce(trim(x->>'assunto'), '')) < 3 then raise exception 'Passo por e-mail precisa de assunto' using errcode = '22023'; end if;
    ult := (x->>'dia')::int;
    out := out || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('dia', ult, 'canal', x->>'canal', 'assunto', nullif(left(trim(x->>'assunto'), 150), ''), 'corpo', trim(x->>'corpo'))));
  end loop;
  return out;
end $$;

create or replace function public.rpc_fluxos(p_ies bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform privado.autorizar(p_ies, 'marketing.gerir');
  return (select coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'nome', f.nome, 'segmento_id', f.segmento_id, 'segmento', s.nome, 'passos', f.passos,
      'ativo', f.ativo, 'ativado_por', privado.nome_usuario(f.ativado_por), 'atualizado_em', f.atualizado_em,
      'inscricoes', (select jsonb_object_agg(status, n) from (select i.status, count(*) n from public.fluxo_inscricoes i where i.fluxo_id = f.id group by 1) x),
      'mensagens', (select jsonb_object_agg(status, n) from (select m.status, count(*) n from public.mensagens m where m.fluxo_id = f.id group by 1) y))
      order by f.nome), '[]'::jsonb)
    from public.fluxos_nutricao f join public.segmentos s on s.id = f.segmento_id where f.ies_id = p_ies);
end $$;

create or replace function public.rpc_salvar_fluxo(p_ies bigint, p_dados jsonb, p_id bigint default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_id bigint; v_passos jsonb := privado.validar_passos(p_dados->'passos');
begin
  perform privado.autorizar(p_ies, 'marketing.gerir');
  if not exists (select 1 from public.segmentos where id = (p_dados->>'segmento_id')::bigint and ies_id = p_ies) then raise exception 'Escolha um segmento' using errcode = '22023'; end if;
  if p_id is null then
    insert into public.fluxos_nutricao(ies_id, nome, segmento_id, passos, criado_por) values (p_ies, trim(p_dados->>'nome'), (p_dados->>'segmento_id')::bigint, v_passos, (select auth.uid()))
    returning id into v_id;
  else
    update public.fluxos_nutricao set nome = trim(p_dados->>'nome'), segmento_id = (p_dados->>'segmento_id')::bigint, passos = v_passos, atualizado_em = now()
     where id = p_id and ies_id = p_ies and not ativo returning id into v_id;
    if v_id is null then raise exception 'Desative o fluxo antes de editar' using errcode = '22023'; end if;
  end if;
  perform privado.auditar(p_ies, 'fluxo.salvar', 'ies', p_ies::text, jsonb_build_object('fluxo_id', v_id, 'passos', jsonb_array_length(v_passos)));
  return jsonb_build_object('id', v_id);
end $$;

create or replace function public.rpc_ativar_fluxo(p_id bigint, p_ativo boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare f public.fluxos_nutricao;
begin
  select * into f from public.fluxos_nutricao where id = p_id for update;
  if not found then perform privado.erro_http(404, 'P0002', 'Fluxo não encontrado'); end if;
  perform privado.autorizar(f.ies_id, 'marketing.aprovar');
  update public.fluxos_nutricao set ativo = p_ativo, ativado_por = case when p_ativo then (select auth.uid()) else ativado_por end, atualizado_em = now() where id = p_id;
  if not p_ativo then
    update public.fluxo_inscricoes set status = 'interrompida', motivo = 'fluxo desativado', atualizado_em = now() where fluxo_id = p_id and status = 'ativa';
  end if;
  perform privado.auditar(f.ies_id, 'fluxo.ativar', 'ies', f.ies_id::text, jsonb_build_object('fluxo_id', p_id, 'ativo', p_ativo));
  return jsonb_build_object('id', p_id, 'ativo', p_ativo);
end $$;

-- Inscreve quem entrou no segmento; envia o passo devido; para com resposta, avanço de etapa ou descadastro em todos os canais.
create or replace function privado.auto_nutricao(p_ies bigint) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare f public.fluxos_nutricao; s public.segmentos; i record; v_passo jsonb; n_ins int := 0; n_msg int := 0; n_par int := 0; n_fim int := 0; v_motivo text;
begin
  for f in select * from public.fluxos_nutricao where ies_id = p_ies and ativo loop
    select * into s from public.segmentos where id = f.segmento_id;
    insert into public.fluxo_inscricoes(fluxo_id, oportunidade_id, ies_id)
    select f.id, z.oportunidade_id, p_ies from privado.segmento_ops(p_ies, s.filtro) z
     where z.oportunidade_id in (select id from public.oportunidades where etapa in ('novo','contato','inscrito','perdido'))
    on conflict do nothing;
    get diagnostics n_ins = row_count;
    for i in select fi.*, o.etapa, o.pessoa_id from public.fluxo_inscricoes fi join public.oportunidades o on o.id = fi.oportunidade_id
              where fi.fluxo_id = f.id and fi.status = 'ativa' limit 2000 loop
      v_motivo := case
        when exists (select 1 from public.interacoes x where x.oportunidade_id = i.oportunidade_id and x.direcao = 'entrada' and x.em > i.inicio_em) then 'candidato respondeu'
        when i.etapa in ('pre_matricula','matricula_comercial','confirmado','cancelado') then 'avançou para ' || i.etapa
        when exists (select 1 from public.pessoas p where p.id = i.pessoa_id and (p.anonimizada_em is not null or (p.optout_email and p.optout_whatsapp))) then 'descadastro'
        when exists (select 1 from public.oportunidades o where o.id = i.oportunidade_id and o.humano_solicitado_em is not null) then 'atendimento humano' end;
      if v_motivo is not null then
        update public.fluxo_inscricoes set status = 'interrompida', motivo = v_motivo, atualizado_em = now() where fluxo_id = f.id and oportunidade_id = i.oportunidade_id;
        n_par := n_par + 1; continue;
      end if;
      if i.passo >= jsonb_array_length(f.passos) then
        update public.fluxo_inscricoes set status = 'concluida', atualizado_em = now() where fluxo_id = f.id and oportunidade_id = i.oportunidade_id;
        n_fim := n_fim + 1; continue;
      end if;
      v_passo := f.passos->i.passo;
      if i.inicio_em + make_interval(days => (v_passo->>'dia')::int) <= now() then
        perform privado.enfileirar(i.oportunidade_id, v_passo->>'canal', v_passo->>'assunto', v_passo->>'corpo', 'fluxo', null, f.id);
        update public.fluxo_inscricoes set passo = passo + 1, atualizado_em = now() where fluxo_id = f.id and oportunidade_id = i.oportunidade_id;
        n_msg := n_msg + 1;
      end if;
    end loop;
  end loop;
  return jsonb_build_object('inscritos', n_ins, 'mensagens', n_msg, 'interrompidos', n_par, 'concluidos', n_fim);
end $$;

-- ---------------------------------------------------------------- automações: novas regras
create or replace function privado.automacoes_padrao(p_ies bigint) returns void
language sql security definer set search_path = '' as $$
  insert into public.automacoes(ies_id, codigo, ativa, parametros) values
    (p_ies, 'ciclo_maim', true, '{}'), (p_ies, 'regua', true, '{}'), (p_ies, 'expirar_propostas', true, '{}'),
    (p_ies, 'rematricula', true, '{}'), (p_ies, 'escalonar_casos', true, '{"horas_vencido": 24}'),
    (p_ies, 'casos_financeiros', true, '{"dias_atraso": 30}'), (p_ies, 'bloqueio_inadimplentes', false, '{"dias_atraso": 60}'),
    (p_ies, 'limpeza_tecnica', true, '{}'), (p_ies, 'disparos', true, '{}'), (p_ies, 'nutricao', true, '{}')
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
          when 'nutricao' then privado.auto_nutricao(i.id) end;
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

-- ---------------------------------------------------------------- configuração de envio e caixa de saída (tela)
create or replace function public.rpc_envios(p_ies bigint, p_status text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare i public.ies;
begin
  perform privado.autorizar(p_ies, 'marketing.gerir');
  select * into i from public.ies where id = p_ies;
  return jsonb_build_object('envio_modo', i.envio_modo, 'janela_envio', i.janela_envio, 'compartilhar_conversoes', i.compartilhar_conversoes,
    'contagem', (select coalesce(jsonb_object_agg(status, n), '{}'::jsonb) from (select status, count(*) n from public.mensagens where ies_id = p_ies and criado_em > now() - interval '30 days' group by 1) x),
    'descadastros_30d', (select count(*) from public.auditoria where ies_id = p_ies and acao in ('titular.optout','portal.optout','descadastro.link') and em > now() - interval '30 days'),
    'mensagens', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'canal', m.canal, 'destino', m.destino_mascarado, 'assunto', m.assunto,
        'corpo', left(m.corpo, 300), 'status', m.status, 'motivo', m.motivo, 'origem', m.origem, 'criado_em', m.criado_em, 'enviada_em', m.enviada_em, 'erro', m.erro)
        order by m.id desc), '[]'::jsonb)
      from (select * from public.mensagens where ies_id = p_ies and (p_status is null or status = p_status) order by id desc limit 100) m));
end $$;

create or replace function public.rpc_configurar_envios(p_ies bigint, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare j jsonb := p_dados->'janela_envio';
begin
  perform privado.autorizar(p_ies, 'marketing.aprovar');
  if p_dados ? 'envio_modo' and p_dados->>'envio_modo' not in ('simulacao','integrador') then raise exception 'Modo de envio inválido' using errcode = '22023'; end if;
  if j is not null and (coalesce(j->>'inicio', '') !~ '^([01]\d|2[0-3]):[0-5]\d$' or coalesce(j->>'fim', '') !~ '^([01]\d|2[0-3]):[0-5]\d$'
     or (j->>'inicio') >= (j->>'fim') or jsonb_typeof(j->'dias') <> 'array'
     or exists (select 1 from jsonb_array_elements_text(j->'dias') d where d !~ '^[0-6]$')) then
    raise exception 'Janela: início e fim em HH:MM (início antes do fim) e dias de 0 (domingo) a 6 (sábado)' using errcode = '22023'; end if;
  update public.ies set envio_modo = coalesce(p_dados->>'envio_modo', envio_modo),
    janela_envio = coalesce(case when j is null then null else jsonb_build_object('inicio', j->>'inicio', 'fim', j->>'fim', 'dias', j->'dias') end, janela_envio),
    compartilhar_conversoes = coalesce((p_dados->>'compartilhar_conversoes')::boolean, compartilhar_conversoes)
   where id = p_ies;
  perform privado.auditar(p_ies, 'envios.configurar', 'ies', p_ies::text, p_dados);
  return (select jsonb_build_object('envio_modo', envio_modo, 'janela_envio', janela_envio, 'compartilhar_conversoes', compartilhar_conversoes) from public.ies where id = p_ies);
end $$;

-- Cancelar mensagens ainda não enviadas (pendentes) de uma origem: disparo, fluxo ou todas.
create or replace function public.rpc_cancelar_pendentes(p_ies bigint, p_disparo bigint default null, p_fluxo bigint default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  perform privado.autorizar(p_ies, 'marketing.aprovar');
  update public.mensagens set status = 'bloqueada', motivo = 'Cancelada pela instituição antes do envio'
   where ies_id = p_ies and status = 'pendente' and (p_disparo is null or disparo_id = p_disparo) and (p_fluxo is null or fluxo_id = p_fluxo);
  get diagnostics n = row_count;
  perform privado.auditar(p_ies, 'envios.cancelar', 'ies', p_ies::text, jsonb_build_object('disparo_id', p_disparo, 'fluxo_id', p_fluxo, 'canceladas', n));
  return jsonb_build_object('canceladas', n);
end $$;

-- ---------------------------------------------------------------- API de envio (escopo "envio")
create or replace function privado.na_janela(p_ies bigint) returns boolean
language sql stable security definer set search_path = '' as $$
  select extract(dow from (now() at time zone 'America/Sao_Paulo'))::text in (select jsonb_array_elements_text(i.janela_envio->'dias'))
     and to_char(now() at time zone 'America/Sao_Paulo', 'HH24:MI') >= i.janela_envio->>'inicio'
     and to_char(now() at time zone 'America/Sao_Paulo', 'HH24:MI') < i.janela_envio->>'fim'
    from public.ies i where i.id = p_ies
$$;

-- Retira um lote da caixa de saída: devolve destino real, assunto, texto e o link de descadastro de cada mensagem.
create or replace function public.rpc_api_saida(p_chave text, p_canal text default null, p_limite int default 50)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ies bigint := privado.api_ies(p_chave, 'envio', 'saida'); m record; bloq text; t text; itens jsonb := '[]'::jsonb; p public.pessoas;
begin
  if (select envio_modo from public.ies where id = v_ies) <> 'integrador' then
    return jsonb_build_object('itens', itens, 'motivo', 'Instituição em modo simulação: nada a enviar');
  end if;
  if not privado.na_janela(v_ies) then return jsonb_build_object('itens', itens, 'motivo', 'Fora da janela de envio da instituição'); end if;
  for m in select * from public.mensagens where id in (
             select id from public.mensagens where ies_id = v_ies and (p_canal is null or canal = p_canal)
                and (status = 'pendente' or (status = 'reservada' and reservada_em < now() - interval '30 minutes' and tentativas < 3))
              order by id limit least(greatest(coalesce(p_limite, 50), 1), 200) for update skip locked) order by id loop
    bloq := privado.bloqueio_canal(m.oportunidade_id, m.canal);
    if bloq is not null then
      update public.mensagens set status = 'bloqueada', motivo = bloq where id = m.id;
      continue;
    end if;
    select pp.* into p from public.pessoas pp join public.oportunidades o on o.pessoa_id = pp.id where o.id = m.oportunidade_id;
    t := privado.novo_token();
    insert into public.tokens_descadastro(token_hash, pessoa_id, ies_id, canal, mensagem_id) values (privado.hash_token(t), p.id, v_ies, m.canal, m.id);
    update public.mensagens set status = 'reservada', reservada_em = now(), tentativas = tentativas + 1 where id = m.id;
    itens := itens || jsonb_build_array(jsonb_build_object('id', m.id, 'canal', m.canal, 'origem', m.origem,
      'para', case when m.canal = 'email' then p.email else case when length(p.telefone) in (10, 11) then '55' || p.telefone else p.telefone end end,
      'nome', split_part(p.nome, ' ', 1), 'assunto', m.assunto, 'corpo', replace(m.corpo, '{{descadastro}}', '/descadastro#' || t),
      'caminho_descadastro', '/descadastro#' || t));
  end loop;
  return jsonb_build_object('itens', itens, 'quantidade', jsonb_array_length(itens));
end $$;

-- Resultado do envio e eventos do provedor: enviada, falhou, devolvida (contato inválido), entregue, aberta, clicada, descadastro.
create or replace function public.rpc_api_saida_resultado(p_chave text, p_itens jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ies bigint := privado.api_ies(p_chave, 'envio', 'saida_resultado'); x jsonb; m public.mensagens; ok int := 0; ign int := 0; v text;
begin
  if p_itens is null or jsonb_typeof(p_itens) <> 'array' or jsonb_array_length(p_itens) > 500 then raise exception 'Itens: lista com até 500' using errcode = '22023'; end if;
  for x in select * from jsonb_array_elements(p_itens) loop
    select * into m from public.mensagens where id = (x->>'id')::bigint and ies_id = v_ies for update;
    if not found then ign := ign + 1; continue; end if;
    v := coalesce(x->>'status', x->>'evento');
    if v = 'enviada' and m.status = 'reservada' then
      update public.mensagens set status = 'enviada', enviada_em = now(), id_externo = left(x->>'id_externo', 120), erro = null where id = m.id;
    elsif v = 'falhou' and m.status = 'reservada' then
      update public.mensagens set status = case when m.tentativas >= 3 then 'falhou' else 'pendente' end, erro = left(coalesce(x->>'erro', 'falha sem detalhe'), 300) where id = m.id;
    elsif v = 'devolvida' then
      update public.mensagens set status = 'devolvida', erro = left(x->>'erro', 300) where id = m.id;
      update public.pessoas set email_invalido_em = case when m.canal = 'email' then now() else email_invalido_em end,
                                whatsapp_invalido_em = case when m.canal = 'whatsapp' then now() else whatsapp_invalido_em end
       where id = (select pessoa_id from public.oportunidades where id = m.oportunidade_id);
      insert into public.mensagens_eventos(mensagem_id, tipo) values (m.id, 'devolvida');
    elsif v in ('entregue','aberta','clicada') then
      insert into public.mensagens_eventos(mensagem_id, tipo) values (m.id, v);
    elsif v = 'descadastro' then
      insert into public.mensagens_eventos(mensagem_id, tipo) values (m.id, 'descadastro');
      update public.pessoas set optout_email = optout_email or m.canal = 'email', optout_whatsapp = optout_whatsapp or m.canal = 'whatsapp'
       where id = (select pessoa_id from public.oportunidades where id = m.oportunidade_id);
      perform privado.auditar(v_ies, 'titular.optout', 'oportunidade', m.oportunidade_id::text, jsonb_build_object('canais', jsonb_build_array(m.canal), 'por', 'provedor'));
    else ign := ign + 1; continue;
    end if;
    ok := ok + 1;
  end loop;
  return jsonb_build_object('registrados', ok, 'ignorados', ign);
end $$;

-- ---------------------------------------------------------------- descadastro por link
create or replace function public.rpc_publico_descadastro(p_token text, p_confirmar boolean default false, p_todos boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare k public.tokens_descadastro; p public.pessoas;
begin
  if p_token is null or length(p_token) <> 64 then perform privado.erro_http(404, 'P0002', 'Link inválido ou expirado'); end if;
  select * into k from public.tokens_descadastro where token_hash = privado.hash_token(p_token) for update;
  if not found or k.criado_em < now() - interval '180 days' then perform privado.erro_http(404, 'P0002', 'Link inválido ou expirado'); end if;
  select * into p from public.pessoas where id = k.pessoa_id;
  if p_confirmar then
    update public.pessoas set optout_email = optout_email or k.canal = 'email' or p_todos, optout_whatsapp = optout_whatsapp or k.canal = 'whatsapp' or p_todos,
      optout_telefone = optout_telefone or p_todos where id = p.id returning * into p;
    update public.tokens_descadastro set usado_em = coalesce(usado_em, now()) where token_hash = k.token_hash;
    perform privado.auditar(k.ies_id, 'descadastro.link', 'pessoa', p.id::text, jsonb_build_object('canal', k.canal, 'todos', p_todos));
  end if;
  return jsonb_build_object('instituicao', (select nome from public.ies where id = k.ies_id), 'canal', k.canal,
    'destino', case when k.canal = 'email' then privado.mascarar_email(p.email) else privado.mascarar_tel(p.telefone) end,
    'descadastrado', case when k.canal = 'email' then p.optout_email else p.optout_whatsapp end,
    'todos', p.optout_email and p.optout_whatsapp and p.optout_telefone);
end $$;

-- ---------------------------------------------------------------- conversões para anúncios (escopo "conversoes")
create or replace function public.rpc_api_conversoes(p_chave text, p_desde timestamptz)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ies bigint := privado.api_ies(p_chave, 'conversoes', 'conversoes');
begin
  if not (select compartilhar_conversoes from public.ies where id = v_ies) then
    perform privado.erro_http(403, '42501', 'Compartilhamento de conversões desligado pela instituição'); end if;
  if p_desde is null or p_desde < now() - interval '90 days' then raise exception 'Informe "desde" dos últimos 90 dias' using errcode = '22023'; end if;
  return jsonb_build_object('ate', now(), 'conversoes', (select coalesce(jsonb_agg(jsonb_build_object('evento', e.evento, 'em', e.em, 'oportunidade_id', o.id,
      'valor_centavos', c.mensalidade_centavos, 'gclid', o.origem_lead->>'gclid', 'fbclid', o.origem_lead->>'fbclid',
      'utm_source', o.origem_lead->>'utm_source', 'utm_campaign', o.origem_lead->>'utm_campaign',
      'email_sha256', case when p.email is not null then encode(sha256(convert_to(lower(trim(p.email)), 'UTF8')), 'hex') end,
      'telefone_sha256', case when p.telefone is not null then encode(sha256(convert_to('55' || p.telefone, 'UTF8')), 'hex') end) order by e.em), '[]'::jsonb)
    from (select a.em, a.entidade_id::bigint op, case when a.acao = 'oportunidade.criar' then 'lead'
                 when a.acao = 'oportunidade.confirmar' then 'matricula' else 'pre_matricula' end evento
            from public.auditoria a where a.ies_id = v_ies and a.em > p_desde and a.entidade = 'oportunidade' and a.entidade_id ~ '^\d+$'
             and (a.acao in ('oportunidade.criar','oportunidade.confirmar') or (a.acao = 'oportunidade.etapa' and a.dados->>'para' = 'pre_matricula'))
           order by a.em limit 5000) e
    join public.oportunidades o on o.id = e.op join public.pessoas p on p.id = o.pessoa_id join public.cursos c on c.id = o.curso_id
   where p.base_legal = 'consentimento' and p.anonimizada_em is null));
end $$;

-- ---------------------------------------------------------------- importação da base do RD Station
-- Linhas: {nome, email, telefone, curso, coorte, origem, campanha, consentimento, consentimento_em, optout_email, optout_whatsapp}.
-- Opções: {curso_id (padrão), coorte (padrão), forma_ingresso, base_sem_consentimento: null | 'legitimo_interesse', justificativa}.
create or replace function public.rpc_importar_leads(p_ies bigint, p_linhas jsonb, p_opcoes jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare x jsonb; n int := 0; criados int := 0; existentes int := 0; ignorados int := 0; erros jsonb := '[]'::jsonb;
  v_nome text; v_email text; v_tel text; v_curso bigint; v_coorte text; v_cons boolean; v_base text; v_pessoa public.pessoas; v_op bigint;
  sim constant text[] := array['sim','s','true','1','x','yes','verdadeiro'];
  v_forma text := coalesce(nullif(p_opcoes->>'forma_ingresso', ''), 'vestibular'); v_sem text := nullif(p_opcoes->>'base_sem_consentimento', '');
begin
  perform privado.autorizar(p_ies, 'marketing.aprovar');
  if p_linhas is null or jsonb_typeof(p_linhas) <> 'array' or jsonb_array_length(p_linhas) > 2000 then raise exception 'Envie até 2000 linhas por vez' using errcode = '22023'; end if;
  if v_sem is not null and (v_sem <> 'legitimo_interesse' or length(coalesce(trim(p_opcoes->>'justificativa'), '')) < 20) then
    raise exception 'Para importar sem consentimento: base legítimo interesse e justificativa (mínimo 20 caracteres)' using errcode = '22023'; end if;
  for x in select * from jsonb_array_elements(p_linhas) loop
    n := n + 1;
    v_nome := trim(coalesce(x->>'nome', ''));
    v_email := nullif(lower(trim(x->>'email')), '');
    v_tel := nullif(regexp_replace(coalesce(x->>'telefone', ''), '\D', '', 'g'), '');
    if v_tel is not null and length(v_tel) in (12, 13) and v_tel like '55%' then v_tel := substr(v_tel, 3); end if;
    v_cons := lower(trim(coalesce(x->>'consentimento', ''))) = any (sim);
    v_coorte := coalesce(nullif(x->>'coorte', ''), p_opcoes->>'coorte');
    v_curso := coalesce((select c.id from public.cursos c where c.ies_id = p_ies and nullif(trim(x->>'curso'), '') is not null
                          and lower(c.nome) = lower(trim(x->>'curso')) order by c.id limit 1), nullif(p_opcoes->>'curso_id', '')::bigint);
    if length(v_nome) < 3 then erros := erros || jsonb_build_object('linha', n, 'motivo', 'nome ausente'); ignorados := ignorados + 1; continue; end if;
    if v_email is not null and v_email !~ '^[^\s@]+@[^\s@]+\.[^\s@]+$' then v_email := null; end if;
    if v_tel is not null and length(v_tel) not between 10 and 11 then v_tel := null; end if;
    if v_email is null and v_tel is null then erros := erros || jsonb_build_object('linha', n, 'motivo', 'sem e-mail ou telefone válido'); ignorados := ignorados + 1; continue; end if;
    if v_curso is null or not exists (select 1 from public.cursos where id = v_curso and ies_id = p_ies) then
      erros := erros || jsonb_build_object('linha', n, 'motivo', 'curso não encontrado'); ignorados := ignorados + 1; continue; end if;
    if v_coorte is null or v_coorte !~ '^\d{4}\.[12]$' then erros := erros || jsonb_build_object('linha', n, 'motivo', 'coorte inválida'); ignorados := ignorados + 1; continue; end if;
    v_base := case when v_cons then 'consentimento' else v_sem end;
    if v_base is null then erros := erros || jsonb_build_object('linha', n, 'motivo', 'sem consentimento registrado'); ignorados := ignorados + 1; continue; end if;
    select * into v_pessoa from public.pessoas where ies_id = p_ies and ((v_email is not null and email = v_email) or (v_tel is not null and telefone = v_tel)) limit 1;
    if found then
      if v_pessoa.anonimizada_em is not null then ignorados := ignorados + 1; continue; end if;
      update public.pessoas set optout_email = optout_email or lower(coalesce(x->>'optout_email', '')) = any (sim),
                                optout_whatsapp = optout_whatsapp or lower(coalesce(x->>'optout_whatsapp', '')) = any (sim) where id = v_pessoa.id;
    else
      insert into public.pessoas(ies_id, nome, email, telefone, base_legal, origem, optout_email, optout_whatsapp, consentimento_em)
      values (p_ies, left(v_nome, 120), v_email, v_tel, v_base, 'importação RD Station',
              lower(coalesce(x->>'optout_email', '')) = any (sim), lower(coalesce(x->>'optout_whatsapp', '')) = any (sim),
              case when v_cons then coalesce(nullif(x->>'consentimento_em', '')::timestamptz, now()) end)
      returning * into v_pessoa;
    end if;
    if exists (select 1 from public.oportunidades where pessoa_id = v_pessoa.id and curso_id = v_curso and coorte = v_coorte) then existentes := existentes + 1; continue; end if;
    insert into public.oportunidades(ies_id, curso_id, pessoa_id, forma_ingresso, coorte, responsavel_id, origem_lead)
    values (p_ies, v_curso, v_pessoa.id, v_forma, v_coorte, privado.distribuir(p_ies, v_curso),
            privado.origem_lead(jsonb_build_object('canal', coalesce(nullif(x->>'origem', ''), 'rd_station'), 'campanha', x->>'campanha', 'utm_campaign', x->>'utm_campaign')) || '{"importado": "rd_station"}'::jsonb)
    returning id into v_op;
    criados := criados + 1;
  end loop;
  perform privado.auditar(p_ies, 'importacao.leads', 'ies', p_ies::text, jsonb_build_object('linhas', n, 'criados', criados, 'existentes', existentes,
    'ignorados', ignorados, 'base_sem_consentimento', v_sem, 'justificativa', left(p_opcoes->>'justificativa', 300)));
  return jsonb_build_object('linhas', n, 'criados', criados, 'existentes', existentes, 'ignorados', ignorados, 'erros', (select coalesce(jsonb_agg(e), '[]'::jsonb) from (select e from jsonb_array_elements(erros) e limit 100) z));
end $$;

-- ---------------------------------------------------------------- relatório de marketing
create or replace function public.rpc_marketing(p_ies bigint, p_desde date, p_ate date)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform privado.autorizar(p_ies, 'marketing.gerir');
  if p_desde is null or p_ate is null or p_ate < p_desde or p_ate - p_desde > 400 then raise exception 'Período inválido (até 400 dias)' using errcode = '22023'; end if;
  return jsonb_build_object('desde', p_desde, 'ate', p_ate,
    'paginas', (select coalesce(jsonb_agg(x order by (x->>'visitas')::int desc), '[]'::jsonb) from (
      select jsonb_build_object('slug', g.slug, 'titulo', g.titulo,
        'visitas', (select coalesce(sum(v.visitas), 0) from public.visitas_pagina v where v.pagina_id = g.id and v.dia between p_desde and p_ate),
        'leads', (select count(*) from public.oportunidades o where o.ies_id = p_ies and o.origem_lead->>'pagina' = g.slug and o.criado_em::date between p_desde and p_ate)) x
      from public.paginas_captacao g where g.ies_id = p_ies) z),
    'origens', (select coalesce(jsonb_agg(jsonb_build_object('canal', canal, 'leads', leads, 'pre_matriculas', pre, 'efetivadas', efet) order by leads desc), '[]'::jsonb) from (
      select coalesce(o.origem_lead->>'canal', 'sem origem') canal, count(*) leads,
             count(*) filter (where o.etapa in ('pre_matricula','matricula_comercial','confirmado')) pre, count(*) filter (where o.etapa = 'confirmado') efet
        from public.oportunidades o where o.ies_id = p_ies and o.criado_em::date between p_desde and p_ate group by 1) y),
    'campanhas', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'nome', c.nome, 'codigo', c.codigo, 'canal', c.canal, 'leads', w.leads, 'efetivadas', w.efet,
        'custo_centavos', w.custo, 'custo_por_lead', case when w.leads > 0 then round(w.custo::numeric / w.leads) end,
        'custo_por_matricula', case when w.efet > 0 then round(w.custo::numeric / w.efet) end) order by w.leads desc), '[]'::jsonb)
      from public.campanhas c cross join lateral (select
          (select count(*) from public.oportunidades o where o.campanha_id = c.id and o.criado_em::date between p_desde and p_ate) leads,
          (select count(*) from public.oportunidades o where o.campanha_id = c.id and o.etapa = 'confirmado' and o.criado_em::date between p_desde and p_ate) efet,
          (select coalesce(sum(k.valor_centavos), 0) from public.custos_campanha k where k.campanha_id = c.id and k.estornado_em is null and k.data between p_desde and p_ate) custo) w
      where c.ies_id = p_ies and (w.leads > 0 or w.custo > 0)),
    'envios', (select coalesce(jsonb_object_agg(canal || ':' || status, n), '{}'::jsonb) from (select canal, status, count(*) n from public.mensagens
                 where ies_id = p_ies and criado_em::date between p_desde and p_ate group by 1, 2) e),
    'eventos', (select coalesce(jsonb_object_agg(tipo, n), '{}'::jsonb) from (select ev.tipo, count(*) n from public.mensagens_eventos ev join public.mensagens m on m.id = ev.mensagem_id
                 where m.ies_id = p_ies and ev.em::date between p_desde and p_ate group by 1) f),
    'descadastros', (select count(*) from public.auditoria where ies_id = p_ies and acao in ('titular.optout','portal.optout','descadastro.link') and em::date between p_desde and p_ate));
end $$;

-- ---------------------------------------------------------------- inscrição pública grava a origem (UTM, gclid, fbclid, página)
create or replace function public.rpc_publico_inscrever(p_slug text, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare f public.formularios; v_origem text := privado.origem_hash(); v_email text := nullif(lower(trim(p_dados->>'email')), '');
  v_tel text := nullif(regexp_replace(coalesce(p_dados->>'telefone', ''), '\D', '', 'g'), ''); v_curso bigint := nullif(p_dados->>'curso_id', '')::bigint;
  v_nome text := trim(coalesce(p_dados->>'nome', '')); v_pessoa public.pessoas; v_op public.oportunidades; v_resp uuid; v_canal text; v_sla int;
  v_ehash text; v_token text; v_ol jsonb := privado.origem_lead(coalesce(p_dados->'origem', '{}'::jsonb)); neutra constant jsonb := jsonb_build_object('status', 'recebida', 'mensagem', 'Inscrição recebida. A equipe da instituição entrará em contato.');
begin
  select * into f from public.formularios where slug = lower(p_slug) and ativo;
  if not found or not exists (select 1 from public.ies where id = f.ies_id and status = 'ativa') then perform privado.erro_http(404, 'P0002', 'Formulário não encontrado'); end if;
  v_ehash := case when v_email is null then null else encode(sha256(convert_to(v_email, 'UTF8')), 'hex') end;
  -- campo-isca preenchido: robô. Resposta neutra, nada é criado.
  if coalesce(p_dados->>'site', '') <> '' then
    insert into public.inscricoes_publicas(formulario_id, ies_id, origem_hash, resultado) values (f.id, f.ies_id, v_origem, 'isca');
    return neutra;
  end if;
  if coalesce((p_dados->>'tempo_ms')::bigint, 0) < 3000 then
    insert into public.inscricoes_publicas(formulario_id, ies_id, origem_hash, resultado) values (f.id, f.ies_id, v_origem, 'rapida');
    raise exception 'Preenchimento muito rápido. Revise os dados e envie novamente.' using errcode = '22023';
  end if;
  if (select count(*) from public.inscricoes_publicas where origem_hash = v_origem and criado_em > now() - interval '10 minutes') >= 5
     or (select count(*) from public.inscricoes_publicas where formulario_id = f.id and criado_em > now() - interval '1 hour') >= 300
     or (v_ehash is not null and (select count(*) from public.inscricoes_publicas where email_hash = v_ehash and criado_em > now() - interval '1 day') >= 3) then
    insert into public.inscricoes_publicas(formulario_id, ies_id, origem_hash, email_hash, resultado) values (f.id, f.ies_id, v_origem, v_ehash, 'limite');
    perform privado.erro_http(429, '54000', 'Muitas tentativas. Aguarde alguns minutos.');
  end if;
  if coalesce((p_dados->>'aceite')::boolean, false) is not true or coalesce((p_dados->>'versao_consentimento')::int, -1) <> f.versao_consentimento then
    raise exception 'É preciso aceitar o termo de consentimento vigente' using errcode = '22023';
  end if;
  if length(v_nome) not between 3 and 120 then raise exception 'Informe seu nome completo' using errcode = '22023'; end if;
  if v_email is null or v_email !~ '^[^\s@]+@[^\s@]+\.[^\s@]+$' then raise exception 'Informe um e-mail válido' using errcode = '22023'; end if;
  if v_tel is not null and length(v_tel) not between 10 and 13 then raise exception 'Telefone inválido' using errcode = '22023'; end if;
  if v_curso is null or not (v_curso = any (f.cursos)) then raise exception 'Escolha um dos cursos do formulário' using errcode = '22023'; end if;

  select * into v_pessoa from public.pessoas where ies_id = f.ies_id and ((email is not null and email = v_email) or (v_tel is not null and telefone = v_tel)) limit 1 for update;
  if found then
    -- Pessoa já cadastrada: registra novo consentimento só se ela não tiver opt-out; não emite link (evita acesso por terceiros).
    update public.pessoas set consentimento_versao = f.versao_consentimento, consentimento_em = now(), consentimento_hash = encode(sha256(convert_to(f.texto_consentimento, 'UTF8')), 'hex')
     where id = v_pessoa.id and anonimizada_em is null;
    select * into v_op from public.oportunidades where pessoa_id = v_pessoa.id and curso_id = v_curso and coorte = f.coorte;
    if found then
      insert into public.inscricoes_publicas(formulario_id, ies_id, origem_hash, email_hash, resultado, oportunidade_id) values (f.id, f.ies_id, v_origem, v_ehash, 'duplicada', v_op.id);
      perform privado.inscrever_em_evento(f.evento_id, v_pessoa.id, v_op.id);
      return neutra;
    end if;
  else
    insert into public.pessoas(ies_id, nome, email, telefone, base_legal, origem, consentimento_versao, consentimento_em, consentimento_hash)
    values (f.ies_id, v_nome, v_email, v_tel, 'consentimento', 'formulário: ' || f.titulo, f.versao_consentimento, now(),
            encode(sha256(convert_to(f.texto_consentimento, 'UTF8')), 'hex')) returning * into v_pessoa;
    v_token := privado.emitir_acesso(v_pessoa.id, null);
  end if;
  v_resp := privado.distribuir(f.ies_id, v_curso);
  insert into public.oportunidades(ies_id, curso_id, pessoa_id, forma_ingresso, coorte, responsavel_id, campanha_id, origem_lead)
  values (f.ies_id, v_curso, v_pessoa.id, f.forma_ingresso, f.coorte, v_resp, f.campanha_id, v_ol) returning * into v_op;
  v_canal := case when not v_pessoa.optout_whatsapp and v_pessoa.telefone is not null then 'whatsapp'
                  when not v_pessoa.optout_email and v_pessoa.email is not null then 'email'
                  when not v_pessoa.optout_telefone and v_pessoa.telefone is not null then 'telefone' end;
  if v_canal is not null then
    select sla_horas into v_sla from public.ies where id = f.ies_id;
    insert into public.tarefas(ies_id, oportunidade_id, tipo, canal, responsavel_id, vence_em) values (f.ies_id, v_op.id, 'primeiro_contato', v_canal, v_resp, now() + make_interval(hours => v_sla));
  end if;
  perform privado.auditar(f.ies_id, 'oportunidade.criar', 'oportunidade', v_op.id::text,
    jsonb_build_object('curso_id', v_curso, 'forma_ingresso', f.forma_ingresso, 'coorte', f.coorte, 'origem', 'formulário público', 'formulario_id', f.id,
                       'campanha_id', f.campanha_id, 'consentimento_versao', f.versao_consentimento, 'responsavel_id', v_resp));
  insert into public.inscricoes_publicas(formulario_id, ies_id, origem_hash, email_hash, resultado, oportunidade_id) values (f.id, f.ies_id, v_origem, v_ehash, 'criada', v_op.id);
  perform privado.inscrever_em_evento(f.evento_id, v_pessoa.id, v_op.id);
  return neutra || case when v_token is not null then jsonb_build_object('portal', v_token) else '{}'::jsonb end;
end $$;

-- ---------------------------------------------------------------- chaves com os escopos de envio e de conversões
create or replace function public.rpc_criar_chave_integracao(p_ies bigint, p_nome text, p_escopos text[])
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v text := 'm360_' || privado.novo_token(); v_id bigint;
begin
  perform privado.autorizar(p_ies, 'agente.configurar');
  if length(coalesce(trim(p_nome), '')) not between 3 and 80 then raise exception 'Dê um nome à chave (3 a 80 caracteres)' using errcode = '22023'; end if;
  if p_escopos is null or cardinality(p_escopos) = 0 or not (p_escopos <@ array['leads','agente','envio','conversoes']) then raise exception 'Escopos válidos: leads, agente, envio, conversoes' using errcode = '22023'; end if;
  if (select count(*) from public.chaves_integracao where ies_id = p_ies and revogada_em is null) >= 10 then raise exception 'Limite de 10 chaves ativas: revogue uma antes' using errcode = '22023'; end if;
  insert into public.chaves_integracao(ies_id, nome, escopos, chave_hash, prefixo, criado_por)
  values (p_ies, trim(p_nome), (select array_agg(distinct e order by e) from unnest(p_escopos) e), privado.hash_token(v), left(v, 12), (select auth.uid())) returning id into v_id;
  perform privado.auditar(p_ies, 'integracao.chave_criar', 'ies', p_ies::text, jsonb_build_object('chave_id', v_id, 'escopos', p_escopos, 'prefixo', left(v, 12)));
  return jsonb_build_object('id', v_id, 'chave', v, 'aviso', 'Copie a chave agora: ela não será mostrada de novo.');
end $$;

revoke execute on function privado.origem_lead(jsonb), privado.campanha_por_codigo(bigint, text), privado.atribuir_campanha(), privado.validar_blocos(jsonb),
  privado.validar_filtro(jsonb), privado.segmento_ops(bigint, jsonb), privado.bloqueio_canal(bigint, text), privado.render(text, bigint),
  privado.enfileirar(bigint, text, text, text, text, bigint, bigint, bigint), privado.auto_regua(bigint), privado.auto_disparos(bigint),
  privado.validar_passos(jsonb), privado.auto_nutricao(bigint), privado.automacoes_padrao(bigint), privado.executar_automacoes(bigint, text),
  privado.na_janela(bigint) from public, anon, authenticated;
revoke execute on all functions in schema public from public, anon;
grant execute on function public.rpc_paginas(bigint), public.rpc_salvar_pagina(bigint, jsonb, bigint), public.rpc_segmentos(bigint),
  public.rpc_salvar_segmento(bigint, text, jsonb, bigint), public.rpc_previa_segmento(bigint, jsonb), public.rpc_disparos(bigint),
  public.rpc_salvar_disparo(bigint, jsonb, bigint), public.rpc_agendar_disparo(bigint, timestamptz), public.rpc_cancelar_disparo(bigint),
  public.rpc_fluxos(bigint), public.rpc_salvar_fluxo(bigint, jsonb, bigint), public.rpc_ativar_fluxo(bigint, boolean), public.rpc_envios(bigint, text),
  public.rpc_configurar_envios(bigint, jsonb), public.rpc_cancelar_pendentes(bigint, bigint, bigint), public.rpc_importar_leads(bigint, jsonb, jsonb),
  public.rpc_marketing(bigint, date, date), public.rpc_criar_chave_integracao(bigint, text, text[]) to authenticated;
select privado.conceder_publico();
