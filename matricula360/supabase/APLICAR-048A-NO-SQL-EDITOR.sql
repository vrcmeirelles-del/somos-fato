-- Matrícula 360° — migração 48 (vendedor externo e comissões), PARTE A de 2: papel, tabelas, regras de comissão e link público.
-- Para o SQL Editor do projeto jbimijcvvekomovodfze. Requer as migrações anteriores (até a 047).
-- CONFIRA o projeto na URL antes de executar. Idempotente. Transação única. A última linha deve ser commit;
begin;
do $pre$
begin
  if to_regclass('public.vertice_student_registry') is not null then
    raise exception 'PROJETO ERRADO: este é o banco da Vértice. Abra o projeto jbimijcvvekomovodfze (Matrícula 360°) e rode de novo.';
  end if;
  if to_regclass('public.matriz_permissoes') is null or to_regclass('public.oportunidades') is null then
    raise exception 'PROJETO ERRADO ou banco vazio: não achei as tabelas do Matrícula 360°. Confira se a URL contém jbimijcvvekomovodfze.';
  end if;
  if to_regclass('public.vertice_alunos_eventos') is null then
    raise exception 'Falta a migração 47: aplique antes 047A e 047B.';
  end if;
  if to_regclass('public.wa_conversas') is null then
    raise exception 'Falta a migração 46: aplique antes 046A, 046B e 046C.';
  end if;
end $pre$;
-- Matrícula 360° — migração 48: vendedor externo, link pessoal de matrícula e comissões de valor fixo.
--   * Decisão do responsável (07/12/2026): o vendedor externo recebe um link pessoal; o candidato se inscreve por ele (ou o
--     vendedor o cadastra) e a matrícula fica atribuída a esse vendedor. Efetivada a matrícula (documentação validada), a
--     comissão entra no extrato do vendedor. Valor fixo por categoria, não percentual (pós R$ 150, graduação presencial
--     R$ 150, EAD R$ 75; semipresencial conta como EAD), com tabela versionada e valor congelado na efetivação.
--   * Ciclo: carência (prazo de arrependimento, 7 dias) → a pagar → paga (o financeiro registra data e referência da NF/RPA;
--     o pagamento acontece fora do sistema). Cancelada a matrícula na carência, a comissão cai; já paga e desfeita em até
--     30 dias da efetivação, nasce um estorno (lançamento negativo) descontado no próximo pagamento.
--   * Candidato que já estava em atendimento (oportunidade ativa nos últimos 90 dias, ou a mesma pessoa/curso/período) entra
--     como "disputa": o gestor decide a atribuição. Sem decisão, não há comissão.
--   * Papel novo "vendedor_externo" (convite do gestor, abrangência da instituição). Não enxerga o CRM: só os próprios
--     candidatos (nome, curso, etapa, documentos entregues ou pendentes) e as próprias comissões. Sem CPF, sem conteúdo de
--     documento, sem desconto, sem validação.
--   * Corrige falha antiga: a regra de papéis da tabela de escopos tinha sido removida junto com a regra do coordenador
--     (migração 11). Volta a valer, já com o papel novo.
--   * Nasce desligado. Ligar exige formulário de base (curso, período, termo de consentimento), os três valores da tabela e a
--     declaração do gestor de que a relação com os vendedores está formalizada [Não verificado: representação comercial
--     (Lei 4.886/1965) ou prestação de serviço, emissão de NF/RPA e risco de vínculo de emprego a validar com o jurídico].
--   * Playbook §28: comissão não pode estimular matrícula inadequada; a disputa e a carência existem para isso.
-- Idempotente.

insert into public.matriz_permissoes(operacao, modulo, descricao, papeis, abrangencia_minima, rpc) values
  ('comissoes.ver',        'Conversão e Matrículas', 'Ver vendedores externos, disputas de atribuição e comissões', array['gestor','financeiro','reitoria'], 'ies', 'rpc_comissoes'),
  ('comissoes.configurar', 'Governança Institucional', 'Ligar o link de vendedores, definir a tabela de comissões e gerir vendedores', array['gestor'], 'ies', 'rpc_comissoes_configurar'),
  ('comissoes.pagar',      'Conversão e Matrículas', 'Registrar o pagamento de comissões (data e referência da NF/RPA)', array['gestor','financeiro'], 'ies', 'rpc_comissoes_pagar'),
  ('vendas.decidir',       'Conversão e Matrículas', 'Decidir a atribuição de candidato em disputa com vendedor externo', array['gestor'], 'ies', 'rpc_venda_decidir')
on conflict (operacao) do update set modulo = excluded.modulo, descricao = excluded.descricao, papeis = excluded.papeis,
  abrangencia_minima = excluded.abrangencia_minima, rpc = excluded.rpc;

-- ---------------------------------------------------------------- papel vendedor_externo
do $$ begin
  alter table public.convites drop constraint if exists convites_papel_check;
  alter table public.convites add constraint convites_papel_check
    check (papel in ('gestor','reitoria','coordenador','comercial','secretaria','financeiro','vendedor_externo'));
  alter table public.convites drop constraint if exists convite_vendedor;
  alter table public.convites add constraint convite_vendedor check (papel <> 'vendedor_externo' or abrangencia = 'ies');
  alter table public.escopos drop constraint if exists escopos_papel_check;
  alter table public.escopos add constraint escopos_papel_check
    check (papel in ('gestor','reitoria','coordenador','comercial','secretaria','financeiro','vendedor_externo')) not valid;
  begin
    alter table public.escopos validate constraint escopos_papel_check;
  exception when check_violation then raise notice 'Há escopos com papel fora da lista: a regra vale para os novos; revise os antigos';
  end;
  alter table public.escopos drop constraint if exists escopo_vendedor;
  alter table public.escopos add constraint escopo_vendedor check (papel <> 'vendedor_externo' or abrangencia = 'ies');
end $$;

-- O vendedor externo não "vê a instituição": as RPCs gerais (estrutura, CRM, relatórios) continuam fechadas para ele.
create or replace function privado.ve_ies(p_ies bigint) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.escopos e
      join public.usuarios u on u.id = e.usuario_id
      join public.ies i on i.id = e.ies_id
    where e.usuario_id = (select auth.uid()) and e.revogado_em is null and u.revogado_em is null
      and i.status = 'ativa' and e.ies_id = p_ies and e.papel <> 'vendedor_externo'
  );
$$;

-- ---------------------------------------------------------------- tabelas
create table if not exists public.vendas_config (
  ies_id bigint primary key references public.ies(id),
  ativo boolean not null default false,
  formulario_id bigint references public.formularios(id),
  dias_disputa int not null default 90 check (dias_disputa between 0 and 365),
  dias_carencia int not null default 7 check (dias_carencia between 7 and 60),
  dias_estorno int not null default 30 check (dias_estorno between 0 and 180),
  contrato_declarado_por uuid references public.usuarios(id),
  contrato_declarado_em timestamptz,
  atualizado_em timestamptz not null default now(),
  constraint vendas_config_ativa check (not ativo or (formulario_id is not null and contrato_declarado_em is not null))
);

create table if not exists public.comissao_tabela (
  id bigint generated always as identity primary key,
  ies_id bigint not null references public.ies(id),
  categoria text not null check (categoria in ('pos','graduacao_presencial','graduacao_ead')),
  valor_centavos int not null check (valor_centavos between 0 and 10000000),
  vigente_desde date not null,
  criado_por uuid references public.usuarios(id),
  criado_em timestamptz not null default now(),
  unique (ies_id, categoria, vigente_desde)
);

create table if not exists public.vendedores (
  id bigint generated always as identity primary key,
  ies_id bigint not null references public.ies(id),
  usuario_id uuid references public.usuarios(id),
  codigo text not null unique check (codigo ~ '^[a-z0-9-]{6,40}$'),
  nome text not null check (length(nome) between 2 and 120),
  regiao text check (length(regiao) <= 80),
  ativo boolean not null default true,
  criado_em timestamptz not null default now(),
  unique (ies_id, usuario_id)
);

create table if not exists public.vendas_externas (
  oportunidade_id bigint primary key references public.oportunidades(id) on delete cascade,
  ies_id bigint not null references public.ies(id),
  vendedor_id bigint not null references public.vendedores(id),
  origem text not null check (origem in ('link_aluno','vendedor','demonstracao')),
  situacao text not null check (situacao in ('atribuida','disputa','recusada')),
  motivo text check (length(motivo) <= 300),
  criado_em timestamptz not null default now(),
  decidido_por uuid references public.usuarios(id),
  decidido_em timestamptz
);
create index if not exists vendas_externas_vendedor on public.vendas_externas(vendedor_id, criado_em);
create index if not exists vendas_externas_ies on public.vendas_externas(ies_id, situacao);

create table if not exists public.comissoes (
  id bigint generated always as identity primary key,
  ies_id bigint not null references public.ies(id),
  vendedor_id bigint not null references public.vendedores(id),
  oportunidade_id bigint references public.oportunidades(id) on delete set null,
  tipo text not null check (tipo in ('comissao','estorno')),
  categoria text not null check (categoria in ('pos','graduacao_presencial','graduacao_ead')),
  valor_centavos int not null,
  situacao text not null check (situacao in ('carencia','a_pagar','paga','cancelada')),
  efetivada_em timestamptz not null,
  liberada_em timestamptz not null,
  paga_em date,
  pagamento_ref text check (length(pagamento_ref) between 3 and 120),
  paga_por uuid references public.usuarios(id),
  pagamento_registrado_em timestamptz,
  cancelada_em timestamptz,
  motivo text check (length(motivo) <= 300),
  estorno_de bigint references public.comissoes(id),
  criado_em timestamptz not null default now(),
  constraint comissao_tipo check ((tipo = 'comissao' and valor_centavos >= 0 and estorno_de is null)
                               or (tipo = 'estorno' and valor_centavos <= 0 and estorno_de is not null)),
  constraint comissao_paga check (situacao <> 'paga' or (paga_em is not null and pagamento_ref is not null))
);
create unique index if not exists comissao_aberta_unica on public.comissoes(oportunidade_id) where tipo = 'comissao' and situacao in ('carencia','a_pagar');
create unique index if not exists comissao_estorno_unico on public.comissoes(estorno_de) where tipo = 'estorno';
create index if not exists comissoes_ies on public.comissoes(ies_id, situacao);
create index if not exists comissoes_vendedor on public.comissoes(vendedor_id, criado_em);

do $$ declare t text; begin
  foreach t in array array['vendas_config','comissao_tabela','vendedores','vendas_externas','comissoes'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'privado' and p.proname = 'mfa_ok') then
      execute format('drop policy if exists mfa_obrigatorio on public.%I; create policy mfa_obrigatorio on public.%I as restrictive for all to authenticated using ((select privado.mfa_ok()))', t, t);
    end if;
  end loop;
end $$;

-- ---------------------------------------------------------------- regras
-- Categoria pela natureza do curso: pós; graduação presencial; EAD e semipresencial juntos.
create or replace function privado.vc_categoria(p_curso bigint) returns text
language sql stable security definer set search_path = '' as $$
  select case when c.nivel = 'pos' then 'pos' when c.modalidade = 'presencial' then 'graduacao_presencial' else 'graduacao_ead' end
    from public.cursos c where c.id = p_curso
$$;

-- Valor vigente na data da efetivação (na falta, o mais antigo cadastrado).
create or replace function privado.vc_valor(p_ies bigint, p_cat text, p_data date) returns int
language sql stable security definer set search_path = '' as $$
  select coalesce(
    (select valor_centavos from public.comissao_tabela where ies_id = p_ies and categoria = p_cat and vigente_desde <= p_data order by vigente_desde desc, id desc limit 1),
    (select valor_centavos from public.comissao_tabela where ies_id = p_ies and categoria = p_cat order by vigente_desde, id limit 1))
$$;

create or replace function privado.vc_vigentes(p_ies bigint) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('pos', privado.vc_valor(p_ies, 'pos', current_date), 'graduacao_presencial', privado.vc_valor(p_ies, 'graduacao_presencial', current_date),
                            'graduacao_ead', privado.vc_valor(p_ies, 'graduacao_ead', current_date))
$$;

-- Passada a carência com a matrícula ainda efetivada, a comissão fica a pagar (avaliado na leitura).
create or replace function privado.vc_liberar(p_ies bigint) returns int
language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  update public.comissoes c set situacao = 'a_pagar'
   where c.ies_id = p_ies and c.situacao = 'carencia' and c.liberada_em <= now()
     and exists (select 1 from public.oportunidades o where o.id = c.oportunidade_id and o.etapa = 'confirmado');
  get diagnostics n = row_count;
  return n;
end $$;

-- Lança a comissão de uma matrícula efetivada e atribuída (uma por matrícula; nova só depois de estorno).
create or replace function privado.vc_lancar(p_op bigint) returns bigint
language plpgsql security definer set search_path = '' as $$
declare o public.oportunidades; v public.vendas_externas; cfg public.vendas_config; cat text; val int; t timestamptz; lib timestamptz; v_id bigint;
begin
  select * into o from public.oportunidades where id = p_op;
  if not found or o.etapa <> 'confirmado' then return null; end if;
  select * into v from public.vendas_externas where oportunidade_id = p_op and situacao = 'atribuida';
  if not found then return null; end if;
  if exists (select 1 from public.comissoes c where c.oportunidade_id = p_op and c.tipo = 'comissao'
              and (c.situacao in ('carencia','a_pagar') or (c.situacao = 'paga' and not exists (select 1 from public.comissoes e where e.estorno_de = c.id)))) then
    return null;
  end if;
  select * into cfg from public.vendas_config where ies_id = o.ies_id;
  cat := privado.vc_categoria(o.curso_id);
  t := coalesce(o.confirmada_em, now());
  val := privado.vc_valor(o.ies_id, cat, (t at time zone 'America/Sao_Paulo')::date);
  lib := greatest(t + make_interval(days => coalesce(cfg.dias_carencia, 7)),
                  coalesce((select max(a.arrependimento_ate) from public.aceites_matricula a where a.oportunidade_id = p_op), t));
  insert into public.comissoes(ies_id, vendedor_id, oportunidade_id, tipo, categoria, valor_centavos, situacao, efetivada_em, liberada_em, motivo)
  values (o.ies_id, v.vendedor_id, p_op, 'comissao', cat, coalesce(val, 0), case when lib <= now() then 'a_pagar' else 'carencia' end, t, lib,
          case when val is null then 'Sem valor na tabela de comissões para esta categoria: revise antes de pagar' end)
  returning id into v_id;
  perform privado.auditar(o.ies_id, 'comissao.lancar', 'oportunidade', p_op::text,
    jsonb_build_object('comissao_id', v_id, 'vendedor_id', v.vendedor_id, 'categoria', cat, 'valor_centavos', coalesce(val, 0), 'liberada_em', lib));
  return v_id;
end $$;

-- Matrícula desfeita: comissão em aberto cai; paga dentro do prazo gera estorno.
create or replace function privado.vc_reverter(p_op bigint, p_motivo text) returns void
language plpgsql security definer set search_path = '' as $$
declare c public.comissoes; dias int; v_id bigint;
begin
  for c in select * from public.comissoes where oportunidade_id = p_op and tipo = 'comissao' and situacao <> 'cancelada' for update loop
    if c.situacao in ('carencia','a_pagar') then
      update public.comissoes set situacao = 'cancelada', cancelada_em = now(), motivo = left(coalesce(p_motivo, 'Matrícula desfeita'), 300) where id = c.id;
      perform privado.auditar(c.ies_id, 'comissao.cancelar', 'oportunidade', p_op::text, jsonb_build_object('comissao_id', c.id, 'automatico', true));
    elsif c.situacao = 'paga' and not exists (select 1 from public.comissoes e where e.estorno_de = c.id) then
      select coalesce(dias_estorno, 30) into dias from public.vendas_config where ies_id = c.ies_id;
      if now() <= c.efetivada_em + make_interval(days => coalesce(dias, 30)) then
        insert into public.comissoes(ies_id, vendedor_id, oportunidade_id, tipo, categoria, valor_centavos, situacao, efetivada_em, liberada_em, estorno_de, motivo)
        values (c.ies_id, c.vendedor_id, p_op, 'estorno', c.categoria, -c.valor_centavos, 'a_pagar', c.efetivada_em, now(), c.id,
                left('Estorno: ' || coalesce(p_motivo, 'matrícula desfeita'), 300)) returning id into v_id;
        perform privado.auditar(c.ies_id, 'comissao.estornar', 'oportunidade', p_op::text, jsonb_build_object('comissao_id', c.id, 'estorno_id', v_id, 'valor_centavos', -c.valor_centavos));
      end if;
    end if;
  end loop;
end $$;

create or replace function privado.vc_gatilho_op() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.etapa is not distinct from old.etapa then return null; end if;
  if new.etapa = 'confirmado' then perform privado.vc_lancar(new.id);
  elsif old.etapa = 'confirmado' then perform privado.vc_reverter(new.id, coalesce(nullif(trim(new.motivo_cancelamento), ''), 'Matrícula desfeita'));
  end if;
  return null;
end $$;
drop trigger if exists vendas_comissao_op on public.oportunidades;
create trigger vendas_comissao_op after update of etapa on public.oportunidades for each row execute function privado.vc_gatilho_op();

-- Vendedor do usuário logado (cria o cadastro com código de link no primeiro acesso).
create or replace function privado.vc_vendedor(p_ies bigint) returns public.vendedores
language plpgsql security definer set search_path = '' as $$
declare eu uuid := privado.exigir_usuario(); v_ies bigint; v public.vendedores;
begin
  select e.ies_id into v_ies from public.escopos e join public.ies i on i.id = e.ies_id
   where e.usuario_id = eu and e.papel = 'vendedor_externo' and e.revogado_em is null and i.status = 'ativa' and (p_ies is null or e.ies_id = p_ies)
   order by e.ies_id limit 1;
  if v_ies is null then perform privado.erro_http(404, 'P0002', 'Não encontrado'); end if;
  select * into v from public.vendedores where ies_id = v_ies and usuario_id = eu;
  if not found then
    insert into public.vendedores(ies_id, usuario_id, codigo, nome)
    values (v_ies, eu, left(privado.novo_token(), 10), coalesce((select nome from public.usuarios where id = eu), 'Vendedor')) returning * into v;
    perform privado.auditar(v_ies, 'vendedor.criar', 'vendedor', v.id::text, jsonb_build_object('codigo', v.codigo));
  end if;
  return v;
end $$;

-- Cadastro atribuído ao vendedor (pelo link ou pelo próprio vendedor). Valida, deduplica e decide atribuição ou disputa.
create or replace function privado.vc_registrar(v public.vendedores, f public.formularios, p_dados jsonb, p_origem text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_email text := nullif(lower(trim(p_dados->>'email')), ''); v_tel text := nullif(regexp_replace(coalesce(p_dados->>'telefone', ''), '\D', '', 'g'), '');
  v_curso bigint := nullif(p_dados->>'curso_id', '')::bigint; v_nome text := trim(coalesce(p_dados->>'nome', '')); cfg public.vendas_config;
  v_pessoa public.pessoas; v_op public.oportunidades; v_resp uuid; v_canal text; v_sla int; v_token text; v_sit text := 'atribuida'; v_motivo text;
begin
  if length(v_nome) not between 3 and 120 then raise exception 'Informe o nome completo' using errcode = '22023'; end if;
  if v_email is null or v_email !~ '^[^\s@]+@[^\s@]+\.[^\s@]+$' then raise exception 'Informe um e-mail válido' using errcode = '22023'; end if;
  if v_tel is not null and length(v_tel) not between 10 and 13 then raise exception 'Telefone inválido' using errcode = '22023'; end if;
  if v_curso is null or not (v_curso = any (f.cursos)) then raise exception 'Escolha um dos cursos oferecidos' using errcode = '22023'; end if;
  select * into cfg from public.vendas_config where ies_id = v.ies_id;

  select * into v_pessoa from public.pessoas where ies_id = v.ies_id and ((email is not null and email = v_email) or (v_tel is not null and telefone = v_tel)) limit 1 for update;
  if found then
    if p_origem = 'link_aluno' then
      update public.pessoas set consentimento_versao = f.versao_consentimento, consentimento_em = now(), consentimento_hash = encode(sha256(convert_to(f.texto_consentimento, 'UTF8')), 'hex')
       where id = v_pessoa.id and anonimizada_em is null;
    end if;
    select * into v_op from public.oportunidades where pessoa_id = v_pessoa.id and curso_id = v_curso and coorte = f.coorte;
    if found then
      if exists (select 1 from public.vendas_externas where oportunidade_id = v_op.id) then
        return jsonb_build_object('oportunidade_id', v_op.id, 'situacao', null, 'duplicada', true);
      end if;
      insert into public.vendas_externas(oportunidade_id, ies_id, vendedor_id, origem, situacao, motivo)
      values (v_op.id, v.ies_id, v.id, p_origem, 'disputa', 'Já havia oportunidade deste candidato para o mesmo curso e período');
      perform privado.auditar(v.ies_id, 'venda.registrar', 'oportunidade', v_op.id::text, jsonb_build_object('vendedor_id', v.id, 'origem', p_origem, 'situacao', 'disputa'));
      return jsonb_build_object('oportunidade_id', v_op.id, 'situacao', 'disputa', 'duplicada', true);
    end if;
    if exists (select 1 from public.oportunidades o where o.pessoa_id = v_pessoa.id
                and o.etapa in ('novo','contato','inscrito','pre_matricula','matricula_comercial')
                and greatest(o.criado_em, coalesce(o.ultima_interacao_em, o.criado_em)) > now() - make_interval(days => coalesce(cfg.dias_disputa, 90))) then
      v_sit := 'disputa'; v_motivo := 'Candidato já estava em atendimento nos últimos ' || coalesce(cfg.dias_disputa, 90) || ' dias';
    end if;
  else
    insert into public.pessoas(ies_id, nome, email, telefone, base_legal, origem, consentimento_versao, consentimento_em, consentimento_hash)
    values (v.ies_id, v_nome, v_email, v_tel, case when p_origem = 'link_aluno' then 'consentimento' else 'procedimentos_preliminares_contrato' end,
            left('vendedor externo: ' || v.codigo, 80),
            case when p_origem = 'link_aluno' then f.versao_consentimento end, case when p_origem = 'link_aluno' then now() end,
            case when p_origem = 'link_aluno' then encode(sha256(convert_to(f.texto_consentimento, 'UTF8')), 'hex') end)
    returning * into v_pessoa;
    v_token := privado.emitir_acesso(v_pessoa.id, case when p_origem = 'vendedor' then v.usuario_id end);
  end if;
  v_resp := privado.distribuir(v.ies_id, v_curso);
  insert into public.oportunidades(ies_id, curso_id, pessoa_id, forma_ingresso, coorte, responsavel_id, campanha_id, origem_lead)
  values (v.ies_id, v_curso, v_pessoa.id, case when (select nivel from public.cursos where id = v_curso) = 'pos' then 'pos_graduacao' else f.forma_ingresso end,
          f.coorte, v_resp, f.campanha_id, jsonb_build_object('canal', 'vendedor_externo', 'referencia', 'vendedor:' || v.codigo))
  returning * into v_op;
  v_canal := case when not v_pessoa.optout_whatsapp and v_pessoa.telefone is not null then 'whatsapp'
                  when not v_pessoa.optout_email and v_pessoa.email is not null then 'email'
                  when not v_pessoa.optout_telefone and v_pessoa.telefone is not null then 'telefone' end;
  if v_canal is not null then
    select sla_horas into v_sla from public.ies where id = v.ies_id;
    insert into public.tarefas(ies_id, oportunidade_id, tipo, canal, responsavel_id, vence_em) values (v.ies_id, v_op.id, 'primeiro_contato', v_canal, v_resp, now() + make_interval(hours => v_sla));
  end if;
  insert into public.vendas_externas(oportunidade_id, ies_id, vendedor_id, origem, situacao, motivo) values (v_op.id, v.ies_id, v.id, p_origem, v_sit, v_motivo);
  perform privado.auditar(v.ies_id, 'oportunidade.criar', 'oportunidade', v_op.id::text,
    jsonb_build_object('curso_id', v_curso, 'coorte', f.coorte, 'origem', case when p_origem = 'link_aluno' then 'link do vendedor externo' else 'cadastro do vendedor externo' end,
                       'vendedor_id', v.id, 'venda', v_sit, 'formulario_id', f.id, 'responsavel_id', v_resp));
  return jsonb_build_object('oportunidade_id', v_op.id, 'situacao', v_sit, 'duplicada', false, 'token', v_token);
end $$;

-- Link ativo: vendedor ativo, instituição ativa, recurso ligado e formulário de base ativo.
create or replace function privado.vc_link(p_codigo text, out v public.vendedores, out f public.formularios)
language plpgsql stable security definer set search_path = '' as $$
begin
  select * into v from public.vendedores where codigo = lower(trim(coalesce(p_codigo, ''))) and ativo;
  if not found or not exists (select 1 from public.ies where id = v.ies_id and status = 'ativa')
     or not exists (select 1 from public.vendas_config where ies_id = v.ies_id and ativo) then
    perform privado.erro_http(404, 'P0002', 'Link não encontrado');
  end if;
  select fo.* into f from public.formularios fo join public.vendas_config c on c.formulario_id = fo.id where c.ies_id = v.ies_id and fo.ativo;
  if not found then perform privado.erro_http(404, 'P0002', 'Link não encontrado'); end if;
end $$;

-- ---------------------------------------------------------------- público: página do link
create or replace function public.rpc_publico_vendedor(p_codigo text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare r record;
begin
  r := privado.vc_link(p_codigo);
  return jsonb_build_object('vendedor', split_part((r.v).nome, ' ', 1), 'instituicao', (select nome from public.ies where id = (r.v).ies_id),
    'titulo', (r.f).titulo, 'coorte', (r.f).coorte, 'pede_telefone', (r.f).pede_telefone,
    'texto_consentimento', (r.f).texto_consentimento, 'versao_consentimento', (r.f).versao_consentimento,
    'cursos', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'nome', c.nome, 'turno', c.turno, 'modalidade', c.modalidade, 'nivel', c.nivel, 'campus', cp.nome) order by c.nome), '[]'::jsonb)
               from public.cursos c left join public.campus cp on cp.id = c.campus_id where c.id = any ((r.f).cursos)));
end $$;

create or replace function public.rpc_publico_inscrever_vendedor(p_codigo text, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r record; v_origem text := privado.origem_hash(); v_email text := nullif(lower(trim(p_dados->>'email')), ''); v_ehash text; res jsonb;
  neutra constant jsonb := jsonb_build_object('status', 'recebida', 'mensagem', 'Inscrição recebida. A equipe da instituição entrará em contato.');
begin
  r := privado.vc_link(p_codigo);
  v_ehash := case when v_email is null then null else encode(sha256(convert_to(v_email, 'UTF8')), 'hex') end;
  if coalesce(p_dados->>'site', '') <> '' then
    insert into public.inscricoes_publicas(formulario_id, ies_id, origem_hash, resultado) values ((r.f).id, (r.v).ies_id, v_origem, 'isca');
    return neutra;
  end if;
  if coalesce((p_dados->>'tempo_ms')::bigint, 0) < 3000 then
    insert into public.inscricoes_publicas(formulario_id, ies_id, origem_hash, resultado) values ((r.f).id, (r.v).ies_id, v_origem, 'rapida');
    raise exception 'Preenchimento muito rápido. Revise os dados e envie novamente.' using errcode = '22023';
  end if;
  if (select count(*) from public.inscricoes_publicas where origem_hash = v_origem and criado_em > now() - interval '10 minutes') >= 5
     or (select count(*) from public.inscricoes_publicas where formulario_id = (r.f).id and criado_em > now() - interval '1 hour') >= 300
     or (v_ehash is not null and (select count(*) from public.inscricoes_publicas where email_hash = v_ehash and criado_em > now() - interval '1 day') >= 3)
     or (select count(*) from public.vendas_externas where vendedor_id = (r.v).id and criado_em > now() - interval '1 hour') >= 60 then
    insert into public.inscricoes_publicas(formulario_id, ies_id, origem_hash, email_hash, resultado) values ((r.f).id, (r.v).ies_id, v_origem, v_ehash, 'limite');
    perform privado.erro_http(429, '54000', 'Muitas tentativas. Aguarde alguns minutos.');
  end if;
  if coalesce((p_dados->>'aceite')::boolean, false) is not true or coalesce((p_dados->>'versao_consentimento')::int, -1) <> (r.f).versao_consentimento then
    raise exception 'É preciso aceitar o termo de consentimento vigente' using errcode = '22023';
  end if;
  res := privado.vc_registrar(r.v, r.f, p_dados, 'link_aluno');
  insert into public.inscricoes_publicas(formulario_id, ies_id, origem_hash, email_hash, resultado, oportunidade_id)
  values ((r.f).id, (r.v).ies_id, v_origem, v_ehash, case when (res->>'duplicada')::boolean then 'duplicada' else 'criada' end, (res->>'oportunidade_id')::bigint);
  return neutra || case when res->>'token' is not null then jsonb_build_object('portal', res->>'token') else '{}'::jsonb end;
end $$;

-- permissões desta parte
do $$ declare f record; begin
  for f in select p.oid::regprocedure a from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'privado' and p.proname = any (array['ve_ies', 'vc_categoria', 'vc_valor', 'vc_vigentes', 'vc_liberar', 'vc_lancar', 'vc_reverter', 'vc_gatilho_op', 'vc_vendedor', 'vc_registrar', 'vc_link']) loop
    execute format('revoke execute on function %s from public, anon', f.a);
  end loop;
end $$;
revoke execute on all functions in schema public from public, anon;
do $$ declare f record; begin
  for f in select p.oid::regprocedure a from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname = any (array['']) loop
    execute format('grant execute on function %s to authenticated', f.a);
  end loop;
end $$;
select privado.conceder_publico();

select 'OK: parte A da migração 48 aplicada. Agora rode a 048B.' as resultado;

commit;
