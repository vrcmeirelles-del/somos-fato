-- Matrícula 360° — migração 38, PARTE A de 3.
-- Para o SQL Editor do projeto jbimijcvvekomovodfze. Requer as migrações anteriores (até a 037).
-- CONFIRA o projeto na URL antes de executar. Idempotente. Transação única. A última linha deve ser commit;
begin;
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

-- permissões desta parte
do $$ declare f record; begin
  for f in select p.oid::regprocedure a from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'privado' and p.proname = any (array['origem_lead', 'campanha_por_codigo', 'atribuir_campanha', 'validar_blocos', 'validar_filtro', 'segmento_ops']) loop
    execute format('revoke execute on function %s from public, anon', f.a);
  end loop;
end $$;
revoke execute on all functions in schema public from public, anon;
do $$ declare f record; begin
  for f in select p.oid::regprocedure a from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname = any (array['rpc_paginas', 'rpc_salvar_pagina', 'rpc_segmentos', 'rpc_salvar_segmento', 'rpc_previa_segmento']) loop
    execute format('grant execute on function %s to authenticated', f.a);
  end loop;
end $$;
select privado.conceder_publico();

commit;
