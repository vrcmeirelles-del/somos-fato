-- Matrícula 360° — conferência da migração 48 (vendedor externo e comissões) no banco REAL.
-- Projeto: jbimijcvvekomovodfze. Rode DEPOIS de aplicar 048A e 048B. Funciona com o banco já em uso.
-- O que faz: confere a estrutura e percorre o fluxo inteiro numa instituição TEMPORÁRIA e fictícia
-- (convite de vendedor, link público, cadastro, disputa, efetivação, carência, pagamento, estorno).
-- COMO LER O RESULTADO: o editor mostra um "erro" de propósito, porque é assim que tudo é desfeito.
--   * "RESULTADO: N verificações aprovadas, 0 falhas" => tudo certo; nada ficou gravado.
--   * "FALHOU: ..."                                    => uma verificação falhou; nada ficou gravado. Envie a mensagem.
create or replace function pg_temp.ok(p boolean, p_nome text) returns void language plpgsql as $f$
begin if p is distinct from true then raise exception 'FALHOU: %', p_nome; end if; end $f$;
create or replace function pg_temp.erro(p_sql text, p_codigo text, p_nome text) returns void language plpgsql as $f$
begin
  begin execute p_sql;
  exception when others then
    if sqlstate = p_codigo or (sqlstate = 'PGRST' and sqlerrm::jsonb->>'code' = p_codigo) then return; end if;
    raise exception 'FALHOU: % (esperado %, obtido %: %)', p_nome, p_codigo, sqlstate, sqlerrm;
  end;
  raise exception 'FALHOU: % (deveria ter falhado com %)', p_nome, p_codigo;
end $f$;
create or replace function pg_temp.como(p_usuario uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claim.sub', coalesce(p_usuario::text, ''), false);
  perform set_config('request.jwt.claims', case when p_usuario is null then '' else jsonb_build_object('sub', p_usuario, 'role', 'authenticated', 'aal', 'aal1')::text end, false);
end $f$;

do $bloco$
declare n int := 0; v_ies bigint; v_cp bigint; c_pres bigint; c_ead bigint; v_form bigint; cod text; r jsonb; op_link bigint; op_cad bigint; op_eq bigint; v_p bigint;
  g uuid := gen_random_uuid(); fi uuid := gen_random_uuid(); co uuid := gen_random_uuid(); ve uuid := gen_random_uuid(); id_pago bigint; id_est bigint;
begin
  -- ------------------------------------------------------------ estrutura
  perform pg_temp.ok((select count(*) = 5 from pg_tables where schemaname = 'public' and rowsecurity
    and tablename in ('vendas_config','comissao_tabela','vendedores','vendas_externas','comissoes')), 'cinco tabelas novas com RLS'); n := n + 1;
  perform pg_temp.ok((select count(*) = 5 from pg_policies where schemaname = 'public' and policyname = 'mfa_obrigatorio'
    and tablename in ('vendas_config','comissao_tabela','vendedores','vendas_externas','comissoes')), 'regra de 2FA nas tabelas novas'); n := n + 1;
  perform pg_temp.ok(not exists (select 1 from information_schema.role_table_grants where table_schema = 'public' and grantee in ('anon','authenticated')
    and table_name in ('vendas_config','comissao_tabela','vendedores','vendas_externas','comissoes')), 'tabelas novas sem acesso direto do navegador'); n := n + 1;
  perform pg_temp.ok((select count(*) = 4 from public.matriz_permissoes where operacao in ('comissoes.ver','comissoes.configurar','comissoes.pagar','vendas.decidir')), 'quatro permissões na matriz'); n := n + 1;
  perform pg_temp.ok(exists (select 1 from pg_constraint where conname = 'escopos_papel_check' and conrelid = 'public.escopos'::regclass)
    and exists (select 1 from pg_constraint where conname = 'escopo_vendedor'), 'regra de papéis dos escopos restaurada'); n := n + 1;
  perform pg_temp.ok(exists (select 1 from pg_trigger where tgname = 'vendas_comissao_op' and tgrelid = 'public.oportunidades'::regclass), 'gatilho de comissão na efetivação'); n := n + 1;
  perform pg_temp.ok(has_function_privilege('anon', 'public.rpc_publico_vendedor(text)', 'execute') and has_function_privilege('anon', 'public.rpc_publico_inscrever_vendedor(text,jsonb)', 'execute')
    and not has_function_privilege('anon', 'public.rpc_comissoes(bigint,jsonb)', 'execute') and not has_function_privilege('anon', 'public.rpc_vendedor_painel(bigint)', 'execute')
    and has_function_privilege('authenticated', 'public.rpc_comissoes_pagar(bigint,bigint[],date,text)', 'execute')
    and not has_function_privilege('authenticated', 'privado.vc_lancar(bigint)', 'execute'), 'permissões de execução corretas'); n := n + 1;
  perform pg_temp.ok(not exists (select 1 from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('public','privado')
    and (p.proname like 'vc\_%' or p.proname like 'rpc\_%comiss%' or p.proname like 'rpc\_%vend%') and not coalesce(array_to_string(p.proconfig, ',') like '%search_path=%', false)), 'funções novas com search_path fixo'); n := n + 1;

  -- ------------------------------------------------------------ instituição temporária (desfeita no fim)
  alter table public.usuarios drop constraint if exists usuarios_id_fkey;
  insert into public.ies(nome) values ('Conferência 48 (temporária, fictícia)') returning id into v_ies;
  insert into public.campus(ies_id, nome) values (v_ies, 'Campus Conferência') returning id into v_cp;
  insert into public.cursos(ies_id, campus_id, nome, turno, modalidade, mensalidade_centavos, desconto_max_pct) values (v_ies, v_cp, 'Direito Conferência', 'noturno', 'presencial', 100000, 10) returning id into c_pres;
  insert into public.cursos(ies_id, campus_id, nome, turno, modalidade, mensalidade_centavos, desconto_max_pct) values (v_ies, v_cp, 'Gestão Conferência', 'ead', 'ead', 30000, 10) returning id into c_ead;
  insert into public.usuarios(id, nome) values (g, 'Gestor Conferência'), (fi, 'Financeiro Conferência'), (co, 'Comercial Conferência'), (ve, 'Valéria Conferência');
  insert into public.escopos(usuario_id, ies_id, abrangencia, papel) values (g, v_ies, 'ies', 'gestor'), (fi, v_ies, 'ies', 'financeiro'), (co, v_ies, 'ies', 'comercial'), (ve, v_ies, 'ies', 'vendedor_externo');
  insert into public.formularios(ies_id, slug, titulo, cursos, coorte, texto_consentimento, criado_por)
  values (v_ies, 'conferencia-48-' || v_ies, 'Conferência 48', array[c_pres, c_ead], '2027.1',
          'Autorizo a instituição fictícia a tratar meus dados para o processo de matrícula, conforme a política de privacidade.', g) returning id into v_form;
  insert into public.pessoas(ies_id, nome, email, base_legal, origem) values (v_ies, 'Em Atendimento Conferência', 'atendimento.conf48@exemplo.invalid', 'consentimento', 'Conferência 48') returning id into v_p;
  insert into public.oportunidades(ies_id, curso_id, pessoa_id, forma_ingresso, coorte, etapa) values (v_ies, c_pres, v_p, 'vestibular', '2027.1', 'contato') returning id into op_eq;
  perform pg_temp.erro(format($q$insert into public.escopos(usuario_id, ies_id, abrangencia, curso_id, papel) values (%L, %s, 'curso', %s, 'vendedor_externo')$q$, g, v_ies, c_pres), '23514', 'vendedor só com abrangência da instituição'); n := n + 1;

  -- ------------------------------------------------------------ vendedor isolado
  set role authenticated; perform pg_temp.como(ve);
  perform pg_temp.ok(not privado.ve_ies(v_ies), 'vendedor não enxerga a instituição'); n := n + 1;
  perform pg_temp.erro(format('select public.rpc_estrutura(%s)', v_ies), 'P0002', 'vendedor não lê a estrutura'); n := n + 1;
  perform pg_temp.erro(format('select public.rpc_comissoes(%s)', v_ies), 'P0002', 'vendedor não lê o painel da equipe'); n := n + 1;
  r := public.rpc_vendedor_painel(v_ies); cod := r->'vendedor'->>'codigo';
  perform pg_temp.ok(cod ~ '^[a-f0-9]{10}$' and not (r->>'link_ativo')::boolean, 'primeiro acesso gera o código; link ainda desligado'); n := n + 1;

  -- ------------------------------------------------------------ configuração pelo gestor
  perform pg_temp.como(fi);
  perform pg_temp.erro(format($q$select public.rpc_comissoes_configurar(%s, '{"ativo":true}')$q$, v_ies), '42501', 'financeiro não configura'); n := n + 1;
  perform pg_temp.como(g);
  perform pg_temp.erro(format($q$select public.rpc_comissoes_configurar(%s, '{"ativo":true}')$q$, v_ies), '22023', 'ligar exige formulário, valores e declaração'); n := n + 1;
  r := public.rpc_comissoes_configurar(v_ies, jsonb_build_object('valores', jsonb_build_object('pos', 15000, 'graduacao_presencial', 15000, 'graduacao_ead', 7500),
         'formulario_id', v_form, 'declaracao_contrato', true, 'ativo', true));
  perform pg_temp.ok((r->>'ativo')::boolean and (r->'valores'->>'graduacao_ead')::int = 7500, 'link ligado com R$ 150 / R$ 150 / R$ 75'); n := n + 1;

  -- ------------------------------------------------------------ link público
  set role anon; perform pg_temp.como(null);
  perform set_config('request.headers', '{"x-forwarded-for":"192.0.2.48"}', false);
  r := public.rpc_publico_vendedor(cod);
  perform pg_temp.ok(r->>'vendedor' = 'Valéria' and jsonb_array_length(r->'cursos') = 2, 'link público abre com cursos e primeiro nome do vendedor'); n := n + 1;
  perform pg_temp.erro(format($q$select public.rpc_publico_inscrever_vendedor(%L, '{"nome":"Rápido Demais","email":"rapido.conf48@exemplo.invalid","curso_id":%s,"aceite":true,"versao_consentimento":1,"tempo_ms":100}')$q$, cod, c_pres),
    '22023', 'anti-robô: preenchimento rápido recusado'); n := n + 1;
  r := public.rpc_publico_inscrever_vendedor(cod, jsonb_build_object('nome', 'Aluna Link Conferência', 'email', 'link.conf48@exemplo.invalid', 'curso_id', c_pres,
         'aceite', true, 'versao_consentimento', 1, 'tempo_ms', 12000));
  perform pg_temp.ok(r->>'portal' is not null, 'inscrição pelo link devolve o portal do candidato'); n := n + 1;
  perform set_config('request.headers', '', false);

  -- ------------------------------------------------------------ cadastro pelo vendedor e disputa
  set role authenticated; perform pg_temp.como(ve);
  r := public.rpc_vendedor_cadastrar(v_ies, jsonb_build_object('nome', 'Aluno Cadastro Conferência', 'email', 'cad.conf48@exemplo.invalid', 'curso_id', c_ead, 'autorizado_pelo_candidato', true));
  perform pg_temp.ok(r->>'situacao' = 'atribuida' and r->>'portal' is not null, 'cadastro pelo vendedor atribuído'); n := n + 1;
  r := public.rpc_vendedor_cadastrar(v_ies, jsonb_build_object('nome', 'Em Atendimento Conferência', 'email', 'atendimento.conf48@exemplo.invalid', 'curso_id', c_pres, 'autorizado_pelo_candidato', true));
  perform pg_temp.ok(r->>'situacao' = 'disputa' and r->>'portal' is null, 'candidato já em atendimento vai para disputa'); n := n + 1;
  r := public.rpc_vendedor_painel(v_ies);
  perform pg_temp.ok(jsonb_array_length(r->'alunos') = 3 and not exists (select 1 from jsonb_array_elements(r->'alunos') a where a ? 'email' or a ? 'cpf' or a ? 'telefone'),
    'painel do vendedor: três candidatos, sem e-mail, telefone ou CPF'); n := n + 1;
  reset role;
  select o.id into op_link from public.oportunidades o join public.pessoas p on p.id = o.pessoa_id where p.email = 'link.conf48@exemplo.invalid' and o.ies_id = v_ies;
  select o.id into op_cad from public.oportunidades o join public.pessoas p on p.id = o.pessoa_id where p.email = 'cad.conf48@exemplo.invalid' and o.ies_id = v_ies;

  -- ------------------------------------------------------------ efetivação, carência, pagamento, estorno
  update public.oportunidades set etapa = 'matricula_comercial', val_documental = true, val_financeira = true, val_academica = true where id in (op_link, op_cad, op_eq);
  update public.oportunidades set etapa = 'confirmado', confirmada_em = now() where id in (op_link, op_cad, op_eq);
  perform pg_temp.ok((select count(*) = 1 from public.comissoes where oportunidade_id = op_link and situacao = 'carencia' and valor_centavos = 15000 and categoria = 'graduacao_presencial'),
    'efetivada presencial: R$ 150 em carência'); n := n + 1;
  perform pg_temp.ok((select count(*) = 1 from public.comissoes where oportunidade_id = op_cad and valor_centavos = 7500 and categoria = 'graduacao_ead'), 'efetivada EAD: R$ 75'); n := n + 1;
  perform pg_temp.ok(not exists (select 1 from public.comissoes where oportunidade_id = op_eq), 'disputa sem decisão: sem comissão'); n := n + 1;
  update public.comissoes set liberada_em = now() - interval '1 minute' where oportunidade_id in (op_link, op_cad);
  set role authenticated; perform pg_temp.como(fi);
  r := public.rpc_comissoes(v_ies, '{"situacao":"a_pagar"}');
  perform pg_temp.ok((r->'resumo'->>'a_pagar')::int = 22500 and jsonb_array_length(r->'lancamentos') = 2, 'passada a carência: R$ 225 a pagar'); n := n + 1;
  select (x->>'id')::bigint into id_pago from jsonb_array_elements(r->'lancamentos') x where (x->>'oportunidade_id')::bigint = op_link;
  perform pg_temp.erro(format($q$select public.rpc_comissoes_pagar(%s, array[%s], current_date, '')$q$, v_ies, id_pago), '22023', 'pagamento exige referência'); n := n + 1;
  r := public.rpc_comissoes_pagar(v_ies, array[id_pago], current_date, 'RPA-CONFERENCIA');
  perform pg_temp.ok((r->>'total_centavos')::int = 15000, 'pagamento registrado'); n := n + 1;
  perform pg_temp.como(g);
  perform pg_temp.erro(format($q$select public.rpc_venda_decidir(%s, true, '')$q$, op_eq), '22023', 'decisão de disputa exige motivo'); n := n + 1;
  r := public.rpc_venda_decidir(op_eq, false, 'Atendimento iniciado pela equipe (conferência)');
  perform pg_temp.ok(r->>'situacao' = 'recusada', 'disputa recusada pelo gestor'); n := n + 1;
  reset role;
  update public.oportunidades set etapa = 'cancelado', cancelada_em = now(), motivo_cancelamento = 'Desistência (conferência)' where id in (op_link, op_cad);
  perform pg_temp.ok((select situacao = 'cancelada' from public.comissoes where oportunidade_id = op_cad), 'cancelada antes de paga: comissão cai'); n := n + 1;
  select id into id_est from public.comissoes where oportunidade_id = op_link and tipo = 'estorno' and valor_centavos = -15000 and situacao = 'a_pagar';
  perform pg_temp.ok(id_est is not null, 'cancelada depois de paga: estorno de R$ 150'); n := n + 1;
  set role authenticated; perform pg_temp.como(fi);
  perform pg_temp.erro(format($q$select public.rpc_comissoes_pagar(%s, array[%s], current_date, 'RPA-X')$q$, v_ies, id_est), '22023', 'total negativo não se registra'); n := n + 1;
  reset role; perform pg_temp.como(null);
  perform pg_temp.ok((select count(distinct acao) >= 7 from public.auditoria where ies_id = v_ies and acao in ('vendedor.criar','vendedor.cadastrar','venda.registrar','venda.decidir',
    'comissao.lancar','comissao.cancelar','comissao.estornar','comissoes.pagar','comissoes.configurar')), 'ações auditadas'); n := n + 1;

  raise exception 'RESULTADO: % verificações aprovadas, 0 falhas (tudo desfeito; nada ficou gravado)', n;
end $bloco$;
