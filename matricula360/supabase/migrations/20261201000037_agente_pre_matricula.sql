-- Matrícula 360° — migração 37: interface para o agente comercial e para o RD Station, pré-matrícula sem integração com o
-- sistema acadêmico e fila de registro manual (UNITOP Sales AI 1.0; Playbook Comercial UNITOP 2.0).
--   * Chaves de integração por instituição (só o hash fica no banco; o valor aparece uma vez), com escopos "leads" (entrada
--     de leads pelo RD Station ou pelo n8n) e "agente" (agente comercial de IA). Limite de chamadas por minuto, registro de uso
--     e desligamento imediato do agente pela instituição (Playbook §56: "permitir desligamento").
--   * O agente só trabalha com dados do sistema: consulta a oferta oficial e a ficha do curso (§33), cria proposta dentro da
--     autonomia (§41: acima dela vira pedido para a coordenação), fecha a pré-matrícula e gera o link do portal, consulta a
--     situação (sem acesso ao conteúdo dos documentos), registra conversas, qualificação, transferência para humano e
--     descadastro, e lê a fila de cadência (§20) e de recuperação (§49) calculada por regra.
--   * Portal: cadastro completo (CPF, RG, nascimento e endereço, com CEP), em tabela separada e só para a secretaria/gestão.
--   * Formalização por instituição: "contrato_online" (aceite eletrônico do contrato, como antes) ou "pre_matricula" (o aceite
--     no portal confirma a pré-matrícula; o contrato é formalizado pela equipe depois do registro no sistema acadêmico).
--   * Fila de registro acadêmico: aguardando registro → registrado (número de matrícula) → contrato enviado → contrato assinado;
--     na formalização por pré-matrícula, a efetivação (confirmação) exige contrato assinado.
--   * Etapa do funil comercial (01 a 13) para sincronizar o CRM externo, e pontuação do Playbook (§8) como modelo opcional.
-- A pontuação continua sem uso para decidir ingresso. Nada é enviado para fora: quem chama é o integrador da instituição.
-- Idempotente.

-- ---------------------------------------------------------------- configuração e colunas novas
alter table public.ies add column if not exists agente_ativo boolean not null default false;
alter table public.ies add column if not exists agente_desconto_max_pct numeric(5,2) check (agente_desconto_max_pct between 0 and 100);
alter table public.ies add column if not exists formalizacao text not null default 'contrato_online' check (formalizacao in ('contrato_online','pre_matricula'));
alter table public.ies add column if not exists modelo_score text not null default 'score-v1' check (modelo_score in ('score-v1','playbook-2027'));
alter table public.cursos add column if not exists ficha jsonb not null default '{}'::jsonb;
alter table public.cursos add column if not exists ficha_atualizada_em timestamptz;
alter table public.oportunidades add column if not exists qualificacao jsonb not null default '{}'::jsonb;
alter table public.oportunidades add column if not exists origem_lead jsonb;
alter table public.oportunidades add column if not exists humano_solicitado_em timestamptz;
alter table public.propostas alter column criado_por drop not null;
alter table public.propostas add column if not exists criado_por_agente boolean not null default false;
alter table public.interacoes alter column usuario_id drop not null;
alter table public.objecoes alter column registrado_por drop not null;
alter table public.interacoes add column if not exists autor text not null default 'equipe' check (autor in ('equipe','agente'));
do $$ begin
  alter table public.propostas drop constraint if exists propostas_autor_check;
  alter table public.propostas add constraint propostas_autor_check check (criado_por is not null or criado_por_agente);
  alter table public.interacoes drop constraint if exists interacoes_autor_check;
  alter table public.interacoes add constraint interacoes_autor_check check (usuario_id is not null or autor = 'agente');
  alter table public.interacoes drop constraint if exists interacoes_tipo_check;
  alter table public.interacoes add constraint interacoes_tipo_check
    check (tipo in ('ligacao','whatsapp_manual','email_manual','visita','reuniao','anotacao','agente_ia'));
end $$;

insert into public.matriz_permissoes(operacao, modulo, descricao, papeis, abrangencia_minima, rpc) values
  ('agente.configurar', 'Governança Institucional', 'Chaves de integração, agente comercial, formalização e modelo de pontuação', array['gestor'], 'ies', 'rpc_configurar_agente'),
  ('registro.ver',      'Conversão e Matrículas', 'Ver a fila de registro acadêmico e o dossiê do candidato (auditado)', array['gestor','secretaria','financeiro'], 'curso', 'rpc_fila_registro'),
  ('registro.atualizar','Conversão e Matrículas', 'Registrar matrícula no sistema acadêmico e andamento do contrato', array['gestor','secretaria'], 'curso', 'rpc_atualizar_registro'),
  ('curso.ficha',       'Governança Institucional', 'Editar a ficha oficial do curso usada pelo agente e pela equipe', array['gestor','coordenador'], 'curso', 'rpc_salvar_ficha_curso')
on conflict (operacao) do update set modulo = excluded.modulo, descricao = excluded.descricao, papeis = excluded.papeis,
  abrangencia_minima = excluded.abrangencia_minima, rpc = excluded.rpc;

create table if not exists public.chaves_integracao (
  id bigint generated always as identity primary key,
  ies_id bigint not null references public.ies(id),
  nome text not null check (length(nome) between 3 and 80),
  escopos text[] not null check (escopos <@ array['leads','agente'] and cardinality(escopos) between 1 and 2),
  chave_hash text not null unique,
  prefixo text not null,
  criado_por uuid references public.usuarios(id),
  criado_em timestamptz not null default now(),
  revogada_em timestamptz,
  revogada_por uuid references public.usuarios(id),
  ultimo_uso_em timestamptz
);
create table if not exists public.api_chamadas (
  id bigint generated always as identity primary key,
  chave_id bigint not null references public.chaves_integracao(id),
  operacao text not null,
  em timestamptz not null default now()
);
create table if not exists public.cadastros_candidato (
  pessoa_id bigint primary key references public.pessoas(id),
  ies_id bigint not null references public.ies(id),
  cpf text check (cpf ~ '^\d{11}$'),
  rg text check (length(rg) between 3 and 20),
  rg_orgao text check (length(rg_orgao) between 2 and 20),
  nascimento date,
  cep text check (cep ~ '^\d{8}$'),
  logradouro text check (length(logradouro) between 2 and 150),
  numero text check (length(numero) between 1 and 15),
  complemento text check (length(complemento) <= 80),
  bairro text check (length(bairro) between 2 and 80),
  cidade text check (length(cidade) between 2 and 80),
  uf text check (uf in ('AC','AL','AP','AM','BA','CE','DF','ES','GO','MA','MT','MS','MG','PA','PB','PR','PE','PI','RJ','RN','RS','RO','RR','SC','SP','SE','TO')),
  atualizado_em timestamptz not null default now()
);
create table if not exists public.registros_academicos (
  oportunidade_id bigint primary key references public.oportunidades(id),
  ies_id bigint not null references public.ies(id),
  situacao text not null default 'aguardando_registro' check (situacao in ('aguardando_registro','registrado','contrato_enviado','contrato_assinado')),
  numero_matricula text check (length(numero_matricula) between 3 and 40),
  observacao text check (length(observacao) <= 300),
  acolhido_em timestamptz,
  atualizado_por uuid references public.usuarios(id),
  atualizado_em timestamptz not null default now(),
  check (situacao = 'aguardando_registro' or numero_matricula is not null)
);
create index if not exists chaves_ies on public.chaves_integracao(ies_id);
create index if not exists chaves_criado on public.chaves_integracao(criado_por);
create index if not exists chaves_revogada on public.chaves_integracao(revogada_por);
create index if not exists api_chamadas_chave on public.api_chamadas(chave_id, em);
create index if not exists cadastros_ies on public.cadastros_candidato(ies_id);
create index if not exists registros_ies on public.registros_academicos(ies_id, situacao);
create index if not exists registros_por on public.registros_academicos(atualizado_por);
alter table public.chaves_integracao enable row level security;
alter table public.api_chamadas enable row level security;
alter table public.cadastros_candidato enable row level security;
alter table public.registros_academicos enable row level security;
revoke all on public.chaves_integracao, public.api_chamadas, public.cadastros_candidato, public.registros_academicos from anon, authenticated;
do $$ begin
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'privado' and p.proname = 'mfa_ok') then
    execute 'drop policy if exists mfa_obrigatorio on public.chaves_integracao; create policy mfa_obrigatorio on public.chaves_integracao as restrictive for all to authenticated using ((select privado.mfa_ok()))';
    execute 'drop policy if exists mfa_obrigatorio on public.api_chamadas; create policy mfa_obrigatorio on public.api_chamadas as restrictive for all to authenticated using ((select privado.mfa_ok()))';
    execute 'drop policy if exists mfa_obrigatorio on public.cadastros_candidato; create policy mfa_obrigatorio on public.cadastros_candidato as restrictive for all to authenticated using ((select privado.mfa_ok()))';
    execute 'drop policy if exists mfa_obrigatorio on public.registros_academicos; create policy mfa_obrigatorio on public.registros_academicos as restrictive for all to authenticated using ((select privado.mfa_ok()))';
  end if;
end $$;

-- Funções com nome rpc_api_* também são liberadas para chamada sem login (a autorização é a chave de integração).
create or replace function privado.conceder_publico() returns void
language plpgsql security definer set search_path = '' as $$
declare f record;
begin
  for f in select p.oid::regprocedure as assinatura from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and (p.proname like 'rpc\_publico\_%' or p.proname like 'rpc\_api\_%') loop
    execute format('grant execute on function %s to anon, authenticated', f.assinatura);
  end loop;
end $$;

-- ---------------------------------------------------------------- chaves de integração
-- Valida a chave (parâmetro ou cabeçalho x-m360-chave), o escopo, a IES ativa, o agente ligado e o limite por minuto.
create or replace function privado.api_ies(p_chave text, p_escopo text, p_operacao text) returns bigint
language plpgsql security definer set search_path = '' as $$
declare k public.chaves_integracao; v_chave text; i public.ies;
begin
  v_chave := coalesce(nullif(p_chave, ''), nullif(current_setting('request.headers', true), '')::json->>'x-m360-chave');
  if v_chave is null or v_chave !~ '^m360_[0-9a-f]{64}$' then perform privado.erro_http(401, '28000', 'Chave de integração ausente ou inválida'); end if;
  select * into k from public.chaves_integracao where chave_hash = privado.hash_token(v_chave);
  if not found or k.revogada_em is not null then perform privado.erro_http(401, '28000', 'Chave de integração ausente ou inválida'); end if;
  if not (p_escopo = any (k.escopos)) then perform privado.erro_http(403, '42501', 'Chave sem permissão para esta operação'); end if;
  select * into i from public.ies where id = k.ies_id;
  if i.status <> 'ativa' then perform privado.erro_http(403, '42501', 'Instituição suspensa'); end if;
  if p_escopo = 'agente' and not i.agente_ativo then perform privado.erro_http(503, '57014', 'Agente comercial desligado pela instituição: transfira o atendimento para a equipe'); end if;
  if (select count(*) from public.api_chamadas where chave_id = k.id and em > now() - interval '1 minute') >= 300 then
    perform privado.erro_http(429, '54000', 'Limite de chamadas por minuto atingido');
  end if;
  insert into public.api_chamadas(chave_id, operacao) values (k.id, p_operacao);
  update public.chaves_integracao set ultimo_uso_em = now() where id = k.id;
  if random() < 0.01 then delete from public.api_chamadas where em < now() - interval '30 days'; end if;
  return k.ies_id;
end $$;

create or replace function public.rpc_criar_chave_integracao(p_ies bigint, p_nome text, p_escopos text[])
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v text := 'm360_' || privado.novo_token(); v_id bigint;
begin
  perform privado.autorizar(p_ies, 'agente.configurar');
  if length(coalesce(trim(p_nome), '')) not between 3 and 80 then raise exception 'Dê um nome à chave (3 a 80 caracteres)' using errcode = '22023'; end if;
  if p_escopos is null or cardinality(p_escopos) = 0 or not (p_escopos <@ array['leads','agente']) then raise exception 'Escopos válidos: leads, agente' using errcode = '22023'; end if;
  if (select count(*) from public.chaves_integracao where ies_id = p_ies and revogada_em is null) >= 10 then raise exception 'Limite de 10 chaves ativas: revogue uma antes' using errcode = '22023'; end if;
  insert into public.chaves_integracao(ies_id, nome, escopos, chave_hash, prefixo, criado_por)
  values (p_ies, trim(p_nome), (select array_agg(distinct e order by e) from unnest(p_escopos) e), privado.hash_token(v), left(v, 12), (select auth.uid())) returning id into v_id;
  perform privado.auditar(p_ies, 'integracao.chave_criar', 'ies', p_ies::text, jsonb_build_object('chave_id', v_id, 'escopos', p_escopos, 'prefixo', left(v, 12)));
  return jsonb_build_object('id', v_id, 'chave', v, 'aviso', 'Copie a chave agora: ela não será mostrada de novo.');
end $$;

create or replace function public.rpc_revogar_chave_integracao(p_id bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare k public.chaves_integracao;
begin
  select * into k from public.chaves_integracao where id = p_id;
  if not found then perform privado.erro_http(404, 'P0002', 'Não encontrado'); end if;
  perform privado.autorizar(k.ies_id, 'agente.configurar');
  update public.chaves_integracao set revogada_em = coalesce(revogada_em, now()), revogada_por = coalesce(revogada_por, (select auth.uid())) where id = p_id;
  perform privado.auditar(k.ies_id, 'integracao.chave_revogar', 'ies', k.ies_id::text, jsonb_build_object('chave_id', p_id, 'prefixo', k.prefixo));
  return jsonb_build_object('id', p_id, 'revogada', true);
end $$;

-- Autonomia do agente: o menor entre o limite do curso e o limite do agente (quando definido).
create or replace function privado.autonomia_agente(p_ies bigint, p_curso bigint) returns numeric
language sql stable security definer set search_path = '' as $$
  select least(c.desconto_max_pct, coalesce(i.agente_desconto_max_pct, c.desconto_max_pct))
    from public.cursos c join public.ies i on i.id = c.ies_id where c.id = p_curso and c.ies_id = p_ies
$$;

-- Painel do agente: configuração, chaves, uso nas últimas 24 h e indicadores de transferência.
create or replace function public.rpc_agente(p_ies bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare i public.ies;
begin
  perform privado.autorizar(p_ies, 'agente.configurar');
  select * into i from public.ies where id = p_ies;
  return jsonb_build_object(
    'agente_ativo', i.agente_ativo, 'agente_desconto_max_pct', i.agente_desconto_max_pct, 'formalizacao', i.formalizacao, 'modelo_score', i.modelo_score,
    'chaves', (select coalesce(jsonb_agg(jsonb_build_object('id', k.id, 'nome', k.nome, 'escopos', k.escopos, 'prefixo', k.prefixo, 'criado_em', k.criado_em,
                 'criado_por', privado.nome_usuario(k.criado_por), 'revogada_em', k.revogada_em, 'ultimo_uso_em', k.ultimo_uso_em,
                 'chamadas_24h', (select count(*) from public.api_chamadas c where c.chave_id = k.id and c.em > now() - interval '24 hours'))
                 order by k.revogada_em nulls first, k.id desc), '[]'::jsonb) from public.chaves_integracao k where k.ies_id = p_ies),
    'uso_24h', (select coalesce(jsonb_object_agg(operacao, n), '{}'::jsonb) from (select c.operacao, count(*) n from public.api_chamadas c
                 join public.chaves_integracao k on k.id = c.chave_id where k.ies_id = p_ies and c.em > now() - interval '24 hours' group by 1) x),
    'cursos', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'nome', c.nome, 'turno', c.turno, 'modalidade', c.modalidade, 'ficha', c.ficha,
                 'ficha_atualizada_em', c.ficha_atualizada_em, 'autonomia_pct', privado.autonomia_agente(p_ies, c.id), 'desconto_max_pct', c.desconto_max_pct) order by c.nome, c.turno), '[]'::jsonb)
                 from public.cursos c where c.ies_id = p_ies),
    'conversas_7d', (select count(*) from public.interacoes where ies_id = p_ies and autor = 'agente' and em > now() - interval '7 days'),
    'transferencias_abertas', (select count(*) from public.oportunidades where ies_id = p_ies and humano_solicitado_em is not null
                 and etapa not in ('perdido','cancelado','confirmado')),
    'propostas_agente_7d', (select jsonb_build_object('total', count(*), 'acima_da_autonomia', count(*) filter (where status in ('pendente_aprovacao','rejeitada'))
                 ) from public.propostas where ies_id = p_ies and criado_por_agente and criado_em > now() - interval '7 days'));
end $$;

create or replace function public.rpc_configurar_agente(p_ies bigint, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare i public.ies; v_lim numeric;
begin
  perform privado.autorizar(p_ies, 'agente.configurar');
  select * into i from public.ies where id = p_ies for update;
  if p_dados ? 'formalizacao' and p_dados->>'formalizacao' not in ('contrato_online','pre_matricula') then raise exception 'Formalização inválida' using errcode = '22023'; end if;
  if p_dados ? 'modelo_score' and p_dados->>'modelo_score' not in ('score-v1','playbook-2027') then raise exception 'Modelo de pontuação inválido' using errcode = '22023'; end if;
  if p_dados ? 'agente_desconto_max_pct' then
    v_lim := nullif(p_dados->>'agente_desconto_max_pct', '')::numeric;
    if v_lim is not null and (v_lim < 0 or v_lim > 100) then raise exception 'Autonomia do agente entre 0 e 100%%' using errcode = '22023'; end if;
  end if;
  update public.ies set
    agente_ativo = coalesce((p_dados->>'agente_ativo')::boolean, agente_ativo),
    agente_desconto_max_pct = case when p_dados ? 'agente_desconto_max_pct' then v_lim else agente_desconto_max_pct end,
    formalizacao = coalesce(p_dados->>'formalizacao', formalizacao),
    modelo_score = coalesce(p_dados->>'modelo_score', modelo_score)
   where id = p_ies returning * into i;
  perform privado.auditar(p_ies, 'agente.configurar', 'ies', p_ies::text, jsonb_build_object('agente_ativo', i.agente_ativo,
    'agente_desconto_max_pct', i.agente_desconto_max_pct, 'formalizacao', i.formalizacao, 'modelo_score', i.modelo_score));
  return jsonb_build_object('agente_ativo', i.agente_ativo, 'agente_desconto_max_pct', i.agente_desconto_max_pct, 'formalizacao', i.formalizacao, 'modelo_score', i.modelo_score);
end $$;

-- Ficha oficial do curso (Playbook §33): a base que o agente e a equipe consultam. Campos de texto livres e limitados.
create or replace function public.rpc_salvar_ficha_curso(p_curso bigint, p_ficha jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.cursos; f jsonb := '{}'::jsonb; k text;
begin
  select * into c from public.cursos where id = p_curso;
  if not found then perform privado.erro_http(404, 'P0002', 'Não encontrado'); end if;
  perform privado.autorizar(c.ies_id, 'curso.ficha');
  if not privado.tem_acesso(c.ies_id, c.id, array['gestor','coordenador']) then perform privado.erro_http(403, '42501', 'Sem acesso a este curso'); end if;
  foreach k in array array['duracao','carga_horaria','requisitos','rotina','diferenciais','situacao_regulatoria','custos_adicionais','condicao_vigente','inicio','observacoes'] loop
    if nullif(trim(coalesce(p_ficha->>k, '')), '') is not null then
      if length(p_ficha->>k) > 1500 then raise exception 'Campo % acima de 1500 caracteres', k using errcode = '22023'; end if;
      f := f || jsonb_build_object(k, trim(p_ficha->>k));
    end if;
  end loop;
  update public.cursos set ficha = f, ficha_atualizada_em = now() where id = p_curso;
  perform privado.auditar(c.ies_id, 'curso.ficha', 'curso', p_curso::text, jsonb_build_object('campos', (select jsonb_agg(x) from jsonb_object_keys(f) x)));
  return jsonb_build_object('id', p_curso, 'ficha', f);
end $$;

-- ---------------------------------------------------------------- etapa comercial, pontuação e cadência
-- Situação do cadastro do portal: vazio, incompleto ou completo.
create or replace function privado.cadastro_situacao(p_pessoa bigint) returns text
language sql stable security definer set search_path = '' as $$
  select case when c.pessoa_id is null then 'vazio'
              when c.cpf is not null and c.nascimento is not null and c.cep is not null and c.logradouro is not null and c.numero is not null
               and c.bairro is not null and c.cidade is not null and c.uf is not null then 'completo' else 'incompleto' end
    from (select p_pessoa as id) x left join public.cadastros_candidato c on c.pessoa_id = x.id
$$;

-- Documentos obrigatórios: total, enviados (inclui aprovados) e aprovados.
create or replace function privado.docs_resumo(p_op bigint) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('obrigatorios', count(*),
    'enviados', count(*) filter (where i->'documento'->>'status' in ('enviado','aprovado')),
    'aprovados', count(*) filter (where i->'documento'->>'status' = 'aprovado'),
    'recusados', count(*) filter (where i->'documento'->>'status' = 'recusado'),
    'pendentes', coalesce(jsonb_agg(jsonb_build_object('tipo', i->>'tipo', 'descricao', i->>'descricao', 'situacao', coalesce(i->'documento'->>'status', 'nao_enviado'),
                   'motivo_recusa', i->'documento'->>'motivo_recusa')) filter (where coalesce(i->'documento'->>'status', '') not in ('enviado','aprovado')), '[]'::jsonb))
    from jsonb_array_elements(privado.checklist(p_op)) i where (i->>'obrigatorio')::boolean
$$;

-- Etapa do funil comercial em 13 passos (para o CRM externo). Regra fixa, documentada em docs/unitop.
create or replace function privado.etapa_comercial(p_op bigint) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare o public.oportunidades; d jsonb; r public.registros_academicos; cad text; cod text; n text;
begin
  select * into o from public.oportunidades where id = p_op;
  select * into r from public.registros_academicos where oportunidade_id = p_op;
  if o.etapa in ('novo','contato','inscrito','pre_matricula','matricula_comercial') then d := privado.docs_resumo(p_op); end if;
  if o.etapa in ('perdido','cancelado') then cod := '00';
  elsif o.etapa = 'novo' then cod := '01';
  elsif o.etapa = 'contato' then cod := case when o.qualificacao ? 'requisitos_atendidos' or o.qualificacao ? 'ingresso_imediato' then '03' else '02' end;
  elsif o.etapa = 'inscrito' then
    cod := case when exists (select 1 from public.propostas x where x.oportunidade_id = p_op and x.status in ('aprovada','pendente_aprovacao')) then '04' else '03' end;
  elsif o.etapa = 'pre_matricula' then
    cad := privado.cadastro_situacao(o.pessoa_id);
    cod := case when (d->>'obrigatorios')::int > 0 and (d->>'enviados')::int = (d->>'obrigatorios')::int and cad = 'completo' then '08'
                when cad = 'vazio' and (d->>'enviados')::int = 0 then '05'
                when cad <> 'completo' then '06' else '07' end;
  elsif o.etapa = 'matricula_comercial' then
    cod := case when r.situacao in ('contrato_enviado','contrato_assinado') then '11'
                when (d->>'enviados')::int < (d->>'obrigatorios')::int then '07'
                when (d->>'aprovados')::int < (d->>'obrigatorios')::int then '08'
                else '09' end;
  elsif o.etapa = 'confirmado' then cod := case when r.acolhido_em is not null then '13' else '12' end;
  end if;
  n := case cod when '00' then 'Perdido ou cancelado' when '01' then 'Novo lead' when '02' then 'Atendimento iniciado' when '03' then 'Lead qualificado'
    when '04' then 'Negociação' when '05' then 'Proposta aceita' when '06' then 'Pré-matrícula iniciada' when '07' then 'Documentação pendente'
    when '08' then 'Documentação recebida' when '09' then 'Aguardando registro acadêmico' when '10' then 'Contrato enviado'
    when '11' then 'Aguardando assinatura' when '12' then 'Matrícula efetivada' when '13' then 'Acolhimento' end;
  return jsonb_build_object('codigo', cod, 'nome', n);
end $$;

-- Cadência do Playbook (§20): D0, D1, D3, D5, D7, D10, D15 contados do último contato enviado sem resposta; para com resposta,
-- matrícula, descadastro ou pedido de atendimento humano. Recuperação de matrícula parada em 24 h (§49) e documentos pendentes.
create or replace function privado.proxima_acao(p_op bigint) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare o public.oportunidades; p public.pessoas; ult_saida timestamptz; ult_entrada timestamptz; ini timestamptz; dias int; passo int; d jsonb;
  passos constant int[] := array[0,1,3,5,7,10,15];
  objetivos constant text[] := array['contato imediato','retomada objetiva','conteúdo relevante','evidência ou depoimento autorizado','investigar a dúvida','condição real vigente','encerrar o ciclo ativo ou encaminhar à nutrição'];
begin
  select * into o from public.oportunidades where id = p_op;
  select * into p from public.pessoas where id = o.pessoa_id;
  if o.etapa in ('perdido','cancelado','confirmado') or p.anonimizada_em is not null then return jsonb_build_object('tipo', 'nenhuma', 'motivo', 'etapa encerrada'); end if;
  if o.humano_solicitado_em is not null then return jsonb_build_object('tipo', 'humano', 'motivo', 'atendimento humano solicitado'); end if;
  if p.optout_whatsapp and p.optout_email then return jsonb_build_object('tipo', 'nenhuma', 'motivo', 'descadastro'); end if;
  if o.etapa in ('pre_matricula','matricula_comercial') then
    d := privado.docs_resumo(p_op);
    if o.etapa = 'pre_matricula' and coalesce(o.ultima_interacao_em, o.atualizado_em) < now() - interval '24 hours' then
      return jsonb_build_object('tipo', 'recuperar_matricula', 'motivo', 'pré-matrícula sem avanço há mais de 24 horas', 'pendencias', d->'pendentes');
    end if;
    if (d->>'enviados')::int < (d->>'obrigatorios')::int and coalesce(o.ultima_interacao_em, o.atualizado_em) < now() - interval '24 hours' then
      return jsonb_build_object('tipo', 'cobrar_documentos', 'motivo', 'documentos obrigatórios pendentes', 'pendencias', d->'pendentes');
    end if;
    return jsonb_build_object('tipo', 'aguardar', 'motivo', 'em formalização');
  end if;
  select max(em) filter (where direcao = 'saida'), max(em) filter (where direcao = 'entrada') into ult_saida, ult_entrada
    from public.interacoes where oportunidade_id = p_op;
  if ult_entrada is not null and (ult_saida is null or ult_entrada >= ult_saida) then
    return jsonb_build_object('tipo', 'responder', 'motivo', 'há mensagem do candidato sem resposta registrada');
  end if;
  -- início do ciclo: primeira mensagem enviada depois da última resposta do candidato
  select min(em) into ini from public.interacoes where oportunidade_id = p_op and direcao = 'saida' and em > coalesce(ult_entrada, '-infinity');
  if ini is null then return jsonb_build_object('tipo', 'cadencia', 'dia', 0, 'objetivo', objetivos[1], 'quando', o.criado_em); end if;
  dias := floor(extract(epoch from now() - ini) / 86400);
  passo := (select max(k) from generate_subscripts(passos, 1) k where passos[k] <= dias);
  if passo = 7 and ult_saida >= ini + make_interval(days => 15) then
    return jsonb_build_object('tipo', 'encerrar', 'motivo', 'ciclo de 15 dias concluído sem resposta: encaminhar à nutrição autorizada');
  end if;
  if ult_saida >= ini + make_interval(days => passos[passo]) and passo < 7 then
    return jsonb_build_object('tipo', 'aguardar', 'dia', passos[passo + 1], 'objetivo', objetivos[passo + 1], 'quando', ini + make_interval(days => passos[passo + 1]));
  end if;
  return jsonb_build_object('tipo', 'cadencia', 'dia', passos[passo], 'objetivo', objetivos[passo], 'quando', ini + make_interval(days => passos[passo]));
end $$;

-- Pontuação: modelo original (score-v1) ou o do Playbook (§8). Prioriza o trabalho comercial; nunca decide ingresso.
create or replace function privado.score_playbook(p_op bigint) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare o public.oportunidades; q jsonb; pts int := 15; r jsonb := jsonb_build_array('+15 curso definido');
begin
  select * into o from public.oportunidades where id = p_op;
  if o.etapa in ('confirmado','perdido','cancelado') then
    return jsonb_build_object('score', null, 'versao', 'playbook-2027', 'razoes', jsonb_build_array('Etapa encerrada: sem priorização comercial.'),
      'aviso', 'Prioriza o trabalho comercial; não é usado para decidir ingresso.');
  end if;
  q := o.qualificacao;
  if (q->>'ingresso_imediato')::boolean then pts := pts + 25; r := r || to_jsonb('+25 ingresso imediato'::text); end if;
  if exists (select 1 from public.interacoes i where i.oportunidade_id = p_op and i.direcao = 'entrada') then pts := pts + 10; r := r || to_jsonb('+10 respondeu'::text); end if;
  if (q->>'requisitos_atendidos')::boolean then pts := pts + 15; r := r || to_jsonb('+15 requisitos atendidos'::text); end if;
  if (q->>'investimento_compativel')::boolean then pts := pts + 15; r := r || to_jsonb('+15 investimento compatível'::text); end if;
  if o.etapa in ('pre_matricula','matricula_comercial') then pts := pts + 20; r := r || to_jsonb('+20 solicitou matrícula'::text); end if;
  pts := least(100, pts);
  return jsonb_build_object('score', pts, 'versao', 'playbook-2027', 'razoes', r,
    'faixa', case when pts >= 70 then 'quente' when pts >= 40 then 'morno' else 'frio' end,
    'aviso', 'Prioriza o trabalho comercial; não é usado para decidir ingresso.');
end $$;

do $$ begin
  if not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'privado' and p.proname = 'score_v1') then
    alter function privado.score_oportunidade(bigint) rename to score_v1;
  end if;
end $$;
create or replace function privado.score_oportunidade(p_op bigint) returns jsonb
language sql stable security definer set search_path = '' as $$
  select case when i.modelo_score = 'playbook-2027' then privado.score_playbook(p_op) else privado.score_v1(p_op) end
    from public.oportunidades o join public.ies i on i.id = o.ies_id where o.id = p_op
$$;

-- Qualificação registrada pela equipe (o agente usa rpc_api_registrar).
create or replace function privado.aplicar_qualificacao(p_op bigint, p_q jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare q jsonb := '{}'::jsonb; k text; v_new jsonb;
begin
  if p_q is null or jsonb_typeof(p_q) <> 'object' then return null; end if;
  foreach k in array array['ingresso_imediato','requisitos_atendidos','investimento_compativel'] loop
    if p_q ? k then q := q || jsonb_build_object(k, (p_q->>k)::boolean); end if;
  end loop;
  foreach k in array array['objetivo','rotina','previsao_ingresso','responsavel_decisao','cidade'] loop
    if nullif(trim(coalesce(p_q->>k, '')), '') is not null then q := q || jsonb_build_object(k, left(trim(p_q->>k), 200)); end if;
  end loop;
  update public.oportunidades set qualificacao = qualificacao || q where id = p_op returning qualificacao into v_new;
  return v_new;
end $$;

create or replace function public.rpc_qualificar(p_op bigint, p_qualificacao jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.oportunidades; v jsonb;
begin
  o := privado.carregar_op(p_op, array['comercial','gestor']);
  v := privado.aplicar_qualificacao(p_op, p_qualificacao);
  perform privado.auditar(o.ies_id, 'oportunidade.qualificar', 'oportunidade', p_op::text, jsonb_build_object('qualificacao', v));
  return jsonb_build_object('id', p_op, 'qualificacao', v, 'score', privado.score_oportunidade(p_op));
end $$;

-- ---------------------------------------------------------------- API: entrada de leads (escopo "leads")
-- Dados: nome, email, telefone, curso_id, coorte (AAAA.S), forma_ingresso, origem {canal, campanha, anuncio, utm_*},
-- consentimento {aceito, versao, texto, em} ou solicitou_contato = true (procedimentos preliminares a pedido do titular).
create or replace function public.rpc_api_lead(p_chave text, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ies bigint := privado.api_ies(p_chave, 'leads', 'lead'); v_email text := nullif(lower(trim(p_dados->>'email')), '');
  v_tel text := nullif(regexp_replace(coalesce(p_dados->>'telefone', ''), '\D', '', 'g'), ''); v_nome text := trim(coalesce(p_dados->>'nome', ''));
  v_curso public.cursos; v_coorte text := p_dados->>'coorte'; v_forma text := coalesce(nullif(p_dados->>'forma_ingresso', ''), 'vestibular');
  v_cons boolean := coalesce((p_dados#>>'{consentimento,aceito}')::boolean, false); v_sol boolean := coalesce((p_dados->>'solicitou_contato')::boolean, false);
  v_pessoa public.pessoas; v_op public.oportunidades; v_resp uuid; v_canal text; v_sla int; v_origem jsonb; v_nova boolean := false;
begin
  if length(v_nome) not between 3 and 120 then raise exception 'Nome obrigatório (3 a 120 caracteres)' using errcode = '22023'; end if;
  if v_email is not null and v_email !~ '^[^\s@]+@[^\s@]+\.[^\s@]+$' then raise exception 'E-mail inválido' using errcode = '22023'; end if;
  if v_tel is not null and length(v_tel) not between 10 and 13 then raise exception 'Telefone inválido' using errcode = '22023'; end if;
  if v_email is null and v_tel is null then raise exception 'Informe e-mail ou telefone' using errcode = '22023'; end if;
  if not v_cons and not v_sol then raise exception 'Sem base legal: envie consentimento.aceito = true ou solicitou_contato = true' using errcode = '22023'; end if;
  select * into v_curso from public.cursos where id = nullif(p_dados->>'curso_id', '')::bigint and ies_id = v_ies;
  if not found then raise exception 'Curso não encontrado nesta instituição (consulte rpc_api_ofertas)' using errcode = '22023'; end if;
  if v_coorte is null or v_coorte !~ '^\d{4}\.[12]$' then raise exception 'Coorte no formato AAAA.1 ou AAAA.2' using errcode = '22023'; end if;
  if v_forma not in ('vestibular','enem','transferencia','segunda_graduacao','reingresso','indicacao','convenio','visita_escolar','evento','pos_graduacao') then
    raise exception 'Forma de ingresso inválida' using errcode = '22023'; end if;
  v_origem := jsonb_strip_nulls(jsonb_build_object('canal', left(p_dados#>>'{origem,canal}', 60), 'campanha', left(p_dados#>>'{origem,campanha}', 120),
    'anuncio', left(p_dados#>>'{origem,anuncio}', 120), 'utm_source', left(p_dados#>>'{origem,utm_source}', 80), 'utm_medium', left(p_dados#>>'{origem,utm_medium}', 80),
    'utm_campaign', left(p_dados#>>'{origem,utm_campaign}', 120), 'id_externo', left(p_dados#>>'{origem,id_externo}', 80), 'recebido_em', now()));
  select * into v_pessoa from public.pessoas where ies_id = v_ies and ((v_email is not null and email = v_email) or (v_tel is not null and telefone = v_tel)) limit 1 for update;
  if found and v_pessoa.anonimizada_em is not null then raise exception 'Titular anonimizado a pedido: não recadastrar' using errcode = '22023'; end if;
  if not found then
    insert into public.pessoas(ies_id, nome, email, telefone, base_legal, origem, consentimento_versao, consentimento_em, consentimento_hash)
    values (v_ies, v_nome, v_email, v_tel, case when v_cons then 'consentimento' else 'procedimentos_preliminares_contrato' end,
            left('integração: ' || coalesce(v_origem->>'canal', 'RD Station'), 80),
            case when v_cons then coalesce(nullif(p_dados#>>'{consentimento,versao}', '')::int, 1) end,
            case when v_cons then coalesce(nullif(p_dados#>>'{consentimento,em}', '')::timestamptz, now()) end,
            case when v_cons and p_dados#>>'{consentimento,texto}' is not null then encode(sha256(convert_to(p_dados#>>'{consentimento,texto}', 'UTF8')), 'hex') end)
    returning * into v_pessoa;
    v_nova := true;
  else
    update public.pessoas set email = coalesce(email, v_email), telefone = coalesce(telefone, v_tel) where id = v_pessoa.id
       and not exists (select 1 from public.pessoas x where x.ies_id = v_ies and x.id <> v_pessoa.id and ((v_email is not null and x.email = v_email) or (v_tel is not null and x.telefone = v_tel)));
  end if;
  select * into v_op from public.oportunidades where pessoa_id = v_pessoa.id and curso_id = v_curso.id and coorte = v_coorte;
  if found then
    perform privado.auditar(v_ies, 'api.lead_duplicado', 'oportunidade', v_op.id::text, jsonb_build_object('origem', v_origem));
    return jsonb_build_object('status', 'duplicada', 'oportunidade_id', v_op.id, 'pessoa_nova', false, 'etapa', v_op.etapa);
  end if;
  v_resp := privado.distribuir(v_ies, v_curso.id);
  insert into public.oportunidades(ies_id, curso_id, pessoa_id, forma_ingresso, coorte, responsavel_id, origem_lead)
  values (v_ies, v_curso.id, v_pessoa.id, v_forma, v_coorte, v_resp, v_origem) returning * into v_op;
  v_canal := case when not v_pessoa.optout_whatsapp and v_pessoa.telefone is not null then 'whatsapp'
                  when not v_pessoa.optout_email and v_pessoa.email is not null then 'email' end;
  if v_canal is not null then
    select sla_horas into v_sla from public.ies where id = v_ies;
    insert into public.tarefas(ies_id, oportunidade_id, tipo, canal, responsavel_id, vence_em) values (v_ies, v_op.id, 'primeiro_contato', v_canal, v_resp, now() + make_interval(hours => v_sla));
  end if;
  perform privado.auditar(v_ies, 'oportunidade.criar', 'oportunidade', v_op.id::text, jsonb_build_object('curso_id', v_curso.id, 'forma_ingresso', v_forma,
    'coorte', v_coorte, 'origem', 'integração', 'origem_lead', v_origem, 'base_legal', v_pessoa.base_legal, 'responsavel_id', v_resp));
  return jsonb_build_object('status', 'criada', 'oportunidade_id', v_op.id, 'pessoa_nova', v_nova, 'etapa', v_op.etapa);
end $$;

-- ---------------------------------------------------------------- API do agente (escopo "agente")
create or replace function privado.api_op(p_ies bigint, p_op bigint) returns public.oportunidades
language plpgsql security definer set search_path = '' as $$
declare o public.oportunidades;
begin
  select * into o from public.oportunidades where id = p_op and ies_id = p_ies for update;
  if not found then perform privado.erro_http(404, 'P0002', 'Oportunidade não encontrada'); end if;
  if exists (select 1 from public.pessoas where id = o.pessoa_id and anonimizada_em is not null) then perform privado.erro_http(404, 'P0002', 'Oportunidade não encontrada'); end if;
  return o;
end $$;


-- Oferta oficial: cursos com valores, autonomia de desconto e ficha. O agente só pode afirmar o que vier daqui.
create or replace function public.rpc_api_ofertas(p_chave text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ies bigint := privado.api_ies(p_chave, 'agente', 'ofertas');
begin
  return jsonb_build_object('instituicao', (select nome from public.ies where id = v_ies), 'gerado_em', now(),
    'regra', 'Informe somente o que consta aqui. Se a informação não estiver na ficha, diga que vai verificar e transfira para a equipe.',
    'cursos', (select coalesce(jsonb_agg(jsonb_build_object('curso_id', c.id, 'nome', c.nome, 'turno', c.turno, 'modalidade', c.modalidade, 'campus', cp.nome,
        'mensalidade_centavos', c.mensalidade_centavos, 'autonomia_desconto_pct', privado.autonomia_agente(v_ies, c.id),
        'ficha', c.ficha, 'ficha_atualizada_em', c.ficha_atualizada_em) order by c.nome, c.turno), '[]'::jsonb)
      from public.cursos c join public.campus cp on cp.id = c.campus_id where c.ies_id = v_ies),
    'bolsas', (select coalesce(jsonb_agg(jsonb_build_object('nome', b.nome, 'tipo', b.tipo) order by b.nome), '[]'::jsonb)
      from public.programas_bolsa b where b.ies_id = v_ies and b.ativo));
end $$;

-- Localiza as oportunidades de quem escreveu (pelo telefone ou e-mail). Devolve só o necessário para continuar a conversa.
create or replace function public.rpc_api_localizar(p_chave text, p_telefone text default null, p_email text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ies bigint := privado.api_ies(p_chave, 'agente', 'localizar'); v_tel text := nullif(regexp_replace(coalesce(p_telefone, ''), '\D', '', 'g'), '');
  v_email text := nullif(lower(trim(p_email)), ''); p public.pessoas;
begin
  if v_tel is null and v_email is null then raise exception 'Informe telefone ou e-mail' using errcode = '22023'; end if;
  select * into p from public.pessoas where ies_id = v_ies and anonimizada_em is null
     and ((v_tel is not null and (telefone = v_tel or (length(v_tel) >= 10 and right(telefone, 10) = right(v_tel, 10)))) or (v_email is not null and email = v_email)) limit 1;
  if not found then return jsonb_build_object('encontrado', false); end if;
  return jsonb_build_object('encontrado', true, 'primeiro_nome', split_part(p.nome, ' ', 1),
    'canais_permitidos', jsonb_build_object('whatsapp', not p.optout_whatsapp, 'email', not p.optout_email, 'telefone', not p.optout_telefone),
    'oportunidades', (select coalesce(jsonb_agg(jsonb_build_object('oportunidade_id', o.id, 'curso', c.nome, 'turno', c.turno, 'modalidade', c.modalidade,
        'coorte', o.coorte, 'etapa', o.etapa, 'etapa_comercial', privado.etapa_comercial(o.id)) order by o.id desc), '[]'::jsonb)
      from public.oportunidades o join public.cursos c on c.id = o.curso_id where o.pessoa_id = p.id));
end $$;

-- Situação completa para o agente decidir o próximo passo. Não inclui conteúdo de documentos nem dados de cadastro.
create or replace function public.rpc_api_situacao(p_chave text, p_op bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ies bigint := privado.api_ies(p_chave, 'agente', 'situacao'); o public.oportunidades; p public.pessoas; c public.cursos; r public.registros_academicos;
begin
  select * into o from public.oportunidades where id = p_op and ies_id = v_ies;
  if not found then perform privado.erro_http(404, 'P0002', 'Oportunidade não encontrada'); end if;
  select * into p from public.pessoas where id = o.pessoa_id;
  if p.anonimizada_em is not null then perform privado.erro_http(404, 'P0002', 'Oportunidade não encontrada'); end if;
  select * into c from public.cursos where id = o.curso_id;
  select * into r from public.registros_academicos where oportunidade_id = p_op;
  return jsonb_build_object('oportunidade_id', o.id, 'primeiro_nome', split_part(p.nome, ' ', 1),
    'curso', jsonb_build_object('curso_id', c.id, 'nome', c.nome, 'turno', c.turno, 'modalidade', c.modalidade, 'mensalidade_centavos', c.mensalidade_centavos,
                                'autonomia_desconto_pct', privado.autonomia_agente(v_ies, c.id)),
    'coorte', o.coorte, 'forma_ingresso', o.forma_ingresso, 'etapa', o.etapa, 'etapa_comercial', privado.etapa_comercial(o.id),
    'qualificacao', o.qualificacao, 'pontuacao', privado.score_oportunidade(o.id),
    'canais_permitidos', jsonb_build_object('whatsapp', not p.optout_whatsapp, 'email', not p.optout_email, 'telefone', not p.optout_telefone),
    'humano_solicitado_em', o.humano_solicitado_em,
    'proposta', (select jsonb_build_object('id', x.id, 'desconto_pct', x.desconto_pct, 'valor_final_centavos', x.valor_final_centavos, 'validade', x.validade,
                   'status', x.status, 'vigente', x.validade >= now()) from public.propostas x
                 where x.oportunidade_id = o.id and x.status in ('aprovada','pendente_aprovacao','aceita','rejeitada') order by x.id desc limit 1),
    'cadastro', privado.cadastro_situacao(p.id), 'documentos', privado.docs_resumo(o.id),
    'pre_matricula_confirmada_em', (select a.aceito_em from public.aceites_matricula a where a.oportunidade_id = o.id and a.desistencia_em is null),
    'registro_academico', case when r.oportunidade_id is null then null else jsonb_build_object('situacao', r.situacao, 'atualizado_em', r.atualizado_em) end,
    'proxima_acao', privado.proxima_acao(o.id));
end $$;

-- Proposta pelo agente: dentro da autonomia sai aprovada; acima, vira pedido para a coordenação (o agente não promete o valor).
create or replace function public.rpc_api_proposta(p_chave text, p_op bigint, p_desconto numeric, p_validade_dias int default 3)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ies bigint := privado.api_ies(p_chave, 'agente', 'proposta'); o public.oportunidades; c public.cursos; v_lim numeric; v_final int; v_status text; v_id bigint;
begin
  o := privado.api_op(v_ies, p_op);
  if p_desconto is null or p_desconto < 0 or p_desconto > 100 or p_desconto <> round(p_desconto, 2) then raise exception 'Desconto entre 0 e 100, até duas casas decimais' using errcode = '22023'; end if;
  if p_validade_dias not between 1 and 7 then raise exception 'Validade da proposta do agente: 1 a 7 dias' using errcode = '22023'; end if;
  if o.etapa not in ('novo','contato','inscrito','pre_matricula') then raise exception 'Proposta pelo agente só antes da matrícula comercial (etapa atual: %)', o.etapa using errcode = '22023'; end if;
  if o.etapa = 'pre_matricula' and exists (select 1 from public.aceites_matricula where oportunidade_id = o.id and desistencia_em is null) then
    raise exception 'Pré-matrícula já confirmada: mudança de condição só pela equipe' using errcode = '22023'; end if;
  -- avança até "inscrito" (interesse qualificado com proposta), registrando cada passo
  if o.etapa = 'novo' then
    update public.oportunidades set etapa = 'contato', versao = versao + 1 where id = o.id;
    perform privado.auditar(v_ies, 'oportunidade.etapa', 'oportunidade', o.id::text, jsonb_build_object('de', 'novo', 'para', 'contato', 'por', 'agente'));
    o.etapa := 'contato';
  end if;
  if o.etapa = 'contato' then
    update public.oportunidades set etapa = 'inscrito', versao = versao + 1 where id = o.id;
    perform privado.auditar(v_ies, 'oportunidade.etapa', 'oportunidade', o.id::text, jsonb_build_object('de', 'contato', 'para', 'inscrito', 'por', 'agente'));
  end if;
  select * into c from public.cursos where id = o.curso_id;
  v_lim := privado.autonomia_agente(v_ies, c.id);
  v_final := round(c.mensalidade_centavos * (1 - p_desconto / 100));
  v_status := case when p_desconto > v_lim then 'pendente_aprovacao' else 'aprovada' end;
  insert into public.propostas(ies_id, oportunidade_id, mensalidade_centavos, desconto_pct, valor_final_centavos, validade, status, criado_por, criado_por_agente)
  values (v_ies, o.id, c.mensalidade_centavos, p_desconto, v_final, now() + make_interval(days => p_validade_dias), v_status, null, true) returning id into v_id;
  perform privado.auditar(v_ies, 'proposta.criar', 'oportunidade', o.id::text,
    jsonb_build_object('proposta_id', v_id, 'desconto_pct', p_desconto, 'limite_pct', v_lim, 'status', v_status, 'por', 'agente'));
  return jsonb_build_object('proposta_id', v_id, 'status', v_status, 'mensalidade_centavos', c.mensalidade_centavos, 'valor_final_centavos', v_final,
    'validade', now() + make_interval(days => p_validade_dias), 'autonomia_desconto_pct', v_lim,
    'orientacao', case when v_status = 'aprovada' then 'Condição aprovada: pode apresentar ao candidato com a validade informada.'
                       else 'Acima da sua autonomia: NÃO confirme este valor. Diga que o pedido foi enviado para análise e que retornará com a decisão.' end);
end $$;

-- Fechamento: o candidato aceitou explicitamente a proposta aprovada. Abre a pré-matrícula e gera o link pessoal do portal
-- (o link anterior deixa de valer). Também serve para reenviar o link: no máximo 5 links por dia por pessoa.
create or replace function public.rpc_api_fechar(p_chave text, p_op bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ies bigint := privado.api_ies(p_chave, 'agente', 'fechar'); o public.oportunidades; pr public.propostas; t text;
begin
  o := privado.api_op(v_ies, p_op);
  if o.etapa not in ('inscrito','pre_matricula','matricula_comercial') then raise exception 'Sem proposta aprovada: crie a proposta antes de fechar' using errcode = '22023'; end if;
  if o.etapa = 'inscrito' then
    select * into pr from public.propostas where oportunidade_id = o.id and status = 'aprovada' and validade >= now() order by id desc limit 1;
    if not found then raise exception 'Não há proposta aprovada e vigente' using errcode = '22023'; end if;
    update public.oportunidades set etapa = 'pre_matricula', versao = versao + 1 where id = o.id;
    perform privado.auditar(v_ies, 'oportunidade.etapa', 'oportunidade', o.id::text, jsonb_build_object('de', 'inscrito', 'para', 'pre_matricula', 'por', 'agente', 'proposta_id', pr.id));
  end if;
  if (select count(*) from public.auditoria where ies_id = v_ies and acao = 'portal.gerar_acesso' and entidade_id = o.id::text and em > now() - interval '1 day') >= 5 then
    perform privado.erro_http(429, '54000', 'Limite de 5 links por dia para este candidato: transfira para a equipe');
  end if;
  t := privado.emitir_acesso(o.pessoa_id, null);
  perform privado.auditar(v_ies, 'portal.gerar_acesso', 'oportunidade', o.id::text, jsonb_build_object('validade_dias', 90, 'por', 'agente'));
  return jsonb_build_object('oportunidade_id', o.id, 'etapa', case when o.etapa = 'inscrito' then 'pre_matricula' else o.etapa end,
    'caminho_portal', '/portal#' || t, 'validade_dias', 90,
    'orientacao', 'Envie o link somente ao próprio candidato, pelo canal em que ele falou com você. Não peça documentos pela conversa: eles vão pelo portal.');
end $$;

-- Registro da conversa, qualificação, transferência para humano, descadastro, perda e acolhimento.
-- Dados: direcao (entrada|saida), resumo, qualificacao {...}, objecao {categoria, descricao}, transferir {motivo},
-- descadastro (true), perdido {motivo}, acolhimento (true).
create or replace function public.rpc_api_registrar(p_chave text, p_op bigint, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ies bigint := privado.api_ies(p_chave, 'agente', 'registrar'); o public.oportunidades; v_dir text := coalesce(p_dados->>'direcao', 'saida');
  v_res text := trim(coalesce(p_dados->>'resumo', '')); v_q jsonb; v_cat text; v_tipo text; feito text[] := '{}';
begin
  o := privado.api_op(v_ies, p_op);
  if v_dir not in ('entrada','saida') then raise exception 'Direção: entrada ou saida' using errcode = '22023'; end if;
  if length(v_res) > 0 then
    if length(v_res) not between 3 and 1000 then raise exception 'Resumo com 3 a 1000 caracteres' using errcode = '22023'; end if;
    insert into public.interacoes(ies_id, oportunidade_id, tipo, resumo, usuario_id, direcao, autor) values (v_ies, o.id, 'agente_ia', v_res, null, v_dir, 'agente');
    update public.oportunidades set ultima_interacao_em = now() where id = o.id;
    if v_dir = 'saida' then
      update public.tarefas set status = 'concluida', encerrada_em = now(), resultado = 'primeiro contato pelo agente comercial'
       where oportunidade_id = o.id and status = 'aberta' and tipo = 'primeiro_contato';
    end if;
    if o.etapa = 'novo' then
      update public.oportunidades set etapa = 'contato', versao = versao + 1 where id = o.id;
      perform privado.auditar(v_ies, 'oportunidade.etapa', 'oportunidade', o.id::text, jsonb_build_object('de', 'novo', 'para', 'contato', 'por', 'agente'));
    end if;
    feito := feito || 'conversa'::text;
  end if;
  if p_dados ? 'qualificacao' then v_q := privado.aplicar_qualificacao(o.id, p_dados->'qualificacao'); feito := feito || 'qualificacao'::text; end if;
  if p_dados ? 'objecao' then
    v_cat := coalesce(p_dados#>>'{objecao,categoria}', 'outra');
    if v_cat not in ('preco','horario','distancia','documentacao','concorrencia','credibilidade','tempo','familia','outra') then v_cat := 'outra'; end if;
    insert into public.objecoes(ies_id, oportunidade_id, categoria, descricao, registrado_por)
    values (v_ies, o.id, v_cat, left(coalesce(nullif(trim(p_dados#>>'{objecao,descricao}'), ''), 'registrada pelo agente'), 500), null);
    feito := feito || 'objecao'::text;
  end if;
  if p_dados ? 'transferir' then
    if length(coalesce(trim(p_dados#>>'{transferir,motivo}'), '')) < 3 then raise exception 'Motivo da transferência obrigatório' using errcode = '22023'; end if;
    update public.oportunidades set humano_solicitado_em = now() where id = o.id;
    -- tarefa compatível com a etapa; se já houver uma aberta do mesmo tipo, só antecipa o prazo
    v_tipo := case o.etapa when 'novo' then 'primeiro_contato' when 'matricula_comercial' then 'agendamento' else 'follow_up' end;
    update public.tarefas set vence_em = least(vence_em, now() + interval '1 hour')
     where oportunidade_id = o.id and status = 'aberta' and tipo = v_tipo;
    if not found and o.etapa in ('novo','contato','inscrito','pre_matricula','matricula_comercial') then
    insert into public.tarefas(ies_id, oportunidade_id, tipo, canal, responsavel_id, vence_em)
    select v_ies, o.id, v_tipo, case when not p.optout_whatsapp and p.telefone is not null then 'whatsapp' when not p.optout_email and p.email is not null then 'email' else 'telefone' end,
           coalesce(o.responsavel_id, privado.distribuir(v_ies, o.curso_id)), now() + interval '1 hour'
      from public.pessoas p where p.id = o.pessoa_id;
    end if;
    perform privado.auditar(v_ies, 'agente.transferir', 'oportunidade', o.id::text, jsonb_build_object('motivo', left(p_dados#>>'{transferir,motivo}', 300)));
    feito := feito || 'transferencia'::text;
  end if;
  if coalesce((p_dados->>'descadastro')::boolean, false) then
    update public.pessoas set optout_whatsapp = true, optout_email = true where id = o.pessoa_id;
    perform privado.auditar(v_ies, 'titular.optout', 'oportunidade', o.id::text, jsonb_build_object('canais', jsonb_build_array('whatsapp','email'), 'por', 'agente'));
    feito := feito || 'descadastro'::text;
  end if;
  if p_dados ? 'perdido' then
    if o.etapa not in ('novo','contato','inscrito','pre_matricula') then raise exception 'Perda pelo agente só antes da matrícula comercial' using errcode = '22023'; end if;
    if length(coalesce(trim(p_dados#>>'{perdido,motivo}'), '')) < 3 then raise exception 'Motivo da perda obrigatório' using errcode = '22023'; end if;
    update public.oportunidades set etapa = 'perdido', motivo_perda = left(trim(p_dados#>>'{perdido,motivo}'), 300), versao = versao + 1 where id = o.id;
    update public.tarefas set status = 'cancelada', encerrada_em = now(), resultado = 'oportunidade perdida' where oportunidade_id = o.id and status = 'aberta';
    perform privado.auditar(v_ies, 'oportunidade.etapa', 'oportunidade', o.id::text, jsonb_build_object('de', o.etapa, 'para', 'perdido', 'motivo', p_dados#>>'{perdido,motivo}', 'por', 'agente'));
    feito := feito || 'perdido'::text;
  end if;
  if coalesce((p_dados->>'acolhimento')::boolean, false) then
    update public.registros_academicos set acolhido_em = coalesce(acolhido_em, now()) where oportunidade_id = o.id and o.etapa = 'confirmado';
    feito := feito || 'acolhimento'::text;
  end if;
  if cardinality(feito) = 0 then raise exception 'Nada a registrar' using errcode = '22023'; end if;
  perform privado.auditar(v_ies, 'agente.registrar', 'oportunidade', o.id::text, jsonb_build_object('itens', feito, 'direcao', v_dir));
  return jsonb_build_object('oportunidade_id', o.id, 'registrado', feito, 'etapa_comercial', privado.etapa_comercial(o.id), 'proxima_acao', privado.proxima_acao(o.id));
end $$;

-- Fila de trabalho do agente, calculada por regra: quem responder, quem seguir na cadência, matrícula parada e documentos pendentes.
create or replace function public.rpc_api_fila(p_chave text default null, p_limite int default 200)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ies bigint := privado.api_ies(p_chave, 'agente', 'fila');
begin
  return (select coalesce(jsonb_agg(x order by x->>'prioridade', x->>'oportunidade_id'), '[]'::jsonb) from (
    select jsonb_build_object('oportunidade_id', o.id, 'proxima_acao', a, 'etapa_comercial', privado.etapa_comercial(o.id),
             'prioridade', case a->>'tipo' when 'responder' then '1' when 'recuperar_matricula' then '2' when 'cobrar_documentos' then '3' else '4' end) x
      from public.oportunidades o cross join lateral privado.proxima_acao(o.id) a
     where o.ies_id = v_ies and o.etapa in ('novo','contato','inscrito','pre_matricula','matricula_comercial') and o.humano_solicitado_em is null
       and a->>'tipo' in ('responder','cadencia','recuperar_matricula','cobrar_documentos','encerrar')
       and (a->>'quando' is null or (a->>'quando')::timestamptz <= now())
     limit least(greatest(coalesce(p_limite, 200), 1), 500)) f);
end $$;

-- Eventos desde um instante, para o agente retomar o acompanhamento e o CRM externo sincronizar a etapa.
create or replace function public.rpc_api_eventos(p_chave text, p_desde timestamptz)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ies bigint := privado.api_ies(p_chave, 'agente', 'eventos');
begin
  if p_desde is null or p_desde < now() - interval '30 days' then raise exception 'Informe "desde" dos últimos 30 dias' using errcode = '22023'; end if;
  return jsonb_build_object('ate', now(), 'eventos', (select coalesce(jsonb_agg(jsonb_build_object('em', a.em, 'oportunidade_id', a.entidade_id::bigint,
      'evento', case a.acao when 'proposta.decidir' then 'proposta_decidida' when 'documento.revisar' then 'documento_revisado'
                            when 'registro.atualizar' then 'registro_academico' when 'oportunidade.confirmar' then 'matricula_efetivada'
                            when 'matricula.aceite' then 'pre_matricula_confirmada' when 'oportunidade.etapa' then 'etapa' else a.acao end,
      'dados', jsonb_strip_nulls(jsonb_build_object('para', a.dados->>'para', 'status', coalesce(a.dados->>'status', a.dados->>'decisao'),
                 'situacao', a.dados->>'situacao', 'tipo', a.dados->>'tipo',
                 'motivo_recusa', case when a.acao = 'documento.revisar' then (select d.motivo_recusa from public.documentos d where d.id = (a.dados->>'documento_id')::bigint) end)),
      'etapa_comercial', privado.etapa_comercial(a.entidade_id::bigint)) order by a.em, a.id), '[]'::jsonb)
    from (select * from public.auditoria where ies_id = v_ies and entidade = 'oportunidade' and em > p_desde and entidade_id ~ '^\d+$'
            and acao in ('proposta.decidir','documento.revisar','registro.atualizar','oportunidade.confirmar','matricula.aceite','oportunidade.etapa','oportunidade.cancelar')
          order by em, id limit 1000) a));
end $$;

-- ---------------------------------------------------------------- portal: cadastro completo
create or replace function public.rpc_publico_cadastro(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare p public.pessoas; c public.cadastros_candidato;
begin
  p := privado.portal_pessoa(p_token);
  select * into c from public.cadastros_candidato where pessoa_id = p.id;
  return jsonb_build_object('nome', p.nome, 'email', p.email, 'telefone', p.telefone, 'situacao', privado.cadastro_situacao(p.id),
    'formalizacao', (select formalizacao from public.ies where id = p.ies_id),
    'dados', case when c.pessoa_id is null then null else jsonb_build_object('cpf', c.cpf, 'rg', c.rg, 'rg_orgao', c.rg_orgao, 'nascimento', c.nascimento,
      'cep', c.cep, 'logradouro', c.logradouro, 'numero', c.numero, 'complemento', c.complemento, 'bairro', c.bairro, 'cidade', c.cidade, 'uf', c.uf) end);
end $$;

create or replace function public.rpc_publico_salvar_cadastro(p_token text, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare p public.pessoas; v_cpf text := nullif(regexp_replace(coalesce(p_dados->>'cpf', ''), '\D', '', 'g'), '');
  v_cep text := nullif(regexp_replace(coalesce(p_dados->>'cep', ''), '\D', '', 'g'), ''); v_nasc date; v_uf text := upper(nullif(trim(p_dados->>'uf'), ''));
  f text; v text; v_max int;
begin
  p := privado.portal_pessoa(p_token);
  if v_cpf is not null and not privado.cpf_valido(v_cpf) then raise exception 'CPF inválido' using errcode = '22023'; end if;
  if v_cpf is not null and exists (select 1 from public.cadastros_candidato x where x.ies_id = p.ies_id and x.cpf = v_cpf and x.pessoa_id <> p.id) then
    raise exception 'CPF já cadastrado em outro registro: fale com a equipe da instituição' using errcode = '22023'; end if;
  if v_cep is not null and length(v_cep) <> 8 then raise exception 'CEP com 8 dígitos' using errcode = '22023'; end if;
  begin v_nasc := nullif(p_dados->>'nascimento', '')::date; exception when others then raise exception 'Data de nascimento inválida' using errcode = '22023'; end;
  if v_nasc is not null and (v_nasc > current_date - interval '14 years' or v_nasc < current_date - interval '100 years') then
    raise exception 'Data de nascimento fora do intervalo aceito' using errcode = '22023'; end if;
  foreach f in array array['rg','rg_orgao','logradouro','numero','complemento','bairro','cidade'] loop
    v := trim(coalesce(p_dados->>f, ''));
    v_max := (('{"logradouro":150,"complemento":80,"bairro":80,"cidade":80,"numero":15}'::jsonb)->>f)::int;
    if length(v) > coalesce(v_max, 20) then raise exception 'Campo % muito longo', f using errcode = '22023'; end if;
  end loop;
  begin
    insert into public.cadastros_candidato(pessoa_id, ies_id, cpf, rg, rg_orgao, nascimento, cep, logradouro, numero, complemento, bairro, cidade, uf, atualizado_em)
    values (p.id, p.ies_id, v_cpf, nullif(trim(p_dados->>'rg'), ''), nullif(trim(p_dados->>'rg_orgao'), ''), v_nasc, v_cep, nullif(trim(p_dados->>'logradouro'), ''),
            nullif(trim(p_dados->>'numero'), ''), nullif(trim(p_dados->>'complemento'), ''), nullif(trim(p_dados->>'bairro'), ''), nullif(trim(p_dados->>'cidade'), ''), v_uf, now())
    on conflict (pessoa_id) do update set cpf = excluded.cpf, rg = excluded.rg, rg_orgao = excluded.rg_orgao, nascimento = excluded.nascimento, cep = excluded.cep,
      logradouro = excluded.logradouro, numero = excluded.numero, complemento = excluded.complemento, bairro = excluded.bairro, cidade = excluded.cidade,
      uf = excluded.uf, atualizado_em = now();
  exception when check_violation then raise exception 'Confira os campos: algum valor está fora do formato aceito' using errcode = '22023'; end;
  update public.oportunidades set ultima_interacao_em = now() where pessoa_id = p.id and etapa in ('pre_matricula','matricula_comercial');
  perform privado.auditar(p.ies_id, 'portal.cadastro', 'pessoa', p.id::text, jsonb_build_object('situacao', privado.cadastro_situacao(p.id)));
  return jsonb_build_object('situacao', privado.cadastro_situacao(p.id));
end $$;

-- Aceite no portal: na formalização por pré-matrícula, exige o cadastro completo antes da confirmação.
create or replace function privado.aceite_elegivel(p public.pessoas, p_op bigint) returns void
language plpgsql security definer set search_path = '' as $$
declare o public.oportunidades; pr public.propostas;
begin
  select * into o from public.oportunidades where id = p_op and pessoa_id = p.id for update;
  if not found then perform privado.erro_http(404, 'P0002', 'Não encontrado'); end if;
  if exists (select 1 from public.aceites_matricula where oportunidade_id = o.id) then raise exception 'Matrícula já aceita' using errcode = '22023'; end if;
  if o.etapa <> 'pre_matricula' then raise exception 'A matrícula online está disponível na etapa de pré-matrícula' using errcode = '22023'; end if;
  select * into pr from public.propostas where oportunidade_id = o.id and status = 'aprovada' order by id desc limit 1 for update;
  if not found then raise exception 'Não há proposta aprovada para aceitar' using errcode = '22023'; end if;
  if pr.validade < now() then raise exception 'A proposta expirou: fale com a equipe da instituição' using errcode = '22023'; end if;
  if not exists (select 1 from public.contratos_modelo where ies_id = o.ies_id and ativo) then
    raise exception 'Não há contrato publicado pela instituição' using errcode = '22023'; end if;
  if (select formalizacao from public.ies where id = o.ies_id) = 'pre_matricula' and privado.cadastro_situacao(p.id) <> 'completo' then
    raise exception 'Complete seus dados pessoais e endereço antes de confirmar a pré-matrícula' using errcode = '22023'; end if;
end $$;
revoke execute on function privado.aceite_elegivel(public.pessoas, bigint) from public, anon, authenticated;

-- A matrícula comercial abre o registro acadêmico (fila da secretaria).
create or replace function privado.abrir_registro() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.etapa = 'matricula_comercial' and old.etapa is distinct from 'matricula_comercial' then
    insert into public.registros_academicos(oportunidade_id, ies_id) values (new.id, new.ies_id) on conflict (oportunidade_id) do nothing;
  end if;
  return new;
end $$;
revoke execute on function privado.abrir_registro() from public, anon, authenticated;
drop trigger if exists op_abrir_registro on public.oportunidades;
create trigger op_abrir_registro after update of etapa on public.oportunidades for each row execute function privado.abrir_registro();
insert into public.registros_academicos(oportunidade_id, ies_id)
  select id, ies_id from public.oportunidades where etapa in ('matricula_comercial','confirmado') on conflict do nothing;

-- ---------------------------------------------------------------- fila de registro acadêmico e dossiê
create or replace function public.rpc_fila_registro(p_ies bigint, p_situacao text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform privado.autorizar(p_ies, 'registro.ver');
  return jsonb_build_object('formalizacao', (select formalizacao from public.ies where id = p_ies),
    'contagem', (select coalesce(jsonb_object_agg(s, n), '{}'::jsonb) from (select case when o.etapa = 'confirmado' then 'efetivada' else r.situacao end s, count(*) n
                   from public.registros_academicos r join public.oportunidades o on o.id = r.oportunidade_id
                  where r.ies_id = p_ies and o.etapa in ('matricula_comercial','confirmado') and privado.ve_oportunidade(o.id, array['gestor','secretaria','financeiro']) group by 1) x),
    'itens', (select coalesce(jsonb_agg(jsonb_build_object('oportunidade_id', o.id, 'protocolo', lpad(o.id::text, 6, '0'), 'candidato', p.nome,
        'curso', c.nome, 'turno', c.turno, 'modalidade', c.modalidade, 'campus', cp.nome, 'coorte', o.coorte, 'etapa', o.etapa, 'versao', o.versao,
        'situacao', case when o.etapa = 'confirmado' then 'efetivada' else r.situacao end, 'numero_matricula', r.numero_matricula,
        'documentos', privado.docs_resumo(o.id), 'cadastro', privado.cadastro_situacao(p.id),
        'validacoes', jsonb_build_object('documental', o.val_documental, 'financeira', o.val_financeira, 'academica', o.val_academica),
        'desde', coalesce(o.matricula_comercial_em, r.atualizado_em), 'atualizado_em', r.atualizado_em) order by coalesce(o.matricula_comercial_em, r.atualizado_em)), '[]'::jsonb)
      from public.registros_academicos r join public.oportunidades o on o.id = r.oportunidade_id join public.pessoas p on p.id = o.pessoa_id
      join public.cursos c on c.id = o.curso_id join public.campus cp on cp.id = c.campus_id
     where r.ies_id = p_ies and o.etapa in ('matricula_comercial','confirmado') and p.anonimizada_em is null and privado.ve_oportunidade(o.id, array['gestor','secretaria','financeiro'])
       and (p_situacao is null or (case when o.etapa = 'confirmado' then 'efetivada' else r.situacao end) = p_situacao)
       and (o.etapa = 'matricula_comercial' or o.confirmada_em > now() - interval '60 days')));
end $$;

-- Dossiê para o registro no sistema acadêmico: dados pessoais completos (auditado a cada abertura).
create or replace function public.rpc_dossie(p_op bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.oportunidades; p public.pessoas; c public.cursos; k public.cadastros_candidato; r public.registros_academicos;
begin
  select * into o from public.oportunidades where id = p_op;
  if not found then perform privado.erro_http(404, 'P0002', 'Não encontrado'); end if;
  perform privado.autorizar(o.ies_id, 'registro.ver');
  if not privado.ve_oportunidade(p_op, array['gestor','secretaria','financeiro']) then perform privado.erro_http(403, '42501', 'Sem acesso a esta oportunidade'); end if;
  select * into p from public.pessoas where id = o.pessoa_id;
  if p.anonimizada_em is not null then perform privado.erro_http(404, 'P0002', 'Não encontrado'); end if;
  select * into c from public.cursos where id = o.curso_id;
  select * into k from public.cadastros_candidato where pessoa_id = p.id;
  select * into r from public.registros_academicos where oportunidade_id = p_op;
  perform privado.auditar(o.ies_id, 'dossie.ver', 'oportunidade', p_op::text, '{}'::jsonb);
  return jsonb_build_object('protocolo', lpad(o.id::text, 6, '0'), 'oportunidade_id', o.id, 'versao', o.versao, 'etapa', o.etapa,
    'pessoa', jsonb_build_object('nome', p.nome, 'email', p.email, 'telefone', p.telefone, 'base_legal', p.base_legal),
    'cadastro', case when k.pessoa_id is null then null else jsonb_build_object('cpf', k.cpf, 'rg', k.rg, 'rg_orgao', k.rg_orgao, 'nascimento', k.nascimento,
      'cep', k.cep, 'logradouro', k.logradouro, 'numero', k.numero, 'complemento', k.complemento, 'bairro', k.bairro, 'cidade', k.cidade, 'uf', k.uf, 'atualizado_em', k.atualizado_em) end,
    'curso', jsonb_build_object('nome', c.nome, 'turno', c.turno, 'modalidade', c.modalidade, 'campus', (select nome from public.campus where id = c.campus_id),
      'mensalidade_centavos', c.mensalidade_centavos), 'coorte', o.coorte, 'forma_ingresso', o.forma_ingresso,
    'proposta', (select jsonb_build_object('id', x.id, 'desconto_pct', x.desconto_pct, 'valor_final_centavos', x.valor_final_centavos, 'status', x.status,
                   'por_agente', x.criado_por_agente, 'aprovada_por', privado.nome_usuario(x.decidido_por))
                 from public.propostas x where x.oportunidade_id = o.id and x.status in ('aprovada','aceita') order by x.id desc limit 1),
    'bolsas', (select coalesce(jsonb_agg(jsonb_build_object('programa', b.nome, 'percentual', s.percentual, 'status', s.status)), '[]'::jsonb)
                 from public.solicitacoes_bolsa s join public.programas_bolsa b on b.id = s.programa_id where s.oportunidade_id = o.id and s.status in ('aprovada','em_analise')),
    'aceite', (select jsonb_build_object('aceito_em', a.aceito_em, 'evidencia_hash', a.evidencia_hash, 'desistencia_em', a.desistencia_em)
                 from public.aceites_matricula a where a.oportunidade_id = o.id),
    'documentos', privado.checklist(o.id),
    'origem', coalesce(o.origem_lead, jsonb_build_object('canal', p.origem)), 'qualificacao', o.qualificacao,
    'historico', (select coalesce(jsonb_agg(jsonb_build_object('em', i.em, 'tipo', i.tipo, 'direcao', i.direcao, 'autor', i.autor, 'resumo', i.resumo) order by i.em desc), '[]'::jsonb)
                    from (select * from public.interacoes where oportunidade_id = o.id order by em desc limit 20) i),
    'registro', case when r.oportunidade_id is null then null else jsonb_build_object('situacao', r.situacao, 'numero_matricula', r.numero_matricula,
      'observacao', r.observacao, 'atualizado_em', r.atualizado_em, 'atualizado_por', privado.nome_usuario(r.atualizado_por)) end,
    'validacoes', jsonb_build_object('documental', o.val_documental, 'financeira', o.val_financeira, 'academica', o.val_academica),
    'formalizacao', (select formalizacao from public.ies where id = o.ies_id));
end $$;

create or replace function public.rpc_atualizar_registro(p_op bigint, p_situacao text, p_numero text default null, p_observacao text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.oportunidades; r public.registros_academicos; ordem constant text[] := array['aguardando_registro','registrado','contrato_enviado','contrato_assinado'];
  de int; para int;
begin
  select * into o from public.oportunidades where id = p_op;
  if not found then perform privado.erro_http(404, 'P0002', 'Não encontrado'); end if;
  perform privado.autorizar(o.ies_id, 'registro.atualizar');
  if not privado.ve_oportunidade(p_op, array['gestor','secretaria']) then perform privado.erro_http(403, '42501', 'Sem acesso a esta oportunidade'); end if;
  if o.etapa <> 'matricula_comercial' then raise exception 'Registro acadêmico só para matrícula comercial ainda não efetivada' using errcode = '22023'; end if;
  select * into r from public.registros_academicos where oportunidade_id = p_op for update;
  if not found then insert into public.registros_academicos(oportunidade_id, ies_id) values (p_op, o.ies_id) returning * into r; end if;
  de := array_position(ordem, r.situacao); para := array_position(ordem, p_situacao);
  if para is null then raise exception 'Situação inválida' using errcode = '22023'; end if;
  if para > de + 1 then raise exception 'Siga a ordem: % antes de %', ordem[de + 1], p_situacao using errcode = '22023'; end if;
  if para >= 2 and length(coalesce(trim(coalesce(p_numero, r.numero_matricula)), '')) not between 3 and 40 then
    raise exception 'Informe o número de matrícula do sistema acadêmico (3 a 40 caracteres)' using errcode = '22023'; end if;
  if para < de and length(coalesce(trim(p_observacao), '')) < 5 then raise exception 'Para voltar uma situação, explique o motivo' using errcode = '22023'; end if;
  update public.registros_academicos set situacao = p_situacao,
    numero_matricula = case when para = 1 then null else coalesce(nullif(trim(p_numero), ''), numero_matricula) end,
    observacao = coalesce(nullif(trim(p_observacao), ''), observacao), atualizado_por = (select auth.uid()), atualizado_em = now()
   where oportunidade_id = p_op returning * into r;
  perform privado.auditar(o.ies_id, 'registro.atualizar', 'oportunidade', p_op::text, jsonb_build_object('situacao', p_situacao, 'de', ordem[de], 'numero', r.numero_matricula));
  return jsonb_build_object('oportunidade_id', p_op, 'situacao', r.situacao, 'numero_matricula', r.numero_matricula, 'etapa_comercial', privado.etapa_comercial(p_op));
end $$;

-- Confirmação (efetivação): mantém as três validações e, na formalização por pré-matrícula, exige contrato assinado.
create or replace function public.rpc_confirmar(p_op bigint, p_versao int)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.oportunidades; v int; faltam text[];
begin
  o := privado.carregar_op(p_op, array['secretaria','gestor']);
  if o.etapa <> 'matricula_comercial' then raise exception 'Confirmação exige matrícula comercial registrada' using errcode = '22023'; end if;
  faltam := array_remove(array[
    case when not o.val_documental then 'documental' end,
    case when not o.val_financeira then 'financeira' end,
    case when not o.val_academica then 'academica' end], null);
  if cardinality(faltam) > 0 then
    raise exception 'Confirmação incompleta: falta validação %', array_to_string(faltam, ', ') using errcode = '22023';
  end if;
  if (select formalizacao from public.ies where id = o.ies_id) = 'pre_matricula'
     and coalesce((select situacao from public.registros_academicos where oportunidade_id = p_op), '') <> 'contrato_assinado' then
    raise exception 'Confirmação exige o registro no sistema acadêmico e o contrato assinado (fila de registro acadêmico)' using errcode = '22023';
  end if;
  v := privado.exigir_versao(p_op, p_versao);
  update public.oportunidades set etapa = 'confirmado', confirmada_em = now() where id = p_op;
  update public.tarefas set status = 'cancelada', encerrada_em = now(), resultado = 'ingresso confirmado'
   where oportunidade_id = p_op and status = 'aberta';
  perform privado.auditar(o.ies_id, 'oportunidade.confirmar', 'oportunidade', p_op::text, jsonb_build_object('versao', v));
  return jsonb_build_object('id', p_op, 'etapa', 'confirmado', 'versao', v);
end $$;

revoke execute on function privado.api_ies(text, text, text), privado.cadastro_situacao(bigint), privado.docs_resumo(bigint), privado.etapa_comercial(bigint),
  privado.proxima_acao(bigint), privado.score_playbook(bigint), privado.score_oportunidade(bigint), privado.aplicar_qualificacao(bigint, jsonb),
  privado.api_op(bigint, bigint), privado.autonomia_agente(bigint, bigint), privado.conceder_publico() from public, anon, authenticated;
revoke execute on all functions in schema public from public, anon;
grant execute on function public.rpc_criar_chave_integracao(bigint, text, text[]), public.rpc_revogar_chave_integracao(bigint), public.rpc_agente(bigint),
  public.rpc_configurar_agente(bigint, jsonb), public.rpc_salvar_ficha_curso(bigint, jsonb), public.rpc_qualificar(bigint, jsonb),
  public.rpc_fila_registro(bigint, text), public.rpc_dossie(bigint), public.rpc_atualizar_registro(bigint, text, text, text), public.rpc_confirmar(bigint, int) to authenticated;
select privado.conceder_publico();
