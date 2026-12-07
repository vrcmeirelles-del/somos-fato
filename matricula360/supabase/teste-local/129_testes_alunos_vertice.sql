-- Testes da migração 47: ponte de alunos com a Vértice (eventos na efetivação, API de leitura e resultado, tela, demonstração).
\set ON_ERROR_STOP on
reset role;
create temp table vz (chave text primary key, v text);
grant all on vz to anon, authenticated;
create function pg_temp.ev(p_op bigint) returns setof public.vertice_alunos_eventos language sql security definer as $$
  select * from public.vertice_alunos_eventos where oportunidade_id = p_op order by id $$;
create function pg_temp.vv(p text) returns text language sql security definer as $$ select v from vz where chave = p $$;
-- efetiva pelo caminho íntegro (matrícula comercial com as três validações e depois confirmação)
create function pg_temp.efetivar(p_op bigint, p_em timestamptz default now()) returns void language plpgsql as $$
begin
  update public.oportunidades set etapa = 'matricula_comercial', val_documental = true, val_financeira = true, val_academica = true where id = p_op and etapa <> 'matricula_comercial';
  update public.oportunidades set etapa = 'confirmado', confirmada_em = p_em where id = p_op;
end $$;

-- quatro alunos próprios do teste (três de Direito, um de Administração), isolados do que as baterias anteriores criaram
do $$ declare k int; v_p bigint; v_o bigint; begin
  for k in 1..4 loop
    insert into public.pessoas(ies_id, nome, email, telefone, base_legal, origem)
    values (1, 'Aluno Vértice ' || k || ' (fictício)', 'vz' || k || '@exemplo.invalid', '6190047000' || k, 'procedimentos_preliminares_contrato', 'Teste 129') returning id into v_p;
    insert into public.oportunidades(ies_id, curso_id, pessoa_id, forma_ingresso, coorte) values (1, case when k = 4 then 2 else 1 end, v_p, 'vestibular', '2027.1') returning id into v_o;
    insert into vz values ('op' || k, v_o::text);
  end loop;
end $$;
-- matrículas efetivadas pelas baterias anteriores ficam fora da janela de inclusão
update public.oportunidades set confirmada_em = now() - interval '300 days' where ies_id = 1 and etapa = 'confirmado';
select teste.ok((select count(*) = 4 from vz where chave like 'op%' and v is not null), 'oportunidades de teste disponíveis');

select teste.ok((select count(*) = 2 from public.matriz_permissoes where operacao like 'vertice.%'), 'permissões da ponte com a Vértice na matriz');
select teste.ok(not has_function_privilege('anon', 'public.rpc_vertice_alunos(bigint,text)', 'execute')
  and has_function_privilege('anon', 'public.rpc_api_vertice_alunos(text,bigint,integer)', 'execute')
  and has_function_privilege('anon', 'public.rpc_api_vertice_alunos_resultado(text,jsonb)', 'execute'), 'tela só autenticada; API pela chave');
select teste.erro($q$insert into public.vertice_alunos_config(ies_id, ativo) values (2, true)$q$, '23514', 'ligar exige a declaração do contrato (restrição)');

-- ---------------------------------------------------------------- ponte desligada: nada é registrado
select pg_temp.efetivar(pg_temp.vv('op1')::bigint, now() - interval '2 days');
select teste.ok(not exists (select 1 from pg_temp.ev(pg_temp.vv('op1')::bigint)), 'ponte desligada: efetivação não gera evento');

-- ---------------------------------------------------------------- configuração
set role authenticated;
select set_config('request.jwt.claims', '', false);
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
select teste.erro($q$select public.rpc_vertice_alunos(1)$q$, '42501', 'comercial não vê a ponte');
select teste.erro($q$select public.rpc_vertice_alunos_configurar(1, '{"ativo":true}')$q$, '42501', 'comercial não configura');
select set_config('request.jwt.claim.sub', teste.id('secretaria_a')::text, false);
select teste.erro($q$select public.rpc_vertice_alunos_configurar(1, '{"ativo":true}')$q$, '42501', 'secretaria não configura');
select set_config('request.jwt.claim.sub', teste.id('gestor_b')::text, false);
select teste.erro($q$select public.rpc_vertice_alunos(1)$q$, 'P0002', 'gestor de outra instituição não vê');
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select teste.erro($q$select public.rpc_vertice_alunos_configurar(1, '{"ativo":true}')$q$, '55000', 'sem declaração do contrato a ponte não liga');
select teste.erro($q$select public.rpc_vertice_alunos_configurar(1, '{"cursos":[{"id":1,"codigo":"DIR N!"}]}')$q$, '22023', 'código da Vértice validado');
select teste.erro($q$select public.rpc_vertice_alunos_configurar(1, '{"incluir_desde":"2026-01-01"}')$q$, '22023', 'inclusão de anteriores só ao ligar');
select teste.erro(format('select public.rpc_vertice_alunos_configurar(1, %L)', jsonb_build_object('ativo', true, 'declaracao_contrato', true, 'incluir_desde', (current_date - 200)::text)),
  '22023', 'inclusão limitada aos últimos 180 dias');
select teste.erro($q$select public.rpc_criar_chave_integracao(1, 'Mista', array['vertice_alunos','leads'])$q$, '22023', 'chave de alunos não se mistura com outro escopo');
insert into vz select 'r_cfg', public.rpc_vertice_alunos_configurar(1, jsonb_build_object('ativo', true, 'declaracao_contrato', true,
  'cursos', jsonb_build_array(jsonb_build_object('id', 1, 'codigo', 'DIR-N')), 'incluir_desde', (current_date - 7)::text))::text;
reset role;
select teste.ok((pg_temp.vv('r_cfg')::jsonb->>'incluidos')::int = 1 and (pg_temp.vv('r_cfg')::jsonb->>'ativo')::boolean, 'ponte ligada com a matrícula efetivada da última semana incluída');
select teste.ok((select c.ativo and c.contrato_declarado_por = teste.id('gestor_a') and c.ativado_em is not null from public.vertice_alunos_config c where c.ies_id = 1),
  'declaração do contrato registrada com quem e quando');
select teste.ok((select codigo_vertice = 'DIR-N' from public.cursos where id = 1), 'correspondência de curso gravada');
select teste.ok((select count(*) = 1 and bool_and(tipo = 'efetivada' and origem = 'inclusao') from pg_temp.ev(pg_temp.vv('op1')::bigint)), 'matrícula anterior entra como inclusão');
select teste.ok(exists (select 1 from public.auditoria where acao = 'vertice.configurar' and ies_id = 1 and (dados->>'ativo')::boolean and (dados->>'contrato_declarado')::boolean),
  'configuração auditada');

-- ---------------------------------------------------------------- eventos automáticos
update public.oportunidades set etapa = 'matricula_comercial', val_documental = true, val_financeira = true, val_academica = true where id = pg_temp.vv('op2')::bigint;
select teste.ok(not exists (select 1 from pg_temp.ev(pg_temp.vv('op2')::bigint)), 'matrícula comercial ainda não gera evento');
select pg_temp.efetivar(pg_temp.vv('op2')::bigint);
select teste.ok((select count(*) = 1 and bool_and(tipo = 'efetivada' and origem = 'automatica') from pg_temp.ev(pg_temp.vv('op2')::bigint)), 'efetivação gera o evento na hora');
update public.pessoas set email = 'aluno.op2@exemplo.invalid' where id = (select pessoa_id from public.oportunidades where id = pg_temp.vv('op2')::bigint);
insert into public.cadastros_candidato(pessoa_id, ies_id, cpf) select pessoa_id, 1, '52998224725' from public.oportunidades where id = pg_temp.vv('op2')::bigint
  on conflict (pessoa_id) do update set cpf = excluded.cpf;
select teste.ok((select count(*) = 1 from pg_temp.ev(pg_temp.vv('op2')::bigint)), 'alteração antes da leitura não duplica: os dados vão na leitura');

-- ---------------------------------------------------------------- API de leitura
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
insert into vz select 'chave', public.rpc_criar_chave_integracao(1, 'Vértice alunos', array['vertice_alunos'])->>'chave';
insert into vz select 'chave_wa', public.rpc_criar_chave_integracao(1, 'Outra', array['whatsapp'])->>'chave';
set role anon;
select teste.erro(format('select public.rpc_api_vertice_alunos(%L)', pg_temp.vv('chave_wa')), '42501', 'chave de outro escopo não lê alunos');
select teste.erro($q$select public.rpc_api_vertice_alunos('m360_0000')$q$, '28000', 'chave inválida recusada');
insert into vz select 'l1', public.rpc_api_vertice_alunos(pg_temp.vv('chave'), 0, 100)::text;
reset role;
select teste.ok(jsonb_array_length(pg_temp.vv('l1')::jsonb->'itens') = 2 and not (pg_temp.vv('l1')::jsonb->>'ha_mais')::boolean, 'leitura devolve os dois eventos');
select teste.ok((select i->'aluno'->>'cpf' = '52998224725' and i->'aluno'->>'email' = 'aluno.op2@exemplo.invalid' and i->'aluno'->'curso'->>'codigo_vertice' = 'DIR-N'
                   and i->'aluno'->>'situacao' = 'efetivada' and i->'aluno'->>'coorte' ~ '^\d{4}\.[12]$' and i->>'tipo' = 'efetivada'
                   from jsonb_array_elements(pg_temp.vv('l1')::jsonb->'itens') i where (i->'aluno'->>'id_m360')::bigint = pg_temp.vv('op2')::bigint),
  'dados do aluno montados na leitura (CPF, e-mail atualizado, curso com código da Vértice)');
select teste.ok((select bool_and(not (i->'aluno' ? 'rg') and not (i->'aluno' ? 'endereco') and not (i->'aluno' ? 'responsavel_cpf') and not (i ? 'documentos'))
                   from jsonb_array_elements(pg_temp.vv('l1')::jsonb->'itens') i), 'sem documentos, endereço, RG ou dados do representante');
select teste.ok((select i->'aluno'->>'celular' is null or i->'aluno'->>'celular' ~ '^\+55\d{10,11}$' from jsonb_array_elements(pg_temp.vv('l1')::jsonb->'itens') i
                   where (i->'aluno'->>'id_m360')::bigint = pg_temp.vv('op2')::bigint), 'celular no formato internacional');
select teste.ok((select bool_and(lido_em is not null and leituras = 1) from public.vertice_alunos_eventos where ies_id = 1), 'leitura registrada nos eventos');
select teste.ok((select (dados->>'quantidade')::int = 2 and dados::text not like '%52998224725%' from public.auditoria where acao = 'vertice.alunos_lidos' and ies_id = 1 order by id desc limit 1),
  'leitura auditada sem dado pessoal na auditoria');
set role anon;
insert into vz select 'l2', public.rpc_api_vertice_alunos(pg_temp.vv('chave'), (pg_temp.vv('l1')::jsonb->>'ultimo_id')::bigint)::text;
reset role;
select teste.ok(jsonb_array_length(pg_temp.vv('l2')::jsonb->'itens') = 0 and (pg_temp.vv('l2')::jsonb->>'ultimo_id')::bigint = (pg_temp.vv('l1')::jsonb->>'ultimo_id')::bigint,
  'cursor: nada novo depois do último lido');

-- ---------------------------------------------------------------- atualizações, cancelamento e eliminação
update public.pessoas set telefone = '61988847777' where id = (select pessoa_id from public.oportunidades where id = pg_temp.vv('op2')::bigint);
update public.pessoas set nome = 'Aluno Op2 (fictício)' where id = (select pessoa_id from public.oportunidades where id = pg_temp.vv('op2')::bigint);
insert into public.registros_academicos(oportunidade_id, ies_id, situacao, numero_matricula) values (pg_temp.vv('op2')::bigint, 1, 'registrado', '2027100123')
  on conflict (oportunidade_id) do update set numero_matricula = excluded.numero_matricula;
select teste.ok((select count(*) = 1 and bool_and(campos @> array['celular','nome','numero_matricula']) from pg_temp.ev(pg_temp.vv('op2')::bigint) where tipo = 'atualizada'),
  'alterações depois da leitura viram um único evento de atualização');
update public.pessoas set optout_whatsapp = true where id = (select pessoa_id from public.oportunidades where id = pg_temp.vv('op1')::bigint);
select teste.ok((select campos = array['contato'] from pg_temp.ev(pg_temp.vv('op1')::bigint) where tipo = 'atualizada'), 'descadastro do WhatsApp acompanha o aluno');
update public.pessoas set nome = 'Sem efetivação' where id = (select pessoa_id from public.oportunidades where id = pg_temp.vv('op3')::bigint);
select teste.ok(not exists (select 1 from pg_temp.ev(pg_temp.vv('op3')::bigint)), 'quem não foi efetivado não gera evento');
update public.oportunidades set etapa = 'cancelado', cancelada_em = now() where id = pg_temp.vv('op2')::bigint;
select teste.ok(exists (select 1 from pg_temp.ev(pg_temp.vv('op2')::bigint) where tipo = 'cancelada'), 'cancelamento (inclusive arrependimento) gera evento');
select pg_temp.efetivar(pg_temp.vv('op4')::bigint);
set role anon;
insert into vz select 'l3', public.rpc_api_vertice_alunos(pg_temp.vv('chave'), (pg_temp.vv('l1')::jsonb->>'ultimo_id')::bigint)::text;
reset role;
select teste.ok((select i->'aluno'->>'celular' = '+5561988847777' and i->'aluno'->>'nome' = 'Aluno Op2 (fictício)' and i->'aluno'->>'numero_matricula' = '2027100123'
                   from jsonb_array_elements(pg_temp.vv('l3')::jsonb->'itens') i where i->>'tipo' = 'atualizada' and (i->'aluno'->>'id_m360')::bigint = pg_temp.vv('op2')::bigint),
  'atualização traz o cadastro corrente e o número de matrícula');
select teste.ok((select not (i->'aluno' ? 'nome') and not (i->'aluno' ? 'cpf') and i->>'cancelada_em' is not null
                   from jsonb_array_elements(pg_temp.vv('l3')::jsonb->'itens') i where i->>'tipo' = 'cancelada'), 'cancelamento leva só o identificador');
select teste.ok((select i->'aluno'->'curso'->>'codigo_vertice' is null and i->'aluno'->'curso'->>'nome' is not null
                   from jsonb_array_elements(pg_temp.vv('l3')::jsonb->'itens') i where (i->'aluno'->>'id_m360')::bigint = pg_temp.vv('op4')::bigint),
  'curso sem correspondência vai sem código (a Vértice devolve pendente)');
update public.pessoas set anonimizada_em = now() where id = (select pessoa_id from public.oportunidades where id = pg_temp.vv('op1')::bigint);
select teste.ok(exists (select 1 from pg_temp.ev(pg_temp.vv('op1')::bigint) where tipo = 'removida'), 'eliminação de dados do titular gera "removida"');
set role anon;
insert into vz select 'l4', public.rpc_api_vertice_alunos(pg_temp.vv('chave'), (pg_temp.vv('l3')::jsonb->>'ultimo_id')::bigint)::text;
reset role;
select teste.ok((select bool_and(i->>'tipo' = 'removida' and not (i->'aluno' ? 'nome')) from jsonb_array_elements(pg_temp.vv('l4')::jsonb->'itens') i), 'removida não leva dado pessoal');
select teste.ok((select bool_and(privado.va_item(e)->>'tipo' = 'removida' and not (privado.va_item(e)->'aluno' ? 'nome')) from pg_temp.ev(pg_temp.vv('op1')::bigint) e),
  'evento relido de titular eliminado também sai como removida, sem dados');

-- ---------------------------------------------------------------- resultado da acolhida
insert into public.registros_academicos(oportunidade_id, ies_id, situacao, numero_matricula) values (pg_temp.vv('op4')::bigint, 1, 'registrado', '2027100124')
  on conflict (oportunidade_id) do nothing;
insert into vz select 'ev4', (select id from pg_temp.ev(pg_temp.vv('op4')::bigint) where tipo = 'efetivada')::text;
set role anon;
insert into vz select 'res', public.rpc_api_vertice_alunos_resultado(pg_temp.vv('chave'), jsonb_build_array(
  jsonb_build_object('evento_id', pg_temp.vv('ev4')::bigint, 'resultado', 'acolhido', 'vertice_ref', 'stu-0004', 'convite_fato_ordem', 'enviado'),
  jsonb_build_object('id_m360', pg_temp.vv('op2')::bigint, 'resultado', 'pendente_curso', 'detalhe', 'Curso sem correspondência'),
  jsonb_build_object('evento_id', pg_temp.vv('ev4')::bigint, 'resultado', 'aprovado'),
  jsonb_build_object('evento_id', 999999999, 'resultado', 'acolhido')))::text;
reset role;
select teste.ok((pg_temp.vv('res')::jsonb->>'registrados')::int = 2 and (pg_temp.vv('res')::jsonb->>'ignorados')::int = 2, 'resultado registrado; inválido e inexistente ignorados');
select teste.ok((select resultado = 'acolhido' and vertice_ref = 'stu-0004' and convite_fo = 'enviado' from public.vertice_alunos_eventos where id = pg_temp.vv('ev4')::bigint),
  'acolhida e convite ao Fato & Ordem gravados');
select teste.ok((select acolhido_em is not null from public.registros_academicos where oportunidade_id = pg_temp.vv('op4')::bigint)
  and privado.etapa_comercial(pg_temp.vv('op4')::bigint)->>'codigo' = '13', 'acolhida aparece na etapa comercial (13 Acolhimento)');
select teste.ok(exists (select 1 from public.auditoria where acao = 'vertice.aluno_acolhido' and entidade_id = pg_temp.vv('op4')), 'acolhida auditada na ficha');
set role anon;
select public.rpc_api_vertice_alunos_resultado(pg_temp.vv('chave'), jsonb_build_array(jsonb_build_object('id_m360', pg_temp.vv('op4')::bigint, 'convite_fato_ordem', 'confirmado')));
reset role;
select teste.ok((select convite_fo = 'confirmado' from public.vertice_alunos_eventos where id = pg_temp.vv('ev4')::bigint)
  and exists (select 1 from public.auditoria where acao = 'vertice.convite_fato_ordem' and dados->>'situacao' = 'confirmado'), 'confirmação do aluno no Fato & Ordem registrada depois');

-- ---------------------------------------------------------------- tela
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
insert into vz select 'tela', public.rpc_vertice_alunos(1, 'todos')::text;
select teste.erro($q$select public.rpc_vertice_alunos(1, 'x')$q$, '22023', 'filtro validado');
select set_config('request.jwt.claim.sub', teste.id('secretaria_a')::text, false);
insert into vz select 'tela_sec', public.rpc_vertice_alunos(1, 'atencao')::text;
select teste.erro(format('select public.rpc_vertice_alunos_reenviar(1, array[%s]::bigint[])', pg_temp.vv('op4')), '42501', 'secretaria não reenvia');
reset role;
select teste.ok((pg_temp.vv('tela')::jsonb->'config'->>'ativo')::boolean and (pg_temp.vv('tela')::jsonb->'config'->>'chave')::boolean
  and jsonb_array_length(pg_temp.vv('tela')::jsonb->'cursos') >= 2 and jsonb_array_length(pg_temp.vv('tela')::jsonb->'eventos') = 7, 'painel do gestor com configuração, cursos e eventos');
select teste.ok(pg_temp.vv('tela_sec')::jsonb->'cursos' = 'null'::jsonb and not (pg_temp.vv('tela_sec')::jsonb->>'pode_configurar')::boolean
  and (select bool_and(e->>'resultado' in ('pendente_curso','erro')) from jsonb_array_elements(pg_temp.vv('tela_sec')::jsonb->'eventos') e)
  and jsonb_array_length(pg_temp.vv('tela_sec')::jsonb->'eventos') = 1, 'secretaria vê os alunos que pedem atenção, sem configuração');
select teste.ok((select bool_and(e ? 'nome' and not (e ? 'cpf')) from jsonb_array_elements(pg_temp.vv('tela')::jsonb->'eventos') e), 'tela mostra nome, nunca o CPF');

-- ---------------------------------------------------------------- reenvio e desligamento
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select teste.erro(format('select public.rpc_vertice_alunos_reenviar(1, array[%s]::bigint[])', pg_temp.vv('op2')), '22023', 'cancelada não é reenviada');
select public.rpc_vertice_alunos_configurar(1, '{"cursos":[{"id":2,"codigo":"ADM-E"}]}');
select public.rpc_vertice_alunos_reenviar(1, array[pg_temp.vv('op4')::bigint]);
reset role;
select teste.ok((select count(*) = 2 from pg_temp.ev(pg_temp.vv('op4')::bigint) where tipo = 'efetivada')
  and exists (select 1 from pg_temp.ev(pg_temp.vv('op4')::bigint) where origem = 'reenvio' and lido_em is null), 'reenvio depois de corrigir o curso');
select teste.ok(exists (select 1 from public.auditoria where acao = 'vertice.reenviar' and ies_id = 1), 'reenvio auditado');
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select public.rpc_vertice_alunos_configurar(1, '{"ativo":false}');
reset role;
select pg_temp.efetivar(pg_temp.vv('op3')::bigint);
select teste.ok(not exists (select 1 from pg_temp.ev(pg_temp.vv('op3')::bigint)), 'ponte desligada: nova efetivação não gera evento');
set role anon;
select teste.erro(format('select public.rpc_api_vertice_alunos(%L)', pg_temp.vv('chave')), '57014', 'ponte desligada: API responde indisponível');
reset role;

-- ---------------------------------------------------------------- demonstração
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('master')::text, false);
insert into vz select 'demo', public.rpc_master_criar_demo('Demonstração 47 (fictícia)')->>'ies_id';
reset role;
select teste.ok((select count(*) between 1 and 8 and bool_and(origem = 'demonstracao') and count(*) filter (where resultado = 'acolhido') >= 1
                   from public.vertice_alunos_eventos where ies_id = pg_temp.vv('demo')::bigint), 'demonstração com alunos fictícios acolhidos');
select teste.ok(not coalesce((select ativo from public.vertice_alunos_config where ies_id = pg_temp.vv('demo')::bigint), false), 'na demonstração a ponte fica desligada');
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('master')::text, false);
select public.rpc_restaurar_demo(pg_temp.vv('demo')::bigint);
select teste.erro(format('select public.rpc_vertice_alunos_configurar(%s, %L)', pg_temp.vv('demo'), '{"ativo":true,"declaracao_contrato":true}'), 'P0002',
  'master sem papel na demonstração não configura');
reset role;
select teste.ok((select count(*) >= 1 from public.vertice_alunos_eventos where ies_id = pg_temp.vv('demo')::bigint)
  and exists (select 1 from public.vertice_alunos_config where ies_id = pg_temp.vv('demo')::bigint), 'restaurar recria os eventos e mantém a configuração');
