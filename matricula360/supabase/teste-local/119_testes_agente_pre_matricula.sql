-- Testes da migração 37: chaves de integração, API de leads e do agente, cadastro do portal, pré-matrícula e fila de registro.
\set ON_ERROR_STOP on
reset role;
create temp table ag (chave text primary key, v text);
grant all on ag to anon, authenticated;

-- ---------------------------------------------------------------- chaves e configuração
set role authenticated;
select set_config('request.jwt.claims', '', false);
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
select teste.erro($q$select public.rpc_criar_chave_integracao(1, 'Robô', array['agente'])$q$, '42501', 'comercial não cria chave de integração');
select set_config('request.jwt.claim.sub', teste.id('gestor_b')::text, false);
select teste.erro($q$select public.rpc_criar_chave_integracao(1, 'Robô', array['agente'])$q$, 'P0002', 'gestor de outra IES não cria chave (a IES nem aparece)');
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select teste.erro($q$select public.rpc_criar_chave_integracao(1, 'Robô', array['admin'])$q$, '22023', 'escopo desconhecido recusado');
insert into ag select 'agente', public.rpc_criar_chave_integracao(1, 'Agente comercial', array['agente'])->>'chave';
insert into ag select 'leads', public.rpc_criar_chave_integracao(1, 'RD Station', array['leads'])->>'chave';
select set_config('request.jwt.claim.sub', teste.id('gestor_b')::text, false);
insert into ag select 'agente_b', public.rpc_criar_chave_integracao(2, 'Agente Beta', array['agente','leads'])->>'chave';
select public.rpc_configurar_agente(2, '{"agente_ativo":true}');
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
reset role;
select teste.ok((select count(*) = 0 from public.chaves_integracao k join ag on ag.v = k.chave_hash), 'a chave não fica gravada em claro');
select teste.ok((select bool_and(v ~ '^m360_[0-9a-f]{64}$') from ag), 'chave no formato m360_ + 64 hexadecimais');

set role anon;
select set_config('request.jwt.claim.sub', '', false);
select teste.erro($q$select public.rpc_api_ofertas(null)$q$, '28000', 'sem chave: 401');
select teste.erro($q$select public.rpc_api_ofertas('m360_' || repeat('0', 64))$q$, '28000', 'chave inexistente: 401');
select teste.erro(format('select public.rpc_api_ofertas(%L)', (select v from ag where chave = 'leads')), '42501', 'chave só de leads não usa a API do agente');
select teste.erro(format('select public.rpc_api_ofertas(%L)', (select v from ag where chave = 'agente')), '57014', 'agente desligado pela instituição: 503');

set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select teste.erro($q$select public.rpc_configurar_agente(1, '{"agente_desconto_max_pct":150}')$q$, '22023', 'autonomia acima de 100% recusada');
select public.rpc_configurar_agente(1, '{"agente_ativo":true,"agente_desconto_max_pct":20,"formalizacao":"pre_matricula","modelo_score":"playbook-2027"}');
select teste.ok((select (r->>'agente_ativo')::boolean and r->>'formalizacao' = 'pre_matricula' and jsonb_array_length(r->'chaves') = 2 from (select public.rpc_agente(1) r) x),
  'painel do agente mostra configuração e chaves (sem o valor da chave)');
select teste.ok((select public.rpc_agente(1)::text !~ 'm360_[0-9a-f]{20}'), 'painel nunca devolve a chave completa (só o prefixo)');
select teste.ok((public.rpc_salvar_ficha_curso(1, '{"duracao":"10 semestres","requisitos":"Ensino médio completo","campo_estranho":"x"}')->'ficha') = '{"duracao":"10 semestres","requisitos":"Ensino médio completo"}'::jsonb,
  'ficha oficial do curso guarda só os campos previstos');

-- ---------------------------------------------------------------- entrada de leads
set role anon;
select set_config('request.jwt.claim.sub', '', false);
select teste.erro(format($q$select public.rpc_api_lead(%L, '{"nome":"Lead Sem Base","email":"lead.sembase@exemplo.invalid","curso_id":1,"coorte":"2027.1"}')$q$, (select v from ag where chave = 'leads')),
  '22023', 'lead sem consentimento nem pedido de contato é recusado');
select teste.erro(format($q$select public.rpc_api_lead(%L, '{"nome":"Lead Curso Alheio","email":"lead.alheio@exemplo.invalid","curso_id":3,"coorte":"2027.1","solicitou_contato":true}')$q$, (select v from ag where chave = 'leads')),
  '22023', 'curso de outra instituição recusado');
insert into ag select 'op', (public.rpc_api_lead((select v from ag where chave = 'leads'),
  '{"nome":"Lia Teste Agente (fictícia)","email":"lia.agente@exemplo.invalid","telefone":"(11) 97777-1234","curso_id":1,"coorte":"2027.1",
    "origem":{"canal":"meta_ads","campanha":"Vestibular 2027","utm_source":"facebook"},"consentimento":{"aceito":true,"versao":2,"texto":"Autorizo o contato."}}'))->>'oportunidade_id';
select teste.ok((public.rpc_api_lead((select v from ag where chave = 'leads'),
  '{"nome":"Lia Teste Agente (fictícia)","telefone":"11977771234","curso_id":1,"coorte":"2027.1","solicitou_contato":true}')->>'status') = 'duplicada', 'mesmo telefone e curso: lead duplicado não cria outra oportunidade');
reset role;
select teste.ok((select o.etapa = 'novo' and o.origem_lead->>'canal' = 'meta_ads' and p.base_legal = 'consentimento' and o.responsavel_id is not null
                   from public.oportunidades o join public.pessoas p on p.id = o.pessoa_id where o.id = (select v::bigint from ag where chave = 'op')),
  'lead criado com origem, base legal e responsável humano nominal');
select teste.ok((select count(*) = 1 from public.tarefas where oportunidade_id = (select v::bigint from ag where chave = 'op') and tipo = 'primeiro_contato' and status = 'aberta'),
  'primeiro contato fica como tarefa até alguém atender');

-- ---------------------------------------------------------------- agente: oferta, conversa, proposta e fechamento
set role anon;
select teste.ok((select (c->>'autonomia_desconto_pct')::numeric = 20 and c->'ficha'->>'duracao' = '10 semestres'
                   from jsonb_array_elements(public.rpc_api_ofertas((select v from ag where chave = 'agente'))->'cursos') c where (c->>'curso_id')::int = 1),
  'oferta oficial com autonomia = menor entre curso (30%) e agente (20%) e com a ficha');
select teste.ok((select bool_and((c->>'curso_id')::int not in (3, 4)) from jsonb_array_elements(public.rpc_api_ofertas((select v from ag where chave = 'agente'))->'cursos') c), 'oferta só da própria instituição');
select teste.ok((public.rpc_api_localizar((select v from ag where chave = 'agente'), '+55 11 97777-1234')->>'encontrado')::boolean, 'agente localiza o candidato pelo WhatsApp');
select teste.erro(format('select public.rpc_api_situacao(%L, %s)', (select v from ag where chave = 'agente_b'), (select v from ag where chave = 'op')), 'P0002', 'chave de outra IES não enxerga a oportunidade');
select teste.ok((public.rpc_api_registrar((select v from ag where chave = 'agente'), (select v::bigint from ag where chave = 'op'),
  '{"direcao":"saida","resumo":"Primeiro contato: apresentei o curso de Direito noturno."}')->'etapa_comercial'->>'codigo') = '02', 'primeira mensagem do agente: atendimento iniciado (02)');
reset role;
select teste.ok((select etapa = 'contato' from public.oportunidades where id = (select v::bigint from ag where chave = 'op'))
            and (select status = 'concluida' from public.tarefas where oportunidade_id = (select v::bigint from ag where chave = 'op') and tipo = 'primeiro_contato'),
  'conversa do agente leva a contato e conclui a tarefa de primeiro contato');
select teste.ok((select autor = 'agente' and usuario_id is null and tipo = 'agente_ia' from public.interacoes where oportunidade_id = (select v::bigint from ag where chave = 'op')),
  'interação marcada como do agente');
set role anon;
select teste.ok((public.rpc_api_situacao((select v from ag where chave = 'agente'), (select v::bigint from ag where chave = 'op'))->'proxima_acao'->>'tipo') = 'aguardar',
  'cadência: depois do contato do dia 0, aguarda o dia 1');
select public.rpc_api_registrar((select v from ag where chave = 'agente'), (select v::bigint from ag where chave = 'op'),
  '{"direcao":"entrada","resumo":"Candidata quer começar agora; trabalha de dia.","qualificacao":{"ingresso_imediato":true,"requisitos_atendidos":true,"objetivo":"carreira jurídica"},
    "objecao":{"categoria":"preco","descricao":"Achou a mensalidade alta"}}');
select teste.ok((public.rpc_api_situacao((select v from ag where chave = 'agente'), (select v::bigint from ag where chave = 'op'))->'proxima_acao'->>'tipo') = 'responder',
  'mensagem do candidato sem resposta: próxima ação é responder');
select teste.ok((select (s->'pontuacao'->>'score')::int = 65 and s->'pontuacao'->>'faixa' = 'morno' and s->'etapa_comercial'->>'codigo' = '03'
                   from (select public.rpc_api_situacao((select v from ag where chave = 'agente'), (select v::bigint from ag where chave = 'op')) s) x),
  'pontuação do Playbook: 15 curso + 25 imediato + 10 respondeu + 15 requisitos = 65 (morno); lead qualificado (03)');
insert into ag select 'p_acima', public.rpc_api_proposta((select v from ag where chave = 'agente'), (select v::bigint from ag where chave = 'op'), 25)::text;
select teste.ok((select v::jsonb->>'status' = 'pendente_aprovacao' and v::jsonb->>'orientacao' like '%NÃO confirme%' from ag where chave = 'p_acima'),
  'desconto acima da autonomia do agente vira pedido para a coordenação');
select teste.erro(format('select public.rpc_api_fechar(%L, %s)', (select v from ag where chave = 'agente'), (select v from ag where chave = 'op')), '22023',
  'sem proposta aprovada o agente não fecha');
insert into ag select 'p_ok', public.rpc_api_proposta((select v from ag where chave = 'agente'), (select v::bigint from ag where chave = 'op'), 20)::text;
select teste.ok((select v::jsonb->>'status' = 'aprovada' and (v::jsonb->>'valor_final_centavos')::int = 103200 from ag where chave = 'p_ok'), 'dentro da autonomia: aprovada (R$ 1.290 − 20% = R$ 1.032)');
reset role;
select teste.ok((select status = 'substituida' from public.propostas where id = (select (v::jsonb->>'proposta_id')::bigint from ag where chave = 'p_acima')),
  'nova proposta substitui o pedido pendente');
select teste.ok((select criado_por is null and criado_por_agente from public.propostas where id = (select (v::jsonb->>'proposta_id')::bigint from ag where chave = 'p_ok')),
  'proposta registrada como do agente');
set role anon;
insert into ag select 'link', public.rpc_api_fechar((select v from ag where chave = 'agente'), (select v::bigint from ag where chave = 'op'))->>'caminho_portal';
insert into ag select 'token', substr(v, 9) from ag where chave = 'link';
select teste.ok((select v like '/portal#%' and length(v) = 72 from ag where chave = 'link'), 'fechamento devolve o caminho do portal com o link pessoal');
reset role;
select teste.ok((select etapa = 'pre_matricula' from public.oportunidades where id = (select v::bigint from ag where chave = 'op')), 'fechamento abre a pré-matrícula');

-- ---------------------------------------------------------------- portal: cadastro e confirmação
set role anon;
select teste.ok((public.rpc_publico_cadastro((select v from ag where chave = 'token'))->>'situacao') = 'vazio', 'portal: cadastro ainda vazio');
select teste.ok((public.rpc_api_situacao((select v from ag where chave = 'agente'), (select v::bigint from ag where chave = 'op'))->'etapa_comercial'->>'codigo') = '05', 'proposta aceita, portal não iniciado (05)');
select teste.erro(format($q$select public.rpc_publico_salvar_cadastro(%L, '{"cpf":"111.111.111-11"}')$q$, (select v from ag where chave = 'token')), '22023', 'CPF inválido recusado no cadastro');
select teste.erro(format($q$select public.rpc_publico_salvar_cadastro(%L, '{"cep":"123"}')$q$, (select v from ag where chave = 'token')), '22023', 'CEP incompleto recusado');
select teste.erro(format($q$select public.rpc_publico_salvar_cadastro(%L, '{"nascimento":"2020-01-01"}')$q$, (select v from ag where chave = 'token')), '22023', 'nascimento implausível recusado');
select teste.ok((public.rpc_publico_salvar_cadastro((select v from ag where chave = 'token'), '{"cpf":"529.982.247-25","nascimento":"2001-03-04","cep":"01310-100"}')->>'situacao') = 'incompleto',
  'cadastro parcial fica incompleto');
reset role;
update public.contratos_modelo set ativo = false where ies_id = 1;
select teste.erro(format('select privado.aceite_elegivel((select p from public.pessoas p join public.oportunidades o on o.pessoa_id = p.id where o.id = %s), %s)',
  (select v from ag where chave = 'op'), (select v from ag where chave = 'op')), '22023', 'na pré-matrícula, contrato publicado é obrigatório');
insert into public.contratos_modelo(ies_id, versao, texto, ativo, criado_por) values (1, (select coalesce(max(versao), 0) + 1 from public.contratos_modelo where ies_id = 1), 'Termo de confirmação da pré-matrícula (fictício). ' || repeat('Cláusula de teste. ', 10), true, teste.id('gestor_a'));
select teste.erro(format('select privado.aceite_elegivel((select p from public.pessoas p join public.oportunidades o on o.pessoa_id = p.id where o.id = %s), %s)',
  (select v from ag where chave = 'op'), (select v from ag where chave = 'op')), '22023', 'confirmar a pré-matrícula exige cadastro completo');
set role anon;
select teste.ok((public.rpc_publico_salvar_cadastro((select v from ag where chave = 'token'), '{"cpf":"529.982.247-25","nascimento":"2001-03-04","cep":"01310-100","logradouro":"Avenida Fictícia",
  "numero":"100","bairro":"Centro","cidade":"São Paulo","uf":"sp","rg":"12.345.678-9","rg_orgao":"SSP-SP"}')->>'situacao') = 'completo', 'cadastro completo');
select teste.ok((select s->'etapa_comercial'->>'codigo' = '07' and s->>'cadastro' = 'completo' and position('529982' in s::text) = 0 and position('Fictícia' in s::text) = 0
                   from (select public.rpc_api_situacao((select v from ag where chave = 'agente'), (select v::bigint from ag where chave = 'op')) s) x),
  'agente vê documentação pendente (07) e a situação do cadastro, nunca o CPF ou o endereço');
reset role;
select privado.aceite_elegivel((select p from public.pessoas p join public.oportunidades o on o.pessoa_id = p.id where o.id = (select v::bigint from ag where chave = 'op')),
  (select v::bigint from ag where chave = 'op'));
select teste.ok(true, 'com cadastro completo a pré-matrícula pode ser confirmada');

-- ---------------------------------------------------------------- fila de registro acadêmico
update public.oportunidades set etapa = 'matricula_comercial', matricula_comercial_em = now(), versao = versao + 1 where id = (select v::bigint from ag where chave = 'op');
select teste.ok((select situacao = 'aguardando_registro' from public.registros_academicos where oportunidade_id = (select v::bigint from ag where chave = 'op')),
  'matrícula comercial abre o registro acadêmico');
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
select teste.erro(format('select public.rpc_dossie(%s)', (select v from ag where chave = 'op')), '42501', 'comercial não abre o dossiê com dados pessoais');
select set_config('request.jwt.claim.sub', teste.id('gestor_b')::text, false);
select teste.erro('select public.rpc_fila_registro(1)', 'P0002', 'outra IES não vê a fila de registro');
select set_config('request.jwt.claim.sub', teste.id('secretaria_a')::text, false);
select teste.ok((select (i->>'situacao') = 'aguardando_registro' and i->>'cadastro' = 'completo' and i->>'protocolo' = lpad((select v from ag where chave = 'op'), 6, '0')
                   from jsonb_array_elements(public.rpc_fila_registro(1)->'itens') i where (i->>'oportunidade_id') = (select v from ag where chave = 'op')),
  'secretaria vê o candidato na fila com protocolo e cadastro completo');
select teste.ok((select d->'cadastro'->>'cpf' = '52998224725' and d->'cadastro'->>'uf' = 'SP' and d->'origem'->>'canal' = 'meta_ads' and (d->'proposta'->>'por_agente')::boolean
                   from (select public.rpc_dossie((select v::bigint from ag where chave = 'op')) d) x),
  'dossiê traz cadastro, origem do lead e proposta do agente');
select teste.erro(format($q$select public.rpc_atualizar_registro(%s, 'contrato_enviado', 'RA2027001')$q$, (select v from ag where chave = 'op')), '22023', 'não pula etapas do registro');
select teste.erro(format($q$select public.rpc_atualizar_registro(%s, 'registrado')$q$, (select v from ag where chave = 'op')), '22023', 'registrado exige número de matrícula');
select public.rpc_atualizar_registro((select v::bigint from ag where chave = 'op'), 'registrado', 'RA2027001');
select public.rpc_atualizar_registro((select v::bigint from ag where chave = 'op'), 'contrato_enviado');
reset role;
update public.oportunidades set val_documental = true, val_financeira = true, val_academica = true where id = (select v::bigint from ag where chave = 'op');
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('secretaria_a')::text, false);
select teste.erro(format('select public.rpc_confirmar(%s, (select versao from public.oportunidades where id = %s))', (select v from ag where chave = 'op'), (select v from ag where chave = 'op')),
  '22023', 'efetivação exige contrato assinado na formalização por pré-matrícula');
select public.rpc_atualizar_registro((select v::bigint from ag where chave = 'op'), 'contrato_assinado');
reset role;
select teste.ok((select etapa = 'confirmado' from public.oportunidades where id = (select v::bigint from ag where chave = 'op')) is false, 'ainda não efetivada');
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('secretaria_a')::text, false);
select public.rpc_confirmar((select v::bigint from ag where chave = 'op'), (select versao from public.oportunidades where id = (select v::bigint from ag where chave = 'op')));
set role anon;
select teste.ok((select e->'etapa_comercial'->>'codigo' = '12' from jsonb_array_elements(
                   public.rpc_api_eventos((select v from ag where chave = 'agente'), now() - interval '1 hour')->'eventos') e where e->>'evento' = 'matricula_efetivada' and e->>'oportunidade_id' = (select v from ag where chave = 'op')),
  'eventos avisam o agente da matrícula efetivada (12)');
select teste.ok((select count(*) >= 3 from jsonb_array_elements(public.rpc_api_eventos((select v from ag where chave = 'agente'), now() - interval '1 hour')->'eventos') e
                  where e->>'evento' = 'registro_academico' and e->>'oportunidade_id' = (select v from ag where chave = 'op')), 'eventos trazem cada passo do registro acadêmico');
select teste.ok((public.rpc_api_registrar((select v from ag where chave = 'agente'), (select v::bigint from ag where chave = 'op'),
  '{"direcao":"saida","resumo":"Boas-vindas e orientações de início.","acolhimento":true}')->'etapa_comercial'->>'codigo') = '13', 'acolhimento registrado (13)');

-- ---------------------------------------------------------------- transferência, descadastro, fila do agente e desligamento
insert into ag select 'op2', (public.rpc_api_lead((select v from ag where chave = 'leads'),
  '{"nome":"Rui Teste Agente (fictício)","email":"rui.agente@exemplo.invalid","curso_id":2,"coorte":"2027.1","solicitou_contato":true}'))->>'oportunidade_id';
select teste.ok((select count(*) >= 1 from jsonb_array_elements(public.rpc_api_fila((select v from ag where chave = 'agente'))) f
                  where (f->>'oportunidade_id') = (select v from ag where chave = 'op2') and f->'proxima_acao'->>'tipo' = 'cadencia'), 'lead novo entra na fila do agente (dia 0)');
select teste.erro(format($q$select public.rpc_api_registrar(%L, %s, '{"transferir":{"motivo":""}}')$q$, (select v from ag where chave = 'agente'), (select v from ag where chave = 'op2')),
  '22023', 'transferência exige motivo');
select public.rpc_api_registrar((select v from ag where chave = 'agente'), (select v::bigint from ag where chave = 'op2'), '{"transferir":{"motivo":"Pediu aproveitamento de disciplinas"}}');
select teste.ok((select count(*) = 0 from jsonb_array_elements(public.rpc_api_fila((select v from ag where chave = 'agente'))) f where (f->>'oportunidade_id') = (select v from ag where chave = 'op2')),
  'transferido para humano sai da fila do agente');
reset role;
select teste.ok((select count(*) = 1 from public.tarefas where oportunidade_id = (select v::bigint from ag where chave = 'op2') and tipo = 'primeiro_contato' and status = 'aberta' and vence_em <= now() + interval '1 hour'),
  'transferência antecipa a tarefa do responsável humano (prazo de 1 hora)');
set role anon;
select public.rpc_api_registrar((select v from ag where chave = 'agente'), (select v::bigint from ag where chave = 'op2'), '{"descadastro":true}');
reset role;
select teste.ok((select optout_whatsapp and optout_email from public.pessoas p join public.oportunidades o on o.pessoa_id = p.id where o.id = (select v::bigint from ag where chave = 'op2')),
  'descadastro pedido na conversa é gravado na hora');
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select public.rpc_configurar_agente(1, '{"agente_ativo":false}');
set role anon;
select teste.erro(format('select public.rpc_api_fila(%L)', (select v from ag where chave = 'agente')), '57014', 'desligar o agente bloqueia a API do agente na hora');
select teste.ok((public.rpc_api_lead((select v from ag where chave = 'leads'),
  '{"nome":"Ana Teste Leads (fictícia)","email":"ana.leads@exemplo.invalid","curso_id":1,"coorte":"2027.1","solicitou_contato":true}')->>'status') = 'criada',
  'com o agente desligado os leads continuam entrando');
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select public.rpc_revogar_chave_integracao((select (k->>'id')::bigint from jsonb_array_elements(public.rpc_agente(1)->'chaves') k where k->>'nome' = 'RD Station'));
set role anon;
select teste.erro(format($q$select public.rpc_api_lead(%L, '{"nome":"X"}')$q$, (select v from ag where chave = 'leads')), '28000', 'chave revogada deixa de funcionar');
reset role;
select teste.ok((select count(*) > 0 from public.auditoria where acao = 'dossie.ver'), 'abertura do dossiê auditada');
select teste.ok((select bool_and(ies_id = 1) from public.oportunidades where id in (select v::bigint from ag where chave in ('op','op2'))), 'nada criado fora da IES da chave');
