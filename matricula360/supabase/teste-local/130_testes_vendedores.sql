-- Testes da migração 48: vendedor externo, link pessoal, atribuição, disputa e comissões de valor fixo.
\set ON_ERROR_STOP on
reset role;
create temp table v48 (chave text primary key, v text);
grant all on v48 to anon, authenticated;
create or replace function pg_temp.vv(p text) returns text language sql security definer as $$ select v from v48 where chave = p $$;
create or replace function pg_temp.vend_id(p_cod text) returns bigint language sql security definer as $$ select id from public.vendedores where codigo = p_cod $$;
create or replace function pg_temp.com(p_op bigint) returns setof public.comissoes language sql security definer as $$
  select * from public.comissoes where oportunidade_id = p_op order by id $$;
create or replace function pg_temp.venda(p_op bigint) returns text language sql security definer as $$
  select situacao from public.vendas_externas where oportunidade_id = p_op $$;
create or replace function pg_temp.efetivar(p_op bigint, p_em timestamptz default now()) returns void language plpgsql as $$
begin
  update public.oportunidades set etapa = 'matricula_comercial', val_documental = true, val_financeira = true, val_academica = true where id = p_op and etapa <> 'matricula_comercial';
  update public.oportunidades set etapa = 'confirmado', confirmada_em = p_em where id = p_op;
end $$;
create or replace function pg_temp.op_por_email(p_email text, p_curso bigint) returns bigint language sql security definer as $$
  select o.id from public.oportunidades o join public.pessoas p on p.id = o.pessoa_id where p.email = p_email and o.curso_id = p_curso order by o.id desc limit 1 $$;

-- usuário que vai virar vendedor externo (via convite)
insert into teste.usuario values ('vendedor_a', '00000000-0000-0000-0000-000000048a01'), ('vendedor_b', '00000000-0000-0000-0000-000000048b01');
insert into auth.users(id, email) values ('00000000-0000-0000-0000-000000048a01', 'vendedor.a@exemplo.invalid'), ('00000000-0000-0000-0000-000000048b01', 'vendedor.b@exemplo.invalid');
-- formulário de base do link (cursos 1 presencial e 2 EAD, período 2027.1)
insert into public.formularios(ies_id, slug, titulo, cursos, coorte, texto_consentimento, criado_por)
values (1, 'vendedores-teste-48', 'Matrícula com vendedor (teste)', array[1,2]::bigint[], '2027.1',
        'Autorizo a instituição fictícia a tratar meus dados para o processo de matrícula, conforme a política de privacidade.', teste.id('gestor_a'));
insert into v48 select 'form', id::text from public.formularios where slug = 'vendedores-teste-48';
-- pessoa já em atendimento pela equipe (para a disputa)
do $$ declare v_p bigint; v_o bigint; begin
  insert into public.pessoas(ies_id, nome, email, telefone, base_legal, origem) values (1, 'Disputa Quarenta e Oito (fictícia)', 'disputa48@exemplo.invalid', '61900480001', 'consentimento', 'Teste 130') returning id into v_p;
  insert into public.oportunidades(ies_id, curso_id, pessoa_id, forma_ingresso, coorte, etapa) values (1, 1, v_p, 'vestibular', '2027.1', 'contato') returning id into v_o;
  insert into v48 values ('op_equipe', v_o::text);
end $$;

select teste.ok((select count(*) = 4 from public.matriz_permissoes where operacao like 'comissoes.%' or operacao = 'vendas.decidir'), 'permissões de comissões na matriz');
select teste.ok(has_function_privilege('anon', 'public.rpc_publico_vendedor(text)', 'execute')
  and has_function_privilege('anon', 'public.rpc_publico_inscrever_vendedor(text,jsonb)', 'execute')
  and not has_function_privilege('anon', 'public.rpc_vendedor_painel(bigint)', 'execute')
  and not has_function_privilege('anon', 'public.rpc_comissoes(bigint,jsonb)', 'execute'), 'link público para anon; painéis só autenticados');
select teste.erro($q$insert into public.escopos(usuario_id, ies_id, abrangencia, papel) values ('00000000-0000-0000-0000-0000000000a1', 1, 'ies', 'qualquer')$q$, '23514', 'papel fora da lista é recusado (regra restaurada)');
select teste.erro($q$insert into public.escopos(usuario_id, ies_id, abrangencia, curso_id, papel) values ('00000000-0000-0000-0000-0000000000a1', 1, 'curso', 1, 'vendedor_externo')$q$, '23514', 'vendedor só com abrangência da instituição');
select teste.erro($q$insert into public.vendas_config(ies_id, ativo) values (2, true)$q$, '23514', 'ligar exige formulário e declaração (restrição)');
select teste.ok(privado.vc_categoria(1) = 'graduacao_presencial' and privado.vc_categoria(2) = 'graduacao_ead', 'categoria: presencial e EAD');
insert into public.cursos(ies_id, campus_id, nome, turno, modalidade, mensalidade_centavos, desconto_max_pct, nivel) values (2, 2, 'MBA Teste 48', 'ead', 'semipresencial', 50000, 10, 'pos');
insert into public.cursos(ies_id, campus_id, nome, turno, modalidade, mensalidade_centavos, desconto_max_pct) values (2, 2, 'Semi Teste 48', 'noturno', 'semipresencial', 50000, 10);
select teste.ok(privado.vc_categoria((select id from public.cursos where nome = 'MBA Teste 48')) = 'pos'
  and privado.vc_categoria((select id from public.cursos where nome = 'Semi Teste 48')) = 'graduacao_ead', 'categoria: pós e semipresencial (conta como EAD)');
delete from public.cursos where nome in ('MBA Teste 48', 'Semi Teste 48');

-- ---------------------------------------------------------------- convite e acesso do vendedor
set role authenticated;
select set_config('request.jwt.claims', '', false);
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select teste.erro($q$select public.rpc_criar_convite(1, '{"papel":"vendedor_externo","email":"vendedor.a@exemplo.invalid","curso_id":1}')$q$, '22023', 'convite de vendedor por curso é recusado');
insert into v48 select 'conv_a', public.rpc_criar_convite(1, '{"papel":"vendedor_externo","email":"vendedor.a@exemplo.invalid","nome":"Valéria Vendedora"}')->>'codigo';
insert into v48 select 'conv_b', public.rpc_criar_convite(1, '{"papel":"vendedor_externo","email":"vendedor.b@exemplo.invalid","nome":"Vítor Vendedor"}')->>'codigo';
select set_config('request.jwt.claim.sub', teste.id('vendedor_a')::text, false);
select set_config('request.jwt.claims', '{"email":"vendedor.a@exemplo.invalid"}', false);
select teste.ok(public.rpc_aceitar_convite(pg_temp.vv('conv_a'))->>'papel' = 'vendedor_externo', 'vendedor aceita o convite');
select set_config('request.jwt.claim.sub', teste.id('vendedor_b')::text, false);
select set_config('request.jwt.claims', '{"email":"vendedor.b@exemplo.invalid"}', false);
select teste.ok(public.rpc_aceitar_convite(pg_temp.vv('conv_b'))->>'papel' = 'vendedor_externo', 'segundo vendedor aceita o convite');
select set_config('request.jwt.claims', '', false);

select set_config('request.jwt.claim.sub', teste.id('vendedor_a')::text, false);
select teste.ok(not privado.ve_ies(1), 'vendedor não "vê" a instituição');
select teste.erro($q$select public.rpc_estrutura(1)$q$, 'P0002', 'vendedor não lê a estrutura da instituição');
select teste.erro($q$select public.rpc_comissoes(1)$q$, 'P0002', 'vendedor não lê o painel de comissões da equipe');
select teste.ok((select count(*) = 0 from public.oportunidades), 'vendedor não lê oportunidades direto (RLS)');
select teste.ok((select count(*) = 0 from public.pessoas), 'vendedor não lê pessoas direto (RLS)');
insert into v48 select 'painel0', public.rpc_vendedor_painel()::text;
select teste.ok((pg_temp.vv('painel0')::jsonb->'vendedor'->>'codigo') ~ '^[a-f0-9]{10}$' and not (pg_temp.vv('painel0')::jsonb->>'link_ativo')::boolean,
  'primeiro acesso cria o código do link; recurso ainda desligado');
insert into v48 select 'cod_a', pg_temp.vv('painel0')::jsonb->'vendedor'->>'codigo';
select teste.erro(format('select public.rpc_vendedor_cadastrar(1, %L)', '{"nome":"X Y Z","email":"x@exemplo.invalid","curso_id":1,"autorizado_pelo_candidato":true}'),
  'P0002', 'recurso desligado: vendedor não cadastra');
select set_config('request.jwt.claim.sub', teste.id('vendedor_b')::text, false);
insert into v48 select 'cod_b', public.rpc_vendedor_painel()->'vendedor'->>'codigo';
set role anon;
select set_config('request.jwt.claim.sub', '', false);
select teste.erro(format('select public.rpc_publico_vendedor(%L)', pg_temp.vv('cod_a')), 'P0002', 'link não abre com o recurso desligado');

-- ---------------------------------------------------------------- configuração
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
select teste.erro($q$select public.rpc_comissoes(1)$q$, '42501', 'comercial não vê comissões');
select set_config('request.jwt.claim.sub', teste.id('financeiro_a')::text, false);
select teste.ok((public.rpc_comissoes(1)->>'pode_pagar')::boolean and not (public.rpc_comissoes(1)->>'pode_configurar')::boolean, 'financeiro vê e paga, não configura');
select teste.erro($q$select public.rpc_comissoes_configurar(1, '{"ativo":true}')$q$, '42501', 'financeiro não configura');
select set_config('request.jwt.claim.sub', teste.id('gestor_b')::text, false);
select teste.erro($q$select public.rpc_comissoes(1)$q$, 'P0002', 'gestor de outra instituição não vê');
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select teste.erro($q$select public.rpc_comissoes_configurar(1, '{"ativo":true}')$q$, '22023', 'ligar exige formulário de base');
select teste.erro(format('select public.rpc_comissoes_configurar(1, %L)', jsonb_build_object('formulario_id', pg_temp.vv('form')::bigint, 'ativo', true)), '22023', 'ligar exige a declaração do contrato');
select teste.erro(format('select public.rpc_comissoes_configurar(1, %L)', jsonb_build_object('declaracao_contrato', true, 'ativo', true)), '22023', 'ligar exige os três valores da tabela');
select teste.erro($q$select public.rpc_comissoes_configurar(1, '{"valores":{"pos":-1}}')$q$, '22023', 'valor negativo recusado');
select teste.erro(format('select public.rpc_comissoes_configurar(1, %L)', jsonb_build_object('valores', jsonb_build_object('pos', 15000), 'vigente_desde', (current_date - 60)::text)), '22023', 'vigência não retroage mais de 31 dias');
insert into v48 select 'cfg', public.rpc_comissoes_configurar(1, jsonb_build_object('valores', jsonb_build_object('pos', 15000, 'graduacao_presencial', 15000, 'graduacao_ead', 7500),
  'vigente_desde', (current_date - 10)::text, 'formulario_id', pg_temp.vv('form')::bigint, 'declaracao_contrato', true, 'ativo', true))::text;
select teste.ok((pg_temp.vv('cfg')::jsonb->>'ativo')::boolean and (pg_temp.vv('cfg')::jsonb->'valores'->>'graduacao_ead')::int = 7500, 'recurso ligado com os valores decididos (R$ 150 / R$ 150 / R$ 75)');
select teste.ok((select count(*) = 2 from jsonb_array_elements(public.rpc_comissoes(1)->'vendedores') x where x->>'codigo' in (pg_temp.vv('cod_a'), pg_temp.vv('cod_b'))), 'gestor vê os dois vendedores');

-- ---------------------------------------------------------------- link público
set role anon;
select set_config('request.jwt.claim.sub', '', false);
select set_config('request.headers', '{"x-forwarded-for":"10.48.0.1"}', false);
insert into v48 select 'pub', public.rpc_publico_vendedor(upper(pg_temp.vv('cod_a')))::text;
select teste.ok(pg_temp.vv('pub')::jsonb->>'vendedor' = 'Valéria' and jsonb_array_length(pg_temp.vv('pub')::jsonb->'cursos') = 2
  and (pg_temp.vv('pub')::jsonb->>'versao_consentimento')::int = 1, 'link mostra primeiro nome do vendedor, cursos e termo');
select teste.erro($q$select public.rpc_publico_vendedor('naoexiste')$q$, 'P0002', 'código inexistente');
select teste.ok(public.rpc_publico_inscrever_vendedor(pg_temp.vv('cod_a'), '{"nome":"Robô","email":"robo48@exemplo.invalid","curso_id":1,"aceite":true,"versao_consentimento":1,"tempo_ms":9000,"site":"x"}')->>'portal' is null,
  'campo-isca: resposta neutra');
select teste.erro(format('select public.rpc_publico_inscrever_vendedor(%L, %L)', pg_temp.vv('cod_a'), '{"nome":"Rápido","email":"rapido48@exemplo.invalid","curso_id":1,"aceite":true,"versao_consentimento":1,"tempo_ms":100}'),
  '22023', 'preenchimento rápido demais');
select teste.erro(format('select public.rpc_publico_inscrever_vendedor(%L, %L)', pg_temp.vv('cod_a'), '{"nome":"Sem Aceite","email":"semaceite48@exemplo.invalid","curso_id":1,"aceite":false,"versao_consentimento":1,"tempo_ms":9000}'),
  '22023', 'sem consentimento não inscreve');
select teste.erro(format('select public.rpc_publico_inscrever_vendedor(%L, %L)', pg_temp.vv('cod_a'), '{"nome":"Curso Errado","email":"cursoerrado48@exemplo.invalid","curso_id":3,"aceite":true,"versao_consentimento":1,"tempo_ms":9000}'),
  '22023', 'curso fora do formulário');
select set_config('request.headers', '{"x-forwarded-for":"10.48.0.2"}', false);
insert into v48 select 'pub_ins', public.rpc_publico_inscrever_vendedor(pg_temp.vv('cod_a'),
  '{"nome":"Aluna Link Quarenta e Oito","email":"link48@exemplo.invalid","telefone":"(61) 90048-0002","curso_id":1,"aceite":true,"versao_consentimento":1,"tempo_ms":12000}')::text;
reset role;
insert into v48 select 'op_link', pg_temp.op_por_email('link48@exemplo.invalid', 1)::text;
select teste.ok(pg_temp.vv('pub_ins')::jsonb->>'portal' is not null and pg_temp.vv('pub_ins')::jsonb->>'status' = 'recebida', 'inscrição pelo link devolve o portal do candidato');
select teste.ok(pg_temp.venda(pg_temp.vv('op_link')::bigint) = 'atribuida'
  and (select origem = 'link_aluno' and vendedor_id = (select id from public.vendedores where codigo = pg_temp.vv('cod_a')) from public.vendas_externas where oportunidade_id = pg_temp.vv('op_link')::bigint),
  'candidato novo pelo link: atribuído ao vendedor');
select teste.ok((select o.origem_lead->>'canal' = 'vendedor_externo' and p.base_legal = 'consentimento' and p.consentimento_hash is not null
  from public.oportunidades o join public.pessoas p on p.id = o.pessoa_id where o.id = pg_temp.vv('op_link')::bigint), 'origem do lead e consentimento registrados');
select teste.ok(exists (select 1 from public.tarefas where oportunidade_id = pg_temp.vv('op_link')::bigint and tipo = 'primeiro_contato'), 'equipe recebe a tarefa de primeiro contato');

-- ---------------------------------------------------------------- cadastro feito pelo vendedor
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('vendedor_a')::text, false);
select teste.erro(format('select public.rpc_vendedor_cadastrar(1, %L)', '{"nome":"Sem Autorização","email":"semaut48@exemplo.invalid","curso_id":2}'),
  '22023', 'vendedor declara a autorização do candidato');
select teste.erro(format('select public.rpc_vendedor_cadastrar(2, %L)', '{"nome":"Outra IES","email":"outraies48@exemplo.invalid","curso_id":3,"autorizado_pelo_candidato":true}'),
  'P0002', 'vendedor não cadastra em outra instituição');
insert into v48 select 'cad', public.rpc_vendedor_cadastrar(1, '{"nome":"Aluno Cadastrado Pelo Vendedor","email":"cad48@exemplo.invalid","telefone":"61900480003","curso_id":2,"autorizado_pelo_candidato":true}')::text;
select teste.ok(pg_temp.vv('cad')::jsonb->>'situacao' = 'atribuida' and pg_temp.vv('cad')::jsonb->>'portal' is not null, 'cadastro pelo vendedor: atribuído, com portal para entregar ao candidato');
-- disputa: mesma pessoa já em atendimento, outro curso
insert into v48 select 'disp1', public.rpc_vendedor_cadastrar(1, '{"nome":"Disputa Quarenta e Oito","email":"disputa48@exemplo.invalid","curso_id":2,"autorizado_pelo_candidato":true}')::text;
select teste.ok(pg_temp.vv('disp1')::jsonb->>'situacao' = 'disputa' and pg_temp.vv('disp1')::jsonb->>'portal' is null, 'candidato em atendimento: disputa, sem portal para o vendedor');
-- disputa: mesma pessoa, mesmo curso e período (oportunidade da equipe)
insert into v48 select 'disp2', public.rpc_vendedor_cadastrar(1, '{"nome":"Disputa Quarenta e Oito","email":"disputa48@exemplo.invalid","curso_id":1,"autorizado_pelo_candidato":true}')::text;
select teste.ok(pg_temp.vv('disp2')::jsonb->>'situacao' = 'disputa', 'mesma oportunidade da equipe: disputa');
select set_config('request.jwt.claim.sub', teste.id('vendedor_b')::text, false);
select teste.ok(public.rpc_vendedor_cadastrar(1, '{"nome":"Disputa Quarenta e Oito","email":"disputa48@exemplo.invalid","curso_id":1,"autorizado_pelo_candidato":true}')->>'situacao' = 'ja_atribuida',
  'outro vendedor não toma candidato já vinculado');
select teste.ok(jsonb_array_length(public.rpc_vendedor_painel()->'alunos') = 0, 'segundo vendedor não vê os candidatos do primeiro');
select set_config('request.jwt.claim.sub', teste.id('vendedor_a')::text, false);
insert into v48 select 'painel1', public.rpc_vendedor_painel()::text;
select teste.ok(jsonb_array_length(pg_temp.vv('painel1')::jsonb->'alunos') = 4 and (pg_temp.vv('painel1')::jsonb->>'link_ativo')::boolean, 'vendedor vê os seus quatro candidatos');
select teste.ok(not exists (select 1 from jsonb_array_elements(pg_temp.vv('painel1')::jsonb->'alunos') a where a ? 'email' or a ? 'telefone' or a ? 'cpf'),
  'painel do vendedor sem e-mail, telefone ou CPF');
reset role;
insert into v48 select 'op_cad', pg_temp.op_por_email('cad48@exemplo.invalid', 2)::text;
insert into v48 select 'op_disp1', pg_temp.op_por_email('disputa48@exemplo.invalid', 2)::text;
select teste.ok((select p.base_legal = 'procedimentos_preliminares_contrato' and p.consentimento_hash is null from public.oportunidades o join public.pessoas p on p.id = o.pessoa_id
  where o.id = pg_temp.vv('op_cad')::bigint), 'cadastro pelo vendedor não simula consentimento');
select teste.ok(pg_temp.venda(pg_temp.vv('op_equipe')::bigint) = 'disputa' and pg_temp.venda(pg_temp.vv('op_disp1')::bigint) = 'disputa', 'disputas registradas');

-- ---------------------------------------------------------------- efetivação e comissões
select pg_temp.efetivar(pg_temp.vv('op_link')::bigint, now() - interval '1 day');
select pg_temp.efetivar(pg_temp.vv('op_cad')::bigint);
select pg_temp.efetivar(pg_temp.vv('op_disp1')::bigint);
select teste.ok((select count(*) = 1 from pg_temp.com(pg_temp.vv('op_link')::bigint) c where c.situacao = 'carencia' and c.valor_centavos = 15000 and c.categoria = 'graduacao_presencial'),
  'efetivada: comissão presencial de R$ 150 em carência');
select teste.ok((select count(*) = 1 from pg_temp.com(pg_temp.vv('op_cad')::bigint) c where c.valor_centavos = 7500 and c.categoria = 'graduacao_ead'), 'efetivada: comissão EAD de R$ 75');
select teste.ok(not exists (select 1 from pg_temp.com(pg_temp.vv('op_disp1')::bigint)), 'disputa sem decisão: sem comissão');
select teste.ok((select liberada_em >= efetivada_em + interval '7 days' from pg_temp.com(pg_temp.vv('op_link')::bigint)), 'carência de 7 dias');

-- decisão de disputa
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
select teste.erro(format('select public.rpc_venda_decidir(%s, true, %L)', pg_temp.vv('op_disp1'), 'ok ok'), '42501', 'comercial não decide disputa');
select set_config('request.jwt.claim.sub', teste.id('gestor_b')::text, false);
select teste.erro(format('select public.rpc_venda_decidir(%s, true, %L)', pg_temp.vv('op_disp1'), 'ok ok'), 'P0002', 'gestor de outra instituição não decide');
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select teste.ok((select count(*) = 2 from jsonb_array_elements(public.rpc_comissoes(1)->'disputas')), 'gestor vê as duas disputas');
select teste.erro(format('select public.rpc_venda_decidir(%s, true, %L)', pg_temp.vv('op_disp1'), ''), '22023', 'decisão exige motivo');
select teste.ok((public.rpc_venda_decidir(pg_temp.vv('op_disp1')::bigint, true, 'Vendedor trouxe o candidato para a EAD')->>'comissao_id') is not null, 'atribuída após a efetivação: comissão lançada');
select teste.ok(public.rpc_venda_decidir(pg_temp.vv('op_equipe')::bigint, false, 'Atendimento iniciado pela equipe')->>'situacao' = 'recusada', 'disputa recusada');
select teste.erro(format('select public.rpc_venda_decidir(%s, true, %L)', pg_temp.vv('op_equipe'), 'mudei de ideia'), '22023', 'decisão não se repete');
reset role;
select pg_temp.efetivar(pg_temp.vv('op_equipe')::bigint);
select teste.ok(not exists (select 1 from pg_temp.com(pg_temp.vv('op_equipe')::bigint)), 'recusada: efetivação não gera comissão');

-- cancelamento na carência
update public.oportunidades set etapa = 'cancelado', cancelada_em = now(), motivo_cancelamento = 'Desistência no prazo de arrependimento' where id = pg_temp.vv('op_cad')::bigint;
select teste.ok((select situacao = 'cancelada' and motivo like 'Desistência%' from pg_temp.com(pg_temp.vv('op_cad')::bigint)), 'desistência na carência: comissão cancelada');

-- liberação e pagamento
update public.comissoes set liberada_em = now() - interval '1 minute' where oportunidade_id in (pg_temp.vv('op_link')::bigint, pg_temp.vv('op_disp1')::bigint);
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('financeiro_a')::text, false);
insert into v48 select 'lanc', public.rpc_comissoes(1, '{"situacao":"a_pagar"}')::text;
select teste.ok((select count(*) = 2 from jsonb_array_elements(pg_temp.vv('lanc')::jsonb->'lancamentos')), 'passada a carência: dois lançamentos a pagar');
select teste.ok((pg_temp.vv('lanc')::jsonb->'resumo'->>'a_pagar')::int = 22500, 'total a pagar R$ 225');
insert into v48 select 'c_link', (select (x->>'id') from jsonb_array_elements(pg_temp.vv('lanc')::jsonb->'lancamentos') x where (x->>'oportunidade_id')::bigint = pg_temp.vv('op_link')::bigint);
insert into v48 select 'c_cad', (select c.id::text from pg_temp.com(pg_temp.vv('op_cad')::bigint) c);
select teste.erro(format('select public.rpc_comissoes_pagar(1, array[%s], current_date, %L)', pg_temp.vv('c_cad'), 'RPA-001'), '22023', 'lançamento cancelado não se paga');
select teste.erro(format('select public.rpc_comissoes_pagar(1, array[%s], current_date + 1, %L)', pg_temp.vv('c_link'), 'RPA-001'), '22023', 'data futura recusada');
select teste.erro(format('select public.rpc_comissoes_pagar(1, array[%s], current_date, %L)', pg_temp.vv('c_link'), ''), '22023', 'referência obrigatória');
select teste.ok((public.rpc_comissoes_pagar(1, array[pg_temp.vv('c_link')::bigint], current_date, 'RPA-001')->>'total_centavos')::int = 15000, 'pagamento registrado');
select teste.erro(format('select public.rpc_comissoes_pagar(1, array[%s], current_date, %L)', pg_temp.vv('c_link'), 'RPA-002'), '22023', 'não paga duas vezes');
select set_config('request.jwt.claim.sub', teste.id('vendedor_a')::text, false);
insert into v48 select 'painel2', public.rpc_vendedor_painel()::text;
select teste.ok((pg_temp.vv('painel2')::jsonb->'totais'->>'pago')::int = 15000 and (pg_temp.vv('painel2')::jsonb->'totais'->>'a_pagar')::int = 7500,
  'extrato do vendedor: R$ 150 pagos, R$ 75 a pagar');
select teste.ok(exists (select 1 from jsonb_array_elements(pg_temp.vv('painel2')::jsonb->'extrato') x where x->>'pagamento_ref' = 'RPA-001'), 'vendedor vê a referência do pagamento');

-- estorno: matrícula paga desfeita dentro de 30 dias
reset role;
update public.oportunidades set etapa = 'cancelado', cancelada_em = now(), motivo_cancelamento = 'Cancelamento a pedido' where id = pg_temp.vv('op_link')::bigint;
select teste.ok((select count(*) = 1 from pg_temp.com(pg_temp.vv('op_link')::bigint) c where c.tipo = 'estorno' and c.valor_centavos = -15000 and c.situacao = 'a_pagar'),
  'paga e desfeita em 30 dias: estorno de R$ 150');
insert into v48 select 'c_est', (select id::text from pg_temp.com(pg_temp.vv('op_link')::bigint) c where c.tipo = 'estorno');
insert into v48 select 'c_disp', (select id::text from pg_temp.com(pg_temp.vv('op_disp1')::bigint) c where c.tipo = 'comissao');
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('financeiro_a')::text, false);
select teste.erro(format('select public.rpc_comissoes_pagar(1, array[%s, %s], current_date, %L)', pg_temp.vv('c_est'), pg_temp.vv('c_disp'), 'RPA-003'), '22023', 'total negativo não se registra');
select teste.erro(format('select public.rpc_comissao_cancelar(%s, %L)', pg_temp.vv('c_est'), 'perdoar estorno'), '42501', 'financeiro não cancela lançamento');
reset role;
-- nova efetivação depois do estorno gera nova comissão
select pg_temp.efetivar(pg_temp.vv('op_link')::bigint);
select teste.ok((select count(*) = 2 from pg_temp.com(pg_temp.vv('op_link')::bigint) c where c.tipo = 'comissao'), 'reefetivada após estorno: nova comissão');
-- paga há mais de 30 dias: sem estorno
update public.comissoes set situacao = 'paga', paga_em = current_date - 40, pagamento_ref = 'RPA-ANTIGO', efetivada_em = now() - interval '45 days'
 where id = pg_temp.vv('c_disp')::bigint;
update public.oportunidades set etapa = 'cancelado', cancelada_em = now() where id = pg_temp.vv('op_disp1')::bigint;
select teste.ok(not exists (select 1 from pg_temp.com(pg_temp.vv('op_disp1')::bigint) c where c.tipo = 'estorno'), 'desfeita depois de 30 dias: sem estorno');

-- gestor cancela lançamento; vendedor suspenso perde o link
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select teste.ok(public.rpc_comissao_cancelar(pg_temp.vv('c_est')::bigint, 'Estorno perdoado pela direção')->>'situacao' = 'cancelada', 'gestor cancela lançamento com motivo');
select teste.erro(format('select public.rpc_comissao_cancelar(%s, %L)', pg_temp.vv('c_link'), 'já pago'), '22023', 'lançamento pago não se cancela');
-- tabela versionada: novo valor vale para efetivações futuras; o lançado fica congelado
select public.rpc_comissoes_configurar(1, '{"valores":{"graduacao_presencial":20000}}');
select teste.ok((public.rpc_comissoes(1)->'valores'->>'graduacao_presencial')::int = 20000
  and (select valor_centavos = 15000 from pg_temp.com(pg_temp.vv('op_link')::bigint) c where c.id = pg_temp.vv('c_link')::bigint), 'tabela versionada; valor congelado na efetivação');
select public.rpc_vendedor_atualizar(1, pg_temp.vend_id(pg_temp.vv('cod_a')), '{"ativo":false}');
select set_config('request.jwt.claim.sub', teste.id('vendedor_a')::text, false);
select teste.erro(format('select public.rpc_vendedor_cadastrar(1, %L)', '{"nome":"Depois Suspenso","email":"susp48@exemplo.invalid","curso_id":1,"autorizado_pelo_candidato":true}'),
  '42501', 'vendedor suspenso não cadastra');
select teste.ok(jsonb_array_length(public.rpc_vendedor_painel()->'extrato') >= 3, 'vendedor suspenso ainda vê o próprio extrato');
set role anon;
select set_config('request.jwt.claim.sub', '', false);
select teste.erro(format('select public.rpc_publico_vendedor(%L)', pg_temp.vv('cod_a')), 'P0002', 'link do vendedor suspenso não abre');
reset role;

select teste.ok((select count(distinct acao) >= 10 from public.auditoria where ies_id = 1 and acao in ('vendedor.criar','vendedor.cadastrar','vendedor.atualizar','venda.registrar','venda.decidir',
  'comissao.lancar','comissao.cancelar','comissao.estornar','comissoes.pagar','comissoes.configurar')), 'ações auditadas');
select set_config('request.headers', '', false);
-- demonstração: vendedores fictícios com comissões em todos os estados e uma disputa
select teste.ok(not exists (select 1 from public.ies i where i.demonstracao
  and (not exists (select 1 from public.vendedores v where v.ies_id = i.id and v.usuario_id is null)
       or (select count(distinct situacao) from public.comissoes c where c.ies_id = i.id) < 3)), 'demonstração com vendedores e comissões fictícios');
