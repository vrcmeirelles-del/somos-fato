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

-- ---------------------------------------------------------------- tela
create or replace function privado.va_resumo(e public.vertice_alunos_eventos) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', e.id, 'tipo', e.tipo, 'campos', to_jsonb(e.campos), 'origem', e.origem, 'criado_em', e.criado_em,
    'lido_em', e.lido_em, 'leituras', e.leituras, 'resultado', e.resultado, 'resultado_detalhe', e.resultado_detalhe, 'resultado_em', e.resultado_em,
    'convite_fo', e.convite_fo, 'convite_fo_em', e.convite_fo_em, 'oportunidade_id', e.oportunidade_id,
    'nome', coalesce((select case when p.anonimizada_em is null then p.nome else 'Titular com dados eliminados' end
                        from public.oportunidades o join public.pessoas p on p.id = o.pessoa_id where o.id = e.oportunidade_id), 'Registro eliminado'),
    'curso', (select c.nome || ' · ' || c.turno from public.oportunidades o join public.cursos c on c.id = o.curso_id where o.id = e.oportunidade_id),
    'codigo_vertice', (select c.codigo_vertice from public.oportunidades o join public.cursos c on c.id = o.curso_id where o.id = e.oportunidade_id),
    'tem_cpf', exists (select 1 from public.oportunidades o left join public.cadastros_candidato cc on cc.pessoa_id = o.pessoa_id
                        left join public.aceites_matricula a on a.oportunidade_id = o.id where o.id = e.oportunidade_id and coalesce(cc.cpf, a.cpf_candidato) is not null))
$$;

-- Quem vê o evento: gestor e secretaria com acesso ao curso; evento de registro eliminado, só quem tem acesso à IES.
create or replace function privado.va_ve(e public.vertice_alunos_eventos) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select privado.tem_acesso(e.ies_id, o.curso_id, array['gestor','secretaria']) from public.oportunidades o where o.id = e.oportunidade_id),
                  privado.tem_acesso_ies(e.ies_id, array['gestor','secretaria']))
$$;

create or replace function public.rpc_vertice_alunos(p_ies bigint, p_filtro text default 'todos')
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cfg public.vertice_alunos_config; v_conf boolean; desde timestamptz := now() - interval '30 days';
begin
  perform privado.autorizar(p_ies, 'vertice.ver');
  if p_filtro not in ('todos','aguardando','atencao','acolhidos','cancelados') then raise exception 'Filtro inválido' using errcode = '22023'; end if;
  select * into cfg from public.vertice_alunos_config where ies_id = p_ies;
  v_conf := privado.pode(p_ies, 'vertice.configurar');
  return jsonb_build_object(
    'pode_configurar', v_conf,
    'demonstracao', coalesce((select demonstracao from public.ies where id = p_ies), false),
    'config', jsonb_build_object('ativo', coalesce(cfg.ativo, false), 'ativado_em', cfg.ativado_em, 'contrato_declarado_em', cfg.contrato_declarado_em,
      'contrato_declarado_por', privado.nome_usuario(cfg.contrato_declarado_por),
      'chave', exists (select 1 from public.chaves_integracao k where k.ies_id = p_ies and k.revogada_em is null and 'vertice_alunos' = any (k.escopos)),
      'ultima_leitura', (select max(lido_em) from public.vertice_alunos_eventos where ies_id = p_ies)),
    'indicadores', (select jsonb_build_object(
        'efetivadas', count(*) filter (where e.tipo = 'efetivada' and e.criado_em >= desde),
        'aguardando', count(*) filter (where e.lido_em is null),
        'acolhidos', count(*) filter (where e.tipo = 'efetivada' and e.resultado = 'acolhido' and e.criado_em >= desde),
        'atencao', count(*) filter (where e.resultado in ('pendente_curso','erro')),
        'cancelados', count(*) filter (where e.tipo = 'cancelada' and e.criado_em >= desde),
        'convites', count(*) filter (where e.convite_fo is not null and e.criado_em >= desde),
        'convites_confirmados', count(*) filter (where e.convite_fo = 'confirmado' and e.criado_em >= desde))
      from public.vertice_alunos_eventos e where e.ies_id = p_ies and privado.va_ve(e)),
    'cursos', case when v_conf then (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'nome', c.nome || ' · ' || c.turno, 'campus', ca.nome,
                     'codigo_vertice', c.codigo_vertice) order by c.nome, c.turno, ca.nome), '[]'::jsonb)
                   from public.cursos c join public.campus ca on ca.id = c.campus_id where c.ies_id = p_ies) end,
    'eventos', (select coalesce(jsonb_agg(privado.va_resumo(e) order by e.id desc), '[]'::jsonb) from (
        select * from public.vertice_alunos_eventos x where x.ies_id = p_ies
           and case p_filtro when 'aguardando' then x.lido_em is null
                             when 'atencao' then x.resultado in ('pendente_curso','erro')
                             when 'acolhidos' then x.resultado = 'acolhido' and x.criado_em >= desde
                             when 'cancelados' then x.tipo in ('cancelada','removida') and x.criado_em >= desde
                             else x.criado_em >= desde or x.lido_em is null or x.resultado in ('pendente_curso','erro') end
           and privado.va_ve(x)
         order by x.id desc limit 200) e));
end $$;

-- Dados: {ativo, declaracao_contrato, cursos: [{id, codigo}], incluir_desde: 'AAAA-MM-DD'}
create or replace function public.rpc_vertice_alunos_configurar(p_ies bigint, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cfg public.vertice_alunos_config; v_ativo boolean; x jsonb; v_cod text; v_desde date; n_cursos int := 0; n_incl int := 0; o record; ligou boolean;
begin
  perform privado.autorizar(p_ies, 'vertice.configurar');
  if p_dados is null or jsonb_typeof(p_dados) <> 'object' then raise exception 'Dados inválidos' using errcode = '22023'; end if;
  insert into public.vertice_alunos_config(ies_id) values (p_ies) on conflict (ies_id) do nothing;
  select * into cfg from public.vertice_alunos_config where ies_id = p_ies for update;
  if p_dados ? 'cursos' then
    if jsonb_typeof(p_dados->'cursos') <> 'array' then raise exception 'Cursos: lista de {id, codigo}' using errcode = '22023'; end if;
    for x in select * from jsonb_array_elements(p_dados->'cursos') loop
      v_cod := nullif(trim(coalesce(x->>'codigo', '')), '');
      if v_cod is not null and v_cod !~ '^[A-Za-z0-9._-]{1,40}$' then raise exception 'Código da Vértice inválido: %', v_cod using errcode = '22023'; end if;
      update public.cursos set codigo_vertice = v_cod where id = (x->>'id')::bigint and ies_id = p_ies and codigo_vertice is distinct from v_cod;
      if not exists (select 1 from public.cursos where id = (x->>'id')::bigint and ies_id = p_ies) then raise exception 'Curso fora da instituição' using errcode = '22023'; end if;
      n_cursos := n_cursos + 1;
    end loop;
  end if;
  if coalesce((p_dados->>'declaracao_contrato')::boolean, false) and cfg.contrato_declarado_em is null then
    update public.vertice_alunos_config set contrato_declarado_por = (select auth.uid()), contrato_declarado_em = now() where ies_id = p_ies;
    cfg.contrato_declarado_em := now();
  end if;
  v_ativo := coalesce((p_dados->>'ativo')::boolean, cfg.ativo);
  if v_ativo and not cfg.ativo then
    if coalesce((select demonstracao from public.ies where id = p_ies), false) then
      perform privado.erro_http(409, '55000', 'Ambiente de demonstração: a ponte com a Vértice não é ligada');
    end if;
    if cfg.contrato_declarado_em is null then
      perform privado.erro_http(409, '55000', 'Para ligar, declare que o contrato com a Vértice cobre o compartilhamento dos dados dos alunos');
    end if;
  end if;
  ligou := v_ativo and not cfg.ativo;
  update public.vertice_alunos_config set ativo = v_ativo, ativado_em = case when ligou then now() else ativado_em end,
         atualizado_por = (select auth.uid()), atualizado_em = now() where ies_id = p_ies;
  if p_dados ? 'incluir_desde' then
    if not ligou then raise exception 'Matrículas anteriores só são incluídas ao ligar a ponte' using errcode = '22023'; end if;
    begin v_desde := (p_dados->>'incluir_desde')::date; exception when others then raise exception 'Data inválida' using errcode = '22023'; end;
    if v_desde < current_date - 180 or v_desde > current_date then raise exception 'Inclua matrículas efetivadas nos últimos 180 dias' using errcode = '22023'; end if;
    for o in select id from public.oportunidades where ies_id = p_ies and etapa = 'confirmado' and confirmada_em >= v_desde
               and not exists (select 1 from public.vertice_alunos_eventos e where e.oportunidade_id = oportunidades.id and e.tipo = 'efetivada') order by confirmada_em loop
      perform privado.va_enfileirar(o.id, 'efetivada', '{}', 'inclusao'); n_incl := n_incl + 1;
    end loop;
  end if;
  perform privado.auditar(p_ies, 'vertice.configurar', 'ies', p_ies::text, jsonb_strip_nulls(jsonb_build_object('ativo', v_ativo,
    'cursos', case when n_cursos > 0 then n_cursos end, 'incluidos', case when p_dados ? 'incluir_desde' then n_incl end,
    'contrato_declarado', case when coalesce((p_dados->>'declaracao_contrato')::boolean, false) then true end)));
  return jsonb_build_object('ativo', v_ativo, 'cursos', n_cursos, 'incluidos', n_incl);
end $$;

create or replace function public.rpc_vertice_alunos_reenviar(p_ies bigint, p_ops bigint[])
returns jsonb language plpgsql security definer set search_path = '' as $$
declare n int := 0; v bigint;
begin
  perform privado.autorizar(p_ies, 'vertice.configurar');
  if not privado.va_ativa(p_ies) then perform privado.erro_http(409, '55000', 'Ligue a ponte com a Vértice antes de reenviar'); end if;
  if p_ops is null or cardinality(p_ops) not between 1 and 200 then raise exception 'Escolha de 1 a 200 alunos' using errcode = '22023'; end if;
  for v in select id from public.oportunidades where ies_id = p_ies and etapa = 'confirmado' and id = any (p_ops) loop
    perform privado.va_enfileirar(v, 'efetivada', '{}', 'reenvio'); n := n + 1;
  end loop;
  if n = 0 then raise exception 'Nenhuma matrícula efetivada entre os escolhidos' using errcode = '22023'; end if;
  perform privado.auditar(p_ies, 'vertice.reenviar', 'ies', p_ies::text, jsonb_build_object('quantidade', n));
  return jsonb_build_object('reenviados', n);
end $$;

-- ---------------------------------------------------------------- demonstração
-- Eventos fictícios sobre as matrículas efetivadas da demonstração: acolhidos (com convite enviado ou confirmado),
-- curso sem correspondência, aluno sem CPF, aguardando leitura e um cancelamento. A ponte continua desligada.
create or replace function privado.semear_demo_vertice(p_ies bigint) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare o record; k int := 0; v_cod text; v_id bigint; t timestamptz;
begin
  insert into public.vertice_alunos_config(ies_id) values (p_ies) on conflict (ies_id) do nothing;
  update public.cursos set codigo_vertice = upper(left(regexp_replace(translate(lower(nome), 'áàâãéêíóôõúç', 'aaaaeeiooouc'), '[^a-z]', '', 'g'), 3)) || '-' || upper(left(turno, 1))
   where ies_id = p_ies and codigo_vertice is null and modalidade <> 'ead';
  for o in select x.id, x.confirmada_em, c.codigo_vertice from public.oportunidades x join public.cursos c on c.id = x.curso_id
            where x.ies_id = p_ies and x.etapa = 'confirmado' order by x.confirmada_em nulls last, x.id limit 8 loop
    k := k + 1; t := coalesce(o.confirmada_em, now() - (k || ' days')::interval);
    insert into public.vertice_alunos_eventos(ies_id, oportunidade_id, tipo, origem, criado_em, lido_em, leituras, resultado, resultado_detalhe, resultado_em, vertice_ref, convite_fo, convite_fo_em)
    values (p_ies, o.id, 'efetivada', 'demonstracao', t,
      case when k = 8 then null else t + interval '40 minutes' end, case when k = 8 then 0 else 1 end,
      case when o.codigo_vertice is null and k <> 8 then 'pendente_curso' when k = 7 then 'erro' when k = 8 then null else 'acolhido' end,
      case when o.codigo_vertice is null and k <> 8 then 'Curso sem código da Vértice (exemplo fictício)' when k = 7 then 'Aluno sem CPF no cadastro (exemplo fictício)' end,
      case when k = 8 then null else t + interval '41 minutes' end,
      case when k < 7 and o.codigo_vertice is not null then 'demo-' || o.id end,
      case when k < 7 and o.codigo_vertice is not null then (case when k % 2 = 0 then 'confirmado' else 'enviado' end) end,
      case when k < 7 and o.codigo_vertice is not null then t + interval '42 minutes' end)
    returning id into v_id;
  end loop;
  return jsonb_build_object('alunos_vertice', k);
end $$;

create or replace function privado.limpar_demo(p_ies bigint) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare t text; n int; total int := 0; passe int; restam int; manter constant text[] := array['ies','campus','cursos','escopos','usuarios','matriz_permissoes','auditoria',
  'convites','convites_usos','automacoes','trilhas_intervencao','documentos_exigidos','contratos_modelo','modelos_mensagem','integracoes','formularios',
  'funis','funil_versoes','funil_etapas','funil_cadencias','funil_metas','trilhas','modulos','rubricas','rubrica_criterios','cenarios','avaliacoes','pdis','progresso_modulos',
  'planos','objetivos','acoes','concorrencia','protocolos','chaves_integracao','videos','wa_config','vertice_alunos_config'];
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
  r := r || privado.semear_demo_vertice(v_ies);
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
  perform privado.auditar(p_ies, 'demo.restaurar', 'ies', p_ies::text, a || r);
  return a || r;
end $$;

-- Demonstrações existentes: só acrescenta os eventos fictícios.
do $$ declare i record; begin
  for i in select id from public.ies where demonstracao and not exists (select 1 from public.vertice_alunos_eventos e where e.ies_id = ies.id) loop
    perform privado.semear_demo_vertice(i.id);
  end loop;
end $$;

revoke execute on function privado.va_ativa(bigint), privado.va_enfileirar(bigint, text, text[], text), privado.va_gatilho_op(), privado.va_gatilho_pessoa(),
  privado.va_gatilho_cadastro(), privado.va_gatilho_registro(), privado.va_aluno(bigint), privado.va_item(public.vertice_alunos_eventos),
  privado.va_resumo(public.vertice_alunos_eventos), privado.va_ve(public.vertice_alunos_eventos), privado.semear_demo_vertice(bigint),
  privado.limpar_demo(bigint) from public, anon, authenticated;
revoke execute on all functions in schema public from public, anon;
grant execute on function public.rpc_criar_chave_integracao(bigint, text, text[]), public.rpc_vertice_alunos(bigint, text),
  public.rpc_vertice_alunos_configurar(bigint, jsonb), public.rpc_vertice_alunos_reenviar(bigint, bigint[]),
  public.rpc_master_criar_demo(text), public.rpc_restaurar_demo(bigint) to authenticated;
select privado.conceder_publico();
