-- Matrícula 360° — migração 47 (alunos matriculados para a Vértice), PARTE A de 2: permissões, chave, eventos e API.
-- Para o SQL Editor do projeto jbimijcvvekomovodfze. Requer as migrações anteriores (até a 046).
-- CONFIRA o projeto na URL antes de executar. Idempotente. Transação única. A última linha deve ser commit;
begin;
-- Matrícula 360° — migração 47: ponte de alunos com a Vértice (acolhida na efetivação).
--   * Decisão do responsável (07/12/2026): a matrícula efetivada no Matrícula 360° leva o aluno para a Vértice, que faz a
--     acolhida (boas-vindas, primeiro acesso) e o convite ao Fato & Ordem. Altera a Bíblia §13.14: além de números agregados,
--     passam dados pessoais mínimos do aluno matriculado (nome, CPF, e-mail, celular, curso, coorte e número de matrícula).
--   * O Matrícula 360° não envia nada por conta própria: registra eventos (efetivada, atualizada, cancelada, removida) e a
--     Vértice os lê pela interface de integração, com chave de escopo exclusivo "vertice_alunos", e devolve o resultado.
--   * O evento guarda só o código da oportunidade; os dados são montados na leitura (nada de cópia de dado pessoal na fila).
--   * Documentos não saem: ficam com a secretaria. Dados do representante legal também não; só o indicador de menor de idade.
--   * Acolhida na efetivação; se o aluno desistir no prazo de arrependimento (ou a matrícula for cancelada), sai o evento
--     "cancelada" para a Vértice desativar o acesso. Eliminação de dados do titular gera "removida".
--   * Nasce desligada. Ligar exige a declaração do gestor de que o contrato com a Vértice cobre o compartilhamento
--     [Não verificado: cláusula de tratamento de dados a validar com o jurídico e o encarregado de dados].
--   * O vínculo com o Fato & Ordem continua dependendo da confirmação do próprio aluno, do lado da Vértice.
-- Idempotente.

insert into public.matriz_permissoes(operacao, modulo, descricao, papeis, abrangencia_minima, rpc) values
  ('vertice.ver',        'Conversão e Matrículas', 'Ver os alunos enviados à Vértice e o resultado da acolhida', array['gestor','secretaria'], 'curso', 'rpc_vertice_alunos'),
  ('vertice.configurar', 'Governança Institucional', 'Ligar a ponte de alunos com a Vértice, corresponder cursos e reenviar alunos', array['gestor'], 'ies', 'rpc_vertice_alunos_configurar')
on conflict (operacao) do update set modulo = excluded.modulo, descricao = excluded.descricao, papeis = excluded.papeis,
  abrangencia_minima = excluded.abrangencia_minima, rpc = excluded.rpc;

-- Código do curso na Vértice (vertice_courses.code), para a Vértice vincular o aluno ao curso certo.
alter table public.cursos add column if not exists codigo_vertice text check (codigo_vertice ~ '^[A-Za-z0-9._-]{1,40}$');

-- Escopo novo, exclusivo: vertice_alunos (dados pessoais; não se mistura com outro escopo).
do $$ begin
  alter table public.chaves_integracao drop constraint if exists chaves_integracao_escopos_check;
  alter table public.chaves_integracao add constraint chaves_integracao_escopos_check
    check (escopos <@ array['leads','agente','envio','conversoes','indicadores','whatsapp','vertice_alunos'] and cardinality(escopos) between 1 and 7
           and (not ('indicadores' = any (escopos)) or cardinality(escopos) = 1)
           and (not ('vertice_alunos' = any (escopos)) or cardinality(escopos) = 1));
end $$;

create or replace function public.rpc_criar_chave_integracao(p_ies bigint, p_nome text, p_escopos text[])
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v text := 'm360_' || privado.novo_token(); v_id bigint;
begin
  perform privado.autorizar(p_ies, 'agente.configurar');
  if length(coalesce(trim(p_nome), '')) not between 3 and 80 then raise exception 'Dê um nome à chave (3 a 80 caracteres)' using errcode = '22023'; end if;
  if p_escopos is null or cardinality(p_escopos) = 0 or not (p_escopos <@ array['leads','agente','envio','conversoes','indicadores','whatsapp','vertice_alunos']) then
    raise exception 'Escopos válidos: leads, agente, envio, conversoes, indicadores, whatsapp, vertice_alunos' using errcode = '22023';
  end if;
  if 'indicadores' = any (p_escopos) and (select count(distinct e) from unnest(p_escopos) e) > 1 then
    raise exception 'A chave de indicadores não pode ter outro escopo: crie uma chave só para ela' using errcode = '22023';
  end if;
  if 'vertice_alunos' = any (p_escopos) and (select count(distinct e) from unnest(p_escopos) e) > 1 then
    raise exception 'A chave de alunos para a Vértice não pode ter outro escopo: crie uma chave só para ela' using errcode = '22023';
  end if;
  if 'vertice_alunos' = any (p_escopos) then perform privado.autorizar(p_ies, 'vertice.configurar'); end if;
  if (select count(*) from public.chaves_integracao where ies_id = p_ies and revogada_em is null) >= 10 then raise exception 'Limite de 10 chaves ativas: revogue uma antes' using errcode = '22023'; end if;
  insert into public.chaves_integracao(ies_id, nome, escopos, chave_hash, prefixo, criado_por)
  values (p_ies, trim(p_nome), (select array_agg(distinct e order by e) from unnest(p_escopos) e), privado.hash_token(v), left(v, 12), (select auth.uid())) returning id into v_id;
  perform privado.auditar(p_ies, 'integracao.chave_criar', 'ies', p_ies::text, jsonb_build_object('chave_id', v_id, 'escopos', p_escopos, 'prefixo', left(v, 12)));
  return jsonb_build_object('id', v_id, 'chave', v, 'aviso', 'Copie a chave agora: ela não será mostrada de novo.');
end $$;

-- ---------------------------------------------------------------- tabelas
create table if not exists public.vertice_alunos_config (
  ies_id bigint primary key references public.ies(id),
  ativo boolean not null default false,
  ativado_em timestamptz,
  contrato_declarado_por uuid references public.usuarios(id),
  contrato_declarado_em timestamptz,
  atualizado_por uuid references public.usuarios(id),
  atualizado_em timestamptz not null default now(),
  constraint vertice_alunos_contrato check (not ativo or contrato_declarado_em is not null)
);
create index if not exists vertice_alunos_config_decl on public.vertice_alunos_config(contrato_declarado_por);
create index if not exists vertice_alunos_config_atual on public.vertice_alunos_config(atualizado_por);

-- Fila de eventos. Sem chave estrangeira para a oportunidade: o evento "removida" precisa sobreviver à eliminação.
create table if not exists public.vertice_alunos_eventos (
  id bigint generated always as identity primary key,
  ies_id bigint not null references public.ies(id),
  oportunidade_id bigint not null,
  tipo text not null check (tipo in ('efetivada','atualizada','cancelada','removida')),
  campos text[] not null default '{}',
  origem text not null default 'automatica' check (origem in ('automatica','inclusao','reenvio','demonstracao')),
  criado_em timestamptz not null default now(),
  lido_em timestamptz,
  leituras int not null default 0,
  resultado text check (resultado in ('acolhido','pendente_curso','erro','ignorado')),
  resultado_detalhe text check (length(resultado_detalhe) <= 300),
  resultado_em timestamptz,
  vertice_ref text check (length(vertice_ref) <= 80),
  convite_fo text check (convite_fo in ('enviado','confirmado','recusado')),
  convite_fo_em timestamptz
);
create index if not exists vertice_alunos_ev_ies on public.vertice_alunos_eventos(ies_id, id);
create index if not exists vertice_alunos_ev_op on public.vertice_alunos_eventos(oportunidade_id, id);

do $$ declare t text; begin
  foreach t in array array['vertice_alunos_config','vertice_alunos_eventos'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'privado' and p.proname = 'mfa_ok') then
      execute format('drop policy if exists mfa_obrigatorio on public.%I; create policy mfa_obrigatorio on public.%I as restrictive for all to authenticated using ((select privado.mfa_ok()))', t, t);
    end if;
  end loop;
end $$;

-- ---------------------------------------------------------------- eventos
create or replace function privado.va_ativa(p_ies bigint) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select ativo from public.vertice_alunos_config where ies_id = p_ies), false)
$$;

-- Registra um evento. "efetivada" só com a ponte ligada; os demais só para quem já foi enviado à Vértice.
-- Atualizações seguidas, ainda não lidas, viram um único evento (os dados são montados na leitura).
create or replace function privado.va_enfileirar(p_op bigint, p_tipo text, p_campos text[] default '{}', p_origem text default 'automatica') returns bigint
language plpgsql security definer set search_path = '' as $$
declare v_ies bigint; v_id bigint; v_pend bigint;
begin
  select ies_id into v_ies from public.oportunidades where id = p_op;
  if v_ies is null then return null; end if;
  if not privado.va_ativa(v_ies) then return null; end if;
  if p_tipo <> 'efetivada' and not exists (select 1 from public.vertice_alunos_eventos where oportunidade_id = p_op and tipo = 'efetivada') then return null; end if;
  if p_tipo = 'atualizada' then
    if exists (select 1 from public.vertice_alunos_eventos where oportunidade_id = p_op and tipo = 'efetivada' and lido_em is null) then return null; end if;
    select id into v_pend from public.vertice_alunos_eventos where oportunidade_id = p_op and tipo = 'atualizada' and lido_em is null order by id desc limit 1;
    if v_pend is not null then
      update public.vertice_alunos_eventos set campos = (select coalesce(array_agg(distinct c order by c), '{}') from unnest(campos || p_campos) c) where id = v_pend;
      return v_pend;
    end if;
  end if;
  insert into public.vertice_alunos_eventos(ies_id, oportunidade_id, tipo, campos, origem)
  values (v_ies, p_op, p_tipo, coalesce(p_campos, '{}'), p_origem) returning id into v_id;
  return v_id;
end $$;

create or replace function privado.va_gatilho_op() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.etapa = 'confirmado' and old.etapa is distinct from 'confirmado' then
    perform privado.va_enfileirar(new.id, 'efetivada');
  elsif old.etapa = 'confirmado' and new.etapa is distinct from 'confirmado' then
    perform privado.va_enfileirar(new.id, 'cancelada');
  elsif new.etapa = 'confirmado' and (new.curso_id is distinct from old.curso_id or new.coorte is distinct from old.coorte) then
    perform privado.va_enfileirar(new.id, 'atualizada', array_remove(array[case when new.curso_id is distinct from old.curso_id then 'curso' end,
                                                                          case when new.coorte is distinct from old.coorte then 'coorte' end], null));
  end if;
  return null;
end $$;
drop trigger if exists vertice_alunos_op on public.oportunidades;
create trigger vertice_alunos_op after update of etapa, curso_id, coorte on public.oportunidades
  for each row execute function privado.va_gatilho_op();

create or replace function privado.va_gatilho_pessoa() returns trigger
language plpgsql security definer set search_path = '' as $$
declare o record; v_campos text[];
begin
  v_campos := array_remove(array[
    case when new.nome is distinct from old.nome then 'nome' end,
    case when new.email is distinct from old.email then 'email' end,
    case when new.telefone is distinct from old.telefone then 'celular' end,
    case when new.optout_whatsapp is distinct from old.optout_whatsapp or new.optout_email is distinct from old.optout_email then 'contato' end], null);
  for o in select id from public.oportunidades where pessoa_id = new.id and etapa = 'confirmado' loop
    if new.anonimizada_em is not null and old.anonimizada_em is null then perform privado.va_enfileirar(o.id, 'removida');
    elsif new.anonimizada_em is null and cardinality(v_campos) > 0 then perform privado.va_enfileirar(o.id, 'atualizada', v_campos);
    end if;
  end loop;
  return null;
end $$;
drop trigger if exists vertice_alunos_pessoa on public.pessoas;
create trigger vertice_alunos_pessoa after update of nome, email, telefone, optout_whatsapp, optout_email, anonimizada_em on public.pessoas
  for each row execute function privado.va_gatilho_pessoa();

create or replace function privado.va_gatilho_cadastro() returns trigger
language plpgsql security definer set search_path = '' as $$
declare o record;
begin
  if tg_op = 'UPDATE' and new.cpf is not distinct from old.cpf then return null; end if;
  for o in select id from public.oportunidades where pessoa_id = new.pessoa_id and etapa = 'confirmado' loop
    perform privado.va_enfileirar(o.id, 'atualizada', array['cpf']);
  end loop;
  return null;
end $$;
drop trigger if exists vertice_alunos_cadastro on public.cadastros_candidato;
create trigger vertice_alunos_cadastro after insert or update of cpf on public.cadastros_candidato
  for each row execute function privado.va_gatilho_cadastro();

create or replace function privado.va_gatilho_registro() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'UPDATE' and new.numero_matricula is not distinct from old.numero_matricula then return null; end if;
  if exists (select 1 from public.oportunidades where id = new.oportunidade_id and etapa = 'confirmado') then
    perform privado.va_enfileirar(new.oportunidade_id, 'atualizada', array['numero_matricula']);
  end if;
  return null;
end $$;
drop trigger if exists vertice_alunos_registro on public.registros_academicos;
create trigger vertice_alunos_registro after insert or update of numero_matricula on public.registros_academicos
  for each row execute function privado.va_gatilho_registro();

-- Dados do aluno, montados na hora da leitura. Só o necessário para a acolhida.
create or replace function privado.va_aluno(p_op bigint) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id_m360', o.id, 'situacao', case when o.etapa = 'confirmado' then 'efetivada' else 'nao_efetivada' end,
    'nome', p.nome, 'cpf', coalesce(cc.cpf, a.cpf_candidato), 'email', p.email,
    'celular', case when p.telefone ~ '^\d{10,11}$' then '+55' || p.telefone end,
    'aceita_whatsapp', not p.optout_whatsapp and p.whatsapp_invalido_em is null, 'aceita_email', not p.optout_email and p.email_invalido_em is null,
    'menor_de_idade', coalesce(a.menor, false),
    'curso', jsonb_build_object('id_m360', c.id, 'nome', c.nome, 'turno', c.turno, 'modalidade', c.modalidade, 'nivel', c.nivel,
                                'campus', ca.nome, 'codigo_vertice', c.codigo_vertice),
    'coorte', o.coorte, 'numero_matricula', r.numero_matricula, 'efetivada_em', o.confirmada_em)
    from public.oportunidades o join public.pessoas p on p.id = o.pessoa_id join public.cursos c on c.id = o.curso_id
    join public.campus ca on ca.id = c.campus_id
    left join public.cadastros_candidato cc on cc.pessoa_id = p.id
    left join public.aceites_matricula a on a.oportunidade_id = o.id
    left join public.registros_academicos r on r.oportunidade_id = o.id
   where o.id = p_op and p.anonimizada_em is null
$$;

create or replace function privado.va_item(e public.vertice_alunos_eventos) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v jsonb;
begin
  if e.tipo in ('efetivada','atualizada') then v := privado.va_aluno(e.oportunidade_id); end if;
  return jsonb_build_object('evento_id', e.id, 'tipo', case when e.tipo in ('efetivada','atualizada') and v is null then 'removida' else e.tipo end,
    'campos', to_jsonb(e.campos), 'criado_em', e.criado_em,
    'aluno', coalesce(v, jsonb_build_object('id_m360', e.oportunidade_id)),
    'cancelada_em', case when e.tipo = 'cancelada' then (select cancelada_em from public.oportunidades where id = e.oportunidade_id) end);
end $$;

-- ---------------------------------------------------------------- API (escopo "vertice_alunos")
create or replace function public.rpc_api_vertice_alunos(p_chave text, p_apos bigint default 0, p_limite int default 100)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ies bigint := privado.api_ies(p_chave, 'vertice_alunos', 'vertice_alunos'); v_lim int := least(greatest(coalesce(p_limite, 100), 1), 200);
  ids bigint[]; itens jsonb; v_ult bigint;
begin
  if not privado.va_ativa(v_ies) then perform privado.erro_http(503, '57014', 'Ponte de alunos com a Vértice desligada pela instituição'); end if;
  if coalesce(p_apos, 0) < 0 then raise exception 'p_apos inválido' using errcode = '22023'; end if;
  select array_agg(id order by id) into ids from (select id from public.vertice_alunos_eventos where ies_id = v_ies and id > coalesce(p_apos, 0) order by id limit v_lim) x;
  if ids is null then return jsonb_build_object('itens', '[]'::jsonb, 'ultimo_id', coalesce(p_apos, 0), 'ha_mais', false); end if;
  select jsonb_agg(privado.va_item(e) order by e.id) into itens from public.vertice_alunos_eventos e where e.id = any (ids);
  update public.vertice_alunos_eventos set lido_em = coalesce(lido_em, now()), leituras = leituras + 1 where id = any (ids);
  v_ult := ids[cardinality(ids)];
  perform privado.auditar(v_ies, 'vertice.alunos_lidos', 'ies', v_ies::text, jsonb_build_object('quantidade', cardinality(ids), 'primeiro', ids[1], 'ultimo', v_ult));
  return jsonb_build_object('itens', itens, 'ultimo_id', v_ult,
    'ha_mais', exists (select 1 from public.vertice_alunos_eventos where ies_id = v_ies and id > v_ult));
end $$;

-- Resultado da acolhida na Vértice e situação do convite ao Fato & Ordem.
-- Item: {evento_id | id_m360, resultado?: acolhido|pendente_curso|erro|ignorado, detalhe?, vertice_ref?, convite_fato_ordem?: enviado|confirmado|recusado}
create or replace function public.rpc_api_vertice_alunos_resultado(p_chave text, p_itens jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ies bigint := privado.api_ies(p_chave, 'vertice_alunos', 'vertice_alunos_resultado'); x jsonb; e public.vertice_alunos_eventos;
  ok int := 0; ign int := 0; v_res text; v_conv text;
begin
  if not privado.va_ativa(v_ies) then perform privado.erro_http(503, '57014', 'Ponte de alunos com a Vértice desligada pela instituição'); end if;
  if p_itens is null or jsonb_typeof(p_itens) <> 'array' or jsonb_array_length(p_itens) > 500 then raise exception 'Itens: lista com até 500' using errcode = '22023'; end if;
  for x in select * from jsonb_array_elements(p_itens) loop
    e := null; v_res := x->>'resultado'; v_conv := x->>'convite_fato_ordem';
    if (v_res is not null and v_res not in ('acolhido','pendente_curso','erro','ignorado')) or (v_conv is not null and v_conv not in ('enviado','confirmado','recusado'))
       or (v_res is null and v_conv is null) then ign := ign + 1; continue; end if;
    if x ? 'evento_id' and jsonb_typeof(x->'evento_id') = 'number' then
      select * into e from public.vertice_alunos_eventos where id = (x->>'evento_id')::bigint and ies_id = v_ies for update;
    elsif x ? 'id_m360' and jsonb_typeof(x->'id_m360') = 'number' then
      select * into e from public.vertice_alunos_eventos where oportunidade_id = (x->>'id_m360')::bigint and ies_id = v_ies and tipo = 'efetivada' order by id desc limit 1 for update;
    end if;
    if e.id is null or e.lido_em is null then ign := ign + 1; continue; end if;
    update public.vertice_alunos_eventos set
      resultado = coalesce(v_res, resultado), resultado_em = case when v_res is not null then now() else resultado_em end,
      resultado_detalhe = case when v_res is not null then left(nullif(trim(x->>'detalhe'), ''), 300) else resultado_detalhe end,
      vertice_ref = coalesce(left(nullif(trim(x->>'vertice_ref'), ''), 80), vertice_ref),
      convite_fo = coalesce(v_conv, convite_fo), convite_fo_em = case when v_conv is not null and v_conv is distinct from e.convite_fo then now() else convite_fo_em end
     where id = e.id;
    if v_res = 'acolhido' and e.resultado is distinct from 'acolhido' and e.tipo = 'efetivada' then
      update public.registros_academicos set acolhido_em = coalesce(acolhido_em, now()) where oportunidade_id = e.oportunidade_id;
      perform privado.auditar(v_ies, 'vertice.aluno_acolhido', 'oportunidade', e.oportunidade_id::text, jsonb_build_object('evento_id', e.id));
    end if;
    if v_conv is not null and v_conv is distinct from e.convite_fo then
      perform privado.auditar(v_ies, 'vertice.convite_fato_ordem', 'oportunidade', e.oportunidade_id::text, jsonb_build_object('situacao', v_conv));
    end if;
    ok := ok + 1;
  end loop;
  return jsonb_build_object('registrados', ok, 'ignorados', ign);
end $$;

-- permissões desta parte
do $$ declare f record; begin
  for f in select p.oid::regprocedure a from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'privado' and p.proname = any (array['va_ativa', 'va_enfileirar', 'va_gatilho_op', 'va_gatilho_pessoa', 'va_gatilho_cadastro', 'va_gatilho_registro', 'va_aluno', 'va_item']) loop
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
