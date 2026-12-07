-- Matrícula 360° — migração 37, PARTE A de 2: agente comercial, entrada de leads, pré-matrícula e fila de registro acadêmico.
-- Para o SQL Editor do projeto jbimijcvvekomovodfze. Requer as migrações anteriores (até a 036).
-- CONFIRA o projeto na URL antes de executar. Idempotente. Transação única. A última linha deve ser commit;
begin;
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

revoke execute on function privado.api_ies(text, text, text), privado.cadastro_situacao(bigint), privado.docs_resumo(bigint), privado.etapa_comercial(bigint),
  privado.proxima_acao(bigint), privado.score_playbook(bigint), privado.score_oportunidade(bigint), privado.aplicar_qualificacao(bigint, jsonb),
  privado.autonomia_agente(bigint, bigint), privado.conceder_publico() from public, anon, authenticated;
revoke execute on all functions in schema public from public, anon;
grant execute on function public.rpc_criar_chave_integracao(bigint, text, text[]), public.rpc_revogar_chave_integracao(bigint), public.rpc_agente(bigint),
  public.rpc_configurar_agente(bigint, jsonb), public.rpc_salvar_ficha_curso(bigint, jsonb), public.rpc_qualificar(bigint, jsonb) to authenticated;
select privado.conceder_publico();

commit;
