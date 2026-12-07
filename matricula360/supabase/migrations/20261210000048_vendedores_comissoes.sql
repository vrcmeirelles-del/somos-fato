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

-- ---------------------------------------------------------------- área do vendedor
create or replace function public.rpc_vendedor_cadastrar(p_ies bigint, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.vendedores; r record; res jsonb; d jsonb := coalesce(p_dados, '{}'::jsonb);
begin
  v := privado.vc_vendedor(p_ies);
  if not v.ativo then raise exception 'Seu cadastro de vendedor está suspenso. Fale com a instituição.' using errcode = '42501'; end if;
  r := privado.vc_link(v.codigo);
  if coalesce((d->>'autorizado_pelo_candidato')::boolean, false) is not true then
    raise exception 'Confirme que o candidato autorizou o cadastro e está ciente do contato da instituição' using errcode = '22023';
  end if;
  if (select count(*) from public.vendas_externas where vendedor_id = v.id and criado_em > now() - interval '1 hour') >= 30 then
    perform privado.erro_http(429, '54000', 'Limite de cadastros por hora atingido. Aguarde alguns minutos.');
  end if;
  res := privado.vc_registrar(v, r.f, d, 'vendedor');
  perform privado.auditar(v.ies_id, 'vendedor.cadastrar', 'oportunidade', res->>'oportunidade_id', jsonb_build_object('vendedor_id', v.id, 'situacao', res->>'situacao', 'duplicada', res->'duplicada'));
  return jsonb_build_object('situacao', coalesce(res->>'situacao', 'ja_atribuida'), 'portal', res->>'token',
    'mensagem', case when res->>'situacao' = 'atribuida' then 'Cadastro feito e atribuído a você.'
                     when res->>'situacao' = 'disputa' then 'O candidato já estava em atendimento na instituição. O gestor vai decidir a atribuição.'
                     else 'Este candidato já está atribuído a um vendedor.' end,
    'aviso', case when res->>'token' is not null then 'Entregue o link do portal ao candidato agora: ele não será exibido de novo. O portal é do candidato; não o use por ele.' end);
end $$;

create or replace function public.rpc_vendedor_painel(p_ies bigint default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.vendedores; cfg public.vendas_config;
begin
  v := privado.vc_vendedor(p_ies);
  perform privado.vc_liberar(v.ies_id);
  select * into cfg from public.vendas_config where ies_id = v.ies_id;
  return jsonb_build_object(
    'vendedor', jsonb_build_object('id', v.id, 'nome', v.nome, 'codigo', v.codigo, 'ativo', v.ativo, 'regiao', v.regiao),
    'ies_id', v.ies_id, 'instituicao', (select nome from public.ies where id = v.ies_id),
    'link_ativo', v.ativo and coalesce(cfg.ativo, false),
    'valores', privado.vc_vigentes(v.ies_id), 'dias_carencia', coalesce(cfg.dias_carencia, 7),
    'cursos', case when coalesce(cfg.ativo, false) then (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'nome', c.nome, 'modalidade', c.modalidade, 'nivel', c.nivel) order by c.nome), '[]'::jsonb)
               from public.cursos c join public.formularios fo on c.id = any (fo.cursos) where fo.id = cfg.formulario_id) else '[]'::jsonb end,
    'alunos', (select coalesce(jsonb_agg(x order by x->>'criado_em' desc), '[]'::jsonb) from (
      select jsonb_build_object('oportunidade_id', o.id, 'nome', p.nome, 'curso', c.nome, 'coorte', o.coorte, 'criado_em', ve.criado_em,
        'etapa', o.etapa, 'atribuicao', ve.situacao, 'origem', ve.origem,
        'documentos', (select coalesce(jsonb_agg(jsonb_build_object('descricao', de.descricao,
              'situacao', coalesce((select case when bool_or(d.status = 'aprovado') then 'aprovado' when bool_or(d.status = 'enviado') then 'enviado' else 'recusado' end
                                      from public.documentos d where d.oportunidade_id = o.id and d.tipo = de.tipo and d.status <> 'substituido'), 'pendente')) order by de.descricao), '[]'::jsonb)
            from public.documentos_exigidos de where de.ies_id = o.ies_id and de.forma_ingresso = o.forma_ingresso and de.ativo and de.obrigatorio),
        'comissao', (select jsonb_build_object('valor_centavos', cm.valor_centavos, 'situacao', cm.situacao, 'liberada_em', cm.liberada_em)
                       from public.comissoes cm where cm.oportunidade_id = o.id and cm.tipo = 'comissao' and cm.vendedor_id = v.id order by cm.id desc limit 1)) x
        from public.vendas_externas ve join public.oportunidades o on o.id = ve.oportunidade_id
        join public.pessoas p on p.id = o.pessoa_id join public.cursos c on c.id = o.curso_id
       where ve.vendedor_id = v.id and p.anonimizada_em is null
       order by ve.criado_em desc limit 300) s),
    'extrato', (select coalesce(jsonb_agg(jsonb_build_object('id', cm.id, 'tipo', cm.tipo, 'categoria', cm.categoria, 'valor_centavos', cm.valor_centavos,
          'situacao', cm.situacao, 'efetivada_em', cm.efetivada_em, 'liberada_em', cm.liberada_em, 'paga_em', cm.paga_em, 'pagamento_ref', cm.pagamento_ref,
          'motivo', cm.motivo, 'aluno', (select p.nome from public.oportunidades o join public.pessoas p on p.id = o.pessoa_id where o.id = cm.oportunidade_id and p.anonimizada_em is null))
          order by cm.criado_em desc, cm.id desc), '[]'::jsonb) from public.comissoes cm where cm.vendedor_id = v.id),
    'totais', (select jsonb_build_object(
        'carencia', coalesce(sum(valor_centavos) filter (where situacao = 'carencia'), 0),
        'a_pagar', coalesce(sum(valor_centavos) filter (where situacao = 'a_pagar'), 0),
        'pago', coalesce(sum(valor_centavos) filter (where situacao = 'paga'), 0),
        'matriculas', (select count(*) from public.vendas_externas ve join public.oportunidades o on o.id = ve.oportunidade_id
                        where ve.vendedor_id = v.id and ve.situacao = 'atribuida' and o.etapa = 'confirmado'))
      from public.comissoes where vendedor_id = v.id));
end $$;

-- ---------------------------------------------------------------- equipe: gestor e financeiro
create or replace function public.rpc_comissoes(p_ies bigint, p_filtro jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare fl jsonb := coalesce(p_filtro, '{}'::jsonb); cfg public.vendas_config; v_sit text := nullif(fl->>'situacao', ''); v_vend bigint := nullif(fl->>'vendedor_id', '')::bigint;
  v_de date := nullif(fl->>'de', '')::date; v_ate date := nullif(fl->>'ate', '')::date;
begin
  perform privado.autorizar(p_ies, 'comissoes.ver');
  perform privado.vc_liberar(p_ies);
  select * into cfg from public.vendas_config where ies_id = p_ies;
  return jsonb_build_object(
    'config', jsonb_build_object('ativo', coalesce(cfg.ativo, false), 'formulario_id', cfg.formulario_id,
       'formulario', (select titulo from public.formularios where id = cfg.formulario_id), 'dias_disputa', coalesce(cfg.dias_disputa, 90),
       'dias_carencia', coalesce(cfg.dias_carencia, 7), 'dias_estorno', coalesce(cfg.dias_estorno, 30),
       'contrato_declarado_em', cfg.contrato_declarado_em, 'contrato_declarado_por', privado.nome_usuario(cfg.contrato_declarado_por)),
    'pode_configurar', privado.pode(p_ies, 'comissoes.configurar'), 'pode_pagar', privado.pode(p_ies, 'comissoes.pagar'), 'pode_decidir', privado.pode(p_ies, 'vendas.decidir'),
    'formularios', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'titulo', titulo, 'coorte', coorte) order by titulo), '[]'::jsonb) from public.formularios where ies_id = p_ies and ativo),
    'valores', privado.vc_vigentes(p_ies),
    'tabela', (select coalesce(jsonb_agg(jsonb_build_object('categoria', categoria, 'valor_centavos', valor_centavos, 'vigente_desde', vigente_desde,
                 'criado_por', privado.nome_usuario(criado_por)) order by vigente_desde desc, categoria), '[]'::jsonb) from public.comissao_tabela where ies_id = p_ies),
    'vendedores', (select coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'nome', v.nome, 'codigo', v.codigo, 'regiao', v.regiao, 'ativo', v.ativo, 'com_login', v.usuario_id is not null,
         'acesso_ativo', exists (select 1 from public.escopos e where e.usuario_id = v.usuario_id and e.ies_id = p_ies and e.papel = 'vendedor_externo' and e.revogado_em is null),
         'cadastros', (select count(*) from public.vendas_externas ve where ve.vendedor_id = v.id),
         'matriculas', (select count(*) from public.vendas_externas ve join public.oportunidades o on o.id = ve.oportunidade_id where ve.vendedor_id = v.id and ve.situacao = 'atribuida' and o.etapa = 'confirmado'),
         'carencia', (select coalesce(sum(valor_centavos), 0) from public.comissoes where vendedor_id = v.id and situacao = 'carencia'),
         'a_pagar', (select coalesce(sum(valor_centavos), 0) from public.comissoes where vendedor_id = v.id and situacao = 'a_pagar'),
         'pago', (select coalesce(sum(valor_centavos), 0) from public.comissoes where vendedor_id = v.id and situacao = 'paga')) order by v.nome), '[]'::jsonb)
      from public.vendedores v where v.ies_id = p_ies),
    'disputas', (select coalesce(jsonb_agg(jsonb_build_object('oportunidade_id', ve.oportunidade_id, 'aluno', p.nome, 'curso', c.nome, 'etapa', o.etapa,
         'vendedor', vd.nome, 'vendedor_id', vd.id, 'origem', ve.origem, 'motivo', ve.motivo, 'criado_em', ve.criado_em,
         'responsavel', privado.nome_usuario(o.responsavel_id), 'oportunidade_criada_em', o.criado_em) order by ve.criado_em), '[]'::jsonb)
      from public.vendas_externas ve join public.oportunidades o on o.id = ve.oportunidade_id join public.pessoas p on p.id = o.pessoa_id
      join public.cursos c on c.id = o.curso_id join public.vendedores vd on vd.id = ve.vendedor_id
      where ve.ies_id = p_ies and ve.situacao = 'disputa'),
    'lancamentos', (select coalesce(jsonb_agg(x order by (x->>'id')::bigint desc), '[]'::jsonb) from (
      select jsonb_build_object('id', cm.id, 'tipo', cm.tipo, 'categoria', cm.categoria, 'valor_centavos', cm.valor_centavos, 'situacao', cm.situacao,
        'vendedor_id', cm.vendedor_id, 'vendedor', vd.nome, 'oportunidade_id', cm.oportunidade_id, 'aluno', p.nome, 'curso', c.nome,
        'efetivada_em', cm.efetivada_em, 'liberada_em', cm.liberada_em, 'paga_em', cm.paga_em, 'pagamento_ref', cm.pagamento_ref,
        'paga_por', privado.nome_usuario(cm.paga_por), 'motivo', cm.motivo, 'estorno_de', cm.estorno_de) x
        from public.comissoes cm join public.vendedores vd on vd.id = cm.vendedor_id
        left join public.oportunidades o on o.id = cm.oportunidade_id left join public.pessoas p on p.id = o.pessoa_id and p.anonimizada_em is null
        left join public.cursos c on c.id = o.curso_id
       where cm.ies_id = p_ies and (v_sit is null or cm.situacao = v_sit) and (v_vend is null or cm.vendedor_id = v_vend)
         and (v_de is null or cm.efetivada_em >= v_de) and (v_ate is null or cm.efetivada_em < v_ate + 1)
       order by cm.id desc limit 1000) s),
    'resumo', (select jsonb_build_object('carencia', coalesce(sum(valor_centavos) filter (where situacao = 'carencia'), 0),
        'a_pagar', coalesce(sum(valor_centavos) filter (where situacao = 'a_pagar'), 0),
        'pago', coalesce(sum(valor_centavos) filter (where situacao = 'paga'), 0),
        'disputas', (select count(*) from public.vendas_externas where ies_id = p_ies and situacao = 'disputa'))
      from public.comissoes where ies_id = p_ies));
end $$;

create or replace function public.rpc_comissoes_configurar(p_ies bigint, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d jsonb := coalesce(p_dados, '{}'::jsonb); cfg public.vendas_config; cat text; v_desde date := coalesce(nullif(d->>'vigente_desde', '')::date, current_date);
  mud jsonb := '{}'::jsonb; val int;
begin
  perform privado.autorizar(p_ies, 'comissoes.configurar');
  insert into public.vendas_config(ies_id) values (p_ies) on conflict (ies_id) do nothing;
  select * into cfg from public.vendas_config where ies_id = p_ies for update;
  if d ? 'valores' then
    if v_desde < current_date - 31 then raise exception 'A vigência não pode retroagir mais de 31 dias' using errcode = '22023'; end if;
    foreach cat in array array['pos','graduacao_presencial','graduacao_ead'] loop
      if d->'valores' ? cat then
        val := (d->'valores'->>cat)::int;
        if val is null or val < 0 or val > 10000000 then raise exception 'Valor de comissão inválido' using errcode = '22023'; end if;
        if val is distinct from privado.vc_valor(p_ies, cat, v_desde) or not exists (select 1 from public.comissao_tabela where ies_id = p_ies and categoria = cat) then
          insert into public.comissao_tabela(ies_id, categoria, valor_centavos, vigente_desde, criado_por) values (p_ies, cat, val, v_desde, (select auth.uid()))
          on conflict (ies_id, categoria, vigente_desde) do update set valor_centavos = excluded.valor_centavos, criado_por = excluded.criado_por, criado_em = now();
          mud := mud || jsonb_build_object(cat, val);
        end if;
      end if;
    end loop;
  end if;
  if d ? 'formulario_id' then
    if nullif(d->>'formulario_id', '') is not null and not exists (select 1 from public.formularios where id = (d->>'formulario_id')::bigint and ies_id = p_ies and ativo) then
      raise exception 'Formulário fora da instituição ou inativo' using errcode = '22023';
    end if;
    cfg.formulario_id := nullif(d->>'formulario_id', '')::bigint;
  end if;
  if d ? 'dias_disputa' then cfg.dias_disputa := (d->>'dias_disputa')::int; end if;
  if coalesce((d->>'declaracao_contrato')::boolean, false) then cfg.contrato_declarado_por := (select auth.uid()); cfg.contrato_declarado_em := now(); end if;
  if d ? 'ativo' then cfg.ativo := (d->>'ativo')::boolean; end if;
  if cfg.ativo then
    if cfg.formulario_id is null then raise exception 'Escolha o formulário de base (cursos, período e termo de consentimento)' using errcode = '22023'; end if;
    if cfg.contrato_declarado_em is null then raise exception 'Declare que a relação com os vendedores está formalizada em contrato' using errcode = '22023'; end if;
    if (select count(distinct categoria) from public.comissao_tabela where ies_id = p_ies) < 3 then raise exception 'Cadastre os valores das três categorias (pós, presencial, EAD)' using errcode = '22023'; end if;
  end if;
  update public.vendas_config set ativo = cfg.ativo, formulario_id = cfg.formulario_id, dias_disputa = cfg.dias_disputa,
         contrato_declarado_por = cfg.contrato_declarado_por, contrato_declarado_em = cfg.contrato_declarado_em, atualizado_em = now()
   where ies_id = p_ies;
  perform privado.auditar(p_ies, 'comissoes.configurar', 'ies', p_ies::text, jsonb_build_object('ativo', cfg.ativo, 'formulario_id', cfg.formulario_id,
    'dias_disputa', cfg.dias_disputa, 'valores', mud, 'vigente_desde', case when mud <> '{}'::jsonb then v_desde end,
    'declaracao_contrato', coalesce((d->>'declaracao_contrato')::boolean, false)));
  return jsonb_build_object('ativo', cfg.ativo, 'valores', privado.vc_vigentes(p_ies));
exception when check_violation then raise exception 'Configuração inválida' using errcode = '22023';
end $$;

create or replace function public.rpc_vendedor_atualizar(p_ies bigint, p_vendedor bigint, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d jsonb := coalesce(p_dados, '{}'::jsonb); v public.vendedores;
begin
  perform privado.autorizar(p_ies, 'comissoes.configurar');
  select * into v from public.vendedores where id = p_vendedor and ies_id = p_ies for update;
  if not found then perform privado.erro_http(404, 'P0002', 'Não encontrado'); end if;
  update public.vendedores set ativo = coalesce((d->>'ativo')::boolean, ativo),
         nome = coalesce(nullif(trim(d->>'nome'), ''), nome),
         regiao = case when d ? 'regiao' then nullif(trim(d->>'regiao'), '') else regiao end,
         codigo = case when coalesce((d->>'novo_codigo')::boolean, false) then left(privado.novo_token(), 10) else codigo end
   where id = v.id returning * into v;
  perform privado.auditar(p_ies, 'vendedor.atualizar', 'vendedor', v.id::text, jsonb_build_object('ativo', v.ativo, 'regiao', v.regiao,
    'novo_codigo', coalesce((d->>'novo_codigo')::boolean, false)));
  return jsonb_build_object('id', v.id, 'ativo', v.ativo, 'codigo', v.codigo);
exception when check_violation then raise exception 'Dados do vendedor inválidos' using errcode = '22023';
end $$;

create or replace function public.rpc_venda_decidir(p_op bigint, p_atribuir boolean, p_motivo text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare ve public.vendas_externas; v_com bigint;
begin
  select * into ve from public.vendas_externas where oportunidade_id = p_op for update;
  if not found then perform privado.exigir_usuario(); perform privado.erro_http(404, 'P0002', 'Não encontrado'); end if;
  perform privado.autorizar(ve.ies_id, 'vendas.decidir');
  if ve.situacao <> 'disputa' then raise exception 'Esta atribuição já foi decidida' using errcode = '22023'; end if;
  if length(coalesce(trim(p_motivo), '')) < 3 then raise exception 'Registre o motivo da decisão' using errcode = '22023'; end if;
  update public.vendas_externas set situacao = case when p_atribuir then 'atribuida' else 'recusada' end, motivo = left(trim(p_motivo), 300),
         decidido_por = (select auth.uid()), decidido_em = now() where oportunidade_id = p_op;
  if p_atribuir then v_com := privado.vc_lancar(p_op); end if;
  perform privado.auditar(ve.ies_id, 'venda.decidir', 'oportunidade', p_op::text, jsonb_build_object('vendedor_id', ve.vendedor_id, 'atribuida', p_atribuir,
    'motivo', left(trim(p_motivo), 300), 'comissao_id', v_com));
  return jsonb_build_object('situacao', case when p_atribuir then 'atribuida' else 'recusada' end, 'comissao_id', v_com);
end $$;

create or replace function public.rpc_comissoes_pagar(p_ies bigint, p_ids bigint[], p_data date, p_referencia text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare n int; vend bigint[]; total bigint;
begin
  perform privado.autorizar(p_ies, 'comissoes.pagar');
  perform privado.vc_liberar(p_ies);
  if p_ids is null or cardinality(p_ids) = 0 then raise exception 'Escolha os lançamentos a pagar' using errcode = '22023'; end if;
  if p_data is null or p_data > current_date or p_data < current_date - 365 then raise exception 'Data de pagamento inválida' using errcode = '22023'; end if;
  if length(coalesce(trim(p_referencia), '')) not between 3 and 120 then raise exception 'Informe a referência do pagamento (NF, RPA ou comprovante)' using errcode = '22023'; end if;
  perform 1 from public.comissoes where id = any (p_ids) for update;
  if (select count(*) from public.comissoes where id = any (p_ids) and ies_id = p_ies and situacao = 'a_pagar') <> (select count(distinct x) from unnest(p_ids) x) then
    raise exception 'Só lançamentos a pagar desta instituição podem ser pagos' using errcode = '22023';
  end if;
  select array_agg(distinct vendedor_id), sum(valor_centavos) into vend, total from public.comissoes where id = any (p_ids);
  if cardinality(vend) > 1 then raise exception 'Registre um pagamento por vendedor (uma NF/RPA por vez)' using errcode = '22023'; end if;
  if total < 0 then raise exception 'O total ficaria negativo: inclua comissões a pagar que cubram o estorno' using errcode = '22023'; end if;
  update public.comissoes set situacao = 'paga', paga_em = p_data, pagamento_ref = trim(p_referencia), paga_por = (select auth.uid()), pagamento_registrado_em = now()
   where id = any (p_ids);
  get diagnostics n = row_count;
  perform privado.auditar(p_ies, 'comissoes.pagar', 'vendedor', vend[1]::text, jsonb_build_object('quantidade', n, 'total_centavos', total, 'referencia', trim(p_referencia), 'paga_em', p_data));
  return jsonb_build_object('pagos', n, 'total_centavos', total);
end $$;

create or replace function public.rpc_comissao_cancelar(p_id bigint, p_motivo text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.comissoes;
begin
  select * into c from public.comissoes where id = p_id for update;
  if not found then perform privado.exigir_usuario(); perform privado.erro_http(404, 'P0002', 'Não encontrado'); end if;
  perform privado.autorizar(c.ies_id, 'comissoes.configurar');
  if c.situacao not in ('carencia','a_pagar') then raise exception 'Só lançamentos em carência ou a pagar podem ser cancelados' using errcode = '22023'; end if;
  if length(coalesce(trim(p_motivo), '')) < 3 then raise exception 'Registre o motivo do cancelamento' using errcode = '22023'; end if;
  update public.comissoes set situacao = 'cancelada', cancelada_em = now(), motivo = left(trim(p_motivo), 300) where id = c.id;
  perform privado.auditar(c.ies_id, 'comissao.cancelar', 'oportunidade', coalesce(c.oportunidade_id::text, ''), jsonb_build_object('comissao_id', c.id, 'tipo', c.tipo, 'motivo', left(trim(p_motivo), 300)));
  return jsonb_build_object('id', c.id, 'situacao', 'cancelada');
end $$;

-- ---------------------------------------------------------------- demonstração
-- Dois vendedores fictícios (sem login), tabela com os valores decididos, comissões em todos os estados e uma disputa.
create or replace function privado.semear_demo_vendedores(p_ies bigint) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare f bigint; a bigint; b bigint; o record; k int := 0; cat text; t timestamptz; v_id bigint;
begin
  select id into f from public.formularios where ies_id = p_ies and ativo order by id limit 1;
  insert into public.vendas_config(ies_id, ativo, formulario_id, contrato_declarado_em) values (p_ies, f is not null, f, case when f is not null then now() end)
  on conflict (ies_id) do nothing;
  insert into public.comissao_tabela(ies_id, categoria, valor_centavos, vigente_desde)
  values (p_ies, 'pos', 15000, current_date - 180), (p_ies, 'graduacao_presencial', 15000, current_date - 180), (p_ies, 'graduacao_ead', 7500, current_date - 180)
  on conflict (ies_id, categoria, vigente_desde) do nothing;
  insert into public.vendedores(ies_id, codigo, nome, regiao) values (p_ies, 'demo' || p_ies || '-ana', 'Ana Vendedora (fictícia)', 'Interior norte')
  on conflict (codigo) do nothing;
  insert into public.vendedores(ies_id, codigo, nome, regiao) values (p_ies, 'demo' || p_ies || '-bruno', 'Bruno Vendedor (fictício)', 'Região metropolitana')
  on conflict (codigo) do nothing;
  select id into a from public.vendedores where codigo = 'demo' || p_ies || '-ana';
  select id into b from public.vendedores where codigo = 'demo' || p_ies || '-bruno';
  for o in select x.id, x.curso_id, x.confirmada_em from public.oportunidades x where x.ies_id = p_ies and x.etapa = 'confirmado'
            and not exists (select 1 from public.vendas_externas ve where ve.oportunidade_id = x.id) order by x.confirmada_em nulls last, x.id limit 5 loop
    k := k + 1; cat := privado.vc_categoria(o.curso_id);
    t := case when k <= 2 then now() - interval '40 days' when k <= 4 then now() - interval '15 days' else now() - interval '2 days' end;
    insert into public.vendas_externas(oportunidade_id, ies_id, vendedor_id, origem, situacao, criado_em)
    values (o.id, p_ies, case when k % 2 = 1 then a else b end, 'demonstracao', 'atribuida', t - interval '20 days');
    insert into public.comissoes(ies_id, vendedor_id, oportunidade_id, tipo, categoria, valor_centavos, situacao, efetivada_em, liberada_em, paga_em, pagamento_ref, pagamento_registrado_em)
    values (p_ies, case when k % 2 = 1 then a else b end, o.id, 'comissao', cat, coalesce(privado.vc_valor(p_ies, cat, t::date), 0),
            case when k <= 2 then 'paga' when k <= 4 then 'a_pagar' else 'carencia' end, t, t + interval '7 days',
            case when k <= 2 then (t + interval '12 days')::date end, case when k <= 2 then 'RPA-DEMO-00' || k end, case when k <= 2 then t + interval '12 days' end);
  end loop;
  select x.id into v_id from public.oportunidades x where x.ies_id = p_ies and x.etapa in ('contato','inscrito')
     and not exists (select 1 from public.vendas_externas ve where ve.oportunidade_id = x.id) order by x.id limit 1;
  if v_id is not null then
    insert into public.vendas_externas(oportunidade_id, ies_id, vendedor_id, origem, situacao, motivo)
    values (v_id, p_ies, b, 'demonstracao', 'disputa', 'Candidato já estava em atendimento nos últimos 90 dias (exemplo fictício)');
  end if;
  return jsonb_build_object('vendedores_comissoes', k);
end $$;

create or replace function privado.limpar_demo(p_ies bigint) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare t text; n int; total int := 0; passe int; restam int; manter constant text[] := array['ies','campus','cursos','escopos','usuarios','matriz_permissoes','auditoria',
  'convites','convites_usos','automacoes','trilhas_intervencao','documentos_exigidos','contratos_modelo','modelos_mensagem','integracoes','formularios',
  'funis','funil_versoes','funil_etapas','funil_cadencias','funil_metas','trilhas','modulos','rubricas','rubrica_criterios','cenarios','avaliacoes','pdis','progresso_modulos',
  'planos','objetivos','acoes','concorrencia','protocolos','chaves_integracao','videos','wa_config','vertice_alunos_config',
  'vendas_config','comissao_tabela','vendedores'];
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
  delete from public.comissoes where ies_id = p_ies;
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
  r := r || privado.semear_demo_vertice(v_ies);
  r := r || privado.semear_demo_vendedores(v_ies);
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
  r := r || privado.semear_demo_vertice(p_ies);
  r := r || privado.semear_demo_vendedores(p_ies);
  perform privado.auditar(p_ies, 'demo.restaurar', 'ies', p_ies::text, a || r);
  return a || r;
end $$;

-- Demonstrações existentes: só acrescenta vendedores e comissões fictícios.
do $$ declare i record; begin
  for i in select id from public.ies where demonstracao and not exists (select 1 from public.vendedores v where v.ies_id = ies.id) loop
    perform privado.semear_demo_vendedores(i.id);
  end loop;
end $$;

revoke execute on function privado.vc_categoria(bigint), privado.vc_valor(bigint, text, date), privado.vc_vigentes(bigint), privado.vc_liberar(bigint),
  privado.vc_lancar(bigint), privado.vc_reverter(bigint, text), privado.vc_gatilho_op(), privado.vc_vendedor(bigint),
  privado.vc_registrar(public.vendedores, public.formularios, jsonb, text), privado.vc_link(text), privado.semear_demo_vendedores(bigint),
  privado.limpar_demo(bigint) from public, anon, authenticated;
revoke execute on all functions in schema public from public, anon;
grant execute on function public.rpc_vendedor_cadastrar(bigint, jsonb), public.rpc_vendedor_painel(bigint), public.rpc_comissoes(bigint, jsonb),
  public.rpc_comissoes_configurar(bigint, jsonb), public.rpc_vendedor_atualizar(bigint, bigint, jsonb), public.rpc_venda_decidir(bigint, boolean, text),
  public.rpc_comissoes_pagar(bigint, bigint[], date, text), public.rpc_comissao_cancelar(bigint, text),
  public.rpc_master_criar_demo(text), public.rpc_restaurar_demo(bigint) to authenticated;
select privado.conceder_publico();
