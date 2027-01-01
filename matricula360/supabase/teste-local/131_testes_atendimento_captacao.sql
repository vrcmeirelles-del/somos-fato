-- Testes da migração 49: prazo de atendimento da captação (dias úteis) e bloco "atendimento" de rpc_api_indicadores.
\set ON_ERROR_STOP on
reset role;
create temp table a49 (chave text primary key, v text);
grant all on a49 to anon, authenticated;

-- dias úteis: sexta 15h + 2 = terça 15h; sábado 10h + 2 = terça 10h; segunda 9h + 2 = quarta 9h (America/Sao_Paulo)
select teste.ok(privado.somar_dias_uteis('2027-01-01 15:00-03', 2) = '2027-01-05 15:00-03'::timestamptz, 'sexta + 2 dias úteis = terça');
select teste.ok(privado.somar_dias_uteis('2027-01-02 10:00-03', 2) = '2027-01-05 10:00-03'::timestamptz, 'sábado + 2 dias úteis = terça');
select teste.ok(privado.somar_dias_uteis('2027-01-04 09:00-03', 2) = '2027-01-06 09:00-03'::timestamptz, 'segunda + 2 dias úteis = quarta');
select teste.ok(privado.somar_dias_uteis(null, 2) is null and privado.somar_dias_uteis(now(), -1) is null, 'entrada ausente ou negativa não vira prazo');
select teste.ok((select sla_captacao_dias_uteis from public.ies where id = 1) = 2, 'política padrão: 2 dias úteis');
select teste.erro($q$update public.ies set sla_captacao_dias_uteis = 0 where id = 1$q$, '23514', 'prazo fora de 1 a 10 dias úteis é recusado');

-- instituição isolada, dois cursos, casos controlados
insert into public.ies(nome) values ('Instituto Gama (fictício, teste 49)');
insert into a49 select 'ies', id::text from public.ies where nome = 'Instituto Gama (fictício, teste 49)';
insert into public.campus(ies_id, nome) select v::bigint, 'Sede' from a49 where chave = 'ies';
insert into public.cursos(ies_id, campus_id, nome, turno, modalidade, mensalidade_centavos)
select i.id, c.id, x.nome, 'noturno', 'presencial', 100000 from public.ies i join public.campus c on c.ies_id = i.id,
  (values ('Direito'), ('Pedagogia')) x(nome) where i.nome = 'Instituto Gama (fictício, teste 49)';
update public.cursos set codigo_vertice = 'DIR-N' where nome = 'Direito' and ies_id = (select v::bigint from a49 where chave = 'ies');
create function pg_temp.op(p_caso text, p_curso text, p_etapa text, p_idade interval) returns bigint language plpgsql as $$
declare v_ies bigint := (select v::bigint from a49 where chave = 'ies'); v_p bigint; v_o bigint;
begin
  insert into public.pessoas(ies_id, nome, email, base_legal, origem) values (v_ies, 'Caso ' || p_caso, lower(p_caso) || '@teste49.invalid', 'consentimento', 'teste')
  returning id into v_p;
  insert into public.oportunidades(ies_id, curso_id, pessoa_id, forma_ingresso, coorte, criado_em)
  values (v_ies, (select id from public.cursos where ies_id = v_ies and nome = p_curso), v_p, 'vestibular', '2027.1', now() - p_idade) returning id into v_o;
  if p_etapa <> 'novo' then update public.oportunidades set etapa = p_etapa where id = v_o; end if;
  insert into a49 values ('op_' || p_caso, v_o::text);
  return v_o;
end $$;
create function pg_temp.contato(p_caso text, p_tipo text, p_depois interval, p_direcao text default 'saida', p_agente boolean default false) returns void language sql as $$
  insert into public.interacoes(ies_id, oportunidade_id, tipo, resumo, usuario_id, em, direcao, autor)
  select o.ies_id, o.id, p_tipo, 'registro de teste', case when p_agente then null else teste.id('comercial_a') end, o.criado_em + p_depois, p_direcao,
         case when p_agente then 'agente' else 'equipe' end
    from public.oportunidades o where o.id = (select v::bigint from a49 where chave = 'op_' || p_caso);
$$;
select pg_temp.op('A', 'Direito', 'novo', '20 days');    select pg_temp.contato('A', 'ligacao', '1 hour');
select pg_temp.op('B', 'Direito', 'contato', '20 days'); select pg_temp.contato('B', 'whatsapp_manual', '10 days');
select pg_temp.op('C', 'Direito', 'novo', '20 days');    select pg_temp.contato('C', 'anotacao', '1 hour');
select pg_temp.op('D', 'Direito', 'novo', '20 days');    select pg_temp.contato('D', 'agente_ia', '1 minute', 'saida', true);
select pg_temp.op('E', 'Direito', 'novo', '20 days');
insert into public.tarefas(ies_id, oportunidade_id, tipo, vence_em, status, encerrada_em)
select o.ies_id, o.id, 'primeiro_contato', o.criado_em + interval '1 day', 'concluida', o.criado_em + interval '2 hours'
  from public.oportunidades o where o.id = (select v::bigint from a49 where chave = 'op_E');
select pg_temp.op('F', 'Direito', 'novo', '40 days');
select pg_temp.op('G', 'Direito', 'novo', '1 minute');
select pg_temp.op('H', 'Direito', 'contato', '20 days');
select pg_temp.op('I', 'Direito', 'novo', '20 days');    select pg_temp.contato('I', 'whatsapp_manual', '1 hour', 'entrada');
select pg_temp.op('J', 'Pedagogia', 'novo', '20 days');

insert into a49 select 'r', privado.atendimento_captacao((select v::bigint from a49 where chave = 'ies'), 2)::text;
create function pg_temp.curso(p_nome text) returns jsonb language sql as $$
  select c from a49, jsonb_array_elements(v::jsonb->'cursos') c
   where chave = 'r' and (c->>'curso_id')::bigint = (select id from public.cursos where nome = p_nome and ies_id = (select v::bigint from a49 where chave = 'ies')) $$;
select teste.ok((select v::jsonb->'politica'->>'versao' = 'captacao-sla-v1-2du' and (v::jsonb->'politica'->>'feriados_descontados')::boolean = false from a49 where chave = 'r'), 'política versionada declara os 2 dias úteis e que feriados não são descontados');
select teste.ok((pg_temp.curso('Direito')->>'sem_atendimento')::int = 4, 'estoque sem atendimento: anotação, agente, mensagem recebida e lead antigo (4)');
select teste.ok((pg_temp.curso('Direito')->>'prazos_vencidos')::int = 7, 'prazos vencidos nos últimos 30 dias: 7 (lead antigo e lead recente ficam fora)');
select teste.ok((pg_temp.curso('Direito')->>'no_prazo')::int = 2, 'no prazo: ligação em 1 hora e tarefa de primeiro contato concluída');
select teste.ok((pg_temp.curso('Direito')->>'fora_do_prazo')::int = 4, 'fora do prazo: contato depois do prazo e sem atendimento ainda em novo (4)');
select teste.ok((pg_temp.curso('Direito')->>'sem_registro')::int = 1, 'etapa avançada sem registro de contato não vira violação nem atendimento');
select teste.ok(pg_temp.curso('Direito')->>'codigo_vertice' = 'DIR-N' and pg_temp.curso('Pedagogia')->'codigo_vertice' = 'null'::jsonb, 'curso leva o código da Vértice quando cadastrado');
select teste.ok((pg_temp.curso('Pedagogia')->>'sem_atendimento')::int = 1 and (select (v::jsonb->'totais'->>'sem_atendimento')::int = 5 and (v::jsonb->'totais'->>'fora_do_prazo')::int = 5 from a49 where chave = 'r'), 'totais somam os cursos');
select teste.ok((select not exists (select 1 from jsonb_array_elements(v::jsonb->'cursos') c, jsonb_object_keys(c) k
                  where k not in ('curso_id','codigo_vertice','sem_atendimento','prazos_vencidos','no_prazo','fora_do_prazo','sem_registro')) from a49 where chave = 'r'), 'só contagens e identificadores de curso: nenhum dado pessoal');
update public.ies set sla_captacao_dias_uteis = 10 where id = (select v::bigint from a49 where chave = 'ies');
select teste.ok((privado.atendimento_captacao((select v::bigint from a49 where chave = 'ies'), 10)->'politica'->>'versao') = 'captacao-sla-v1-10du', 'mudar o prazo muda a versão da política');

-- pela API da Vértice: a chave de indicadores da IES 1 recebe o bloco e não vê a instituição de teste
update public.chaves_integracao set revogada_em = now() where ies_id = 1 and revogada_em is null;
set role authenticated;
select set_config('request.jwt.claims', '', false);
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
insert into a49 select 'chave', public.rpc_criar_chave_integracao(1, 'Vértice atendimento', array['indicadores'])->>'chave';
set role anon;
select set_config('request.jwt.claim.sub', '', false);
select teste.erro($q$select privado.atendimento_captacao(1, 2)$q$, '42501', 'anônimo não chama a função interna');
insert into a49 select 'api', public.rpc_api_indicadores((select v from a49 where chave = 'chave'))::text;
reset role;
select teste.ok((select v::jsonb->>'contrato' = 'm360.indicadores.v1' and v::jsonb->'atendimento'->'politica'->>'versao' = 'captacao-sla-v1-2du' from a49 where chave = 'api'), 'API: contrato v1 com o bloco de atendimento');
select teste.ok((select not exists (select 1 from jsonb_array_elements(v::jsonb->'atendimento'->'cursos') c
                  where (c->>'curso_id')::bigint not in (select id from public.cursos where ies_id = 1)) from a49 where chave = 'api'), 'API: só cursos da própria instituição');
select teste.ok((select has_function_privilege('authenticated', 'privado.atendimento_captacao(bigint,int)', 'execute') = false), 'usuário autenticado não chama a função interna');
