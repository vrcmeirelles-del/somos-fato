-- Matrícula 360° — migração 39: demonstração com agente comercial, registro acadêmico e marketing (dados fictícios).
-- Para o SQL Editor do projeto jbimijcvvekomovodfze. Requer as migrações anteriores (até a 038).
-- CONFIRA o projeto na URL antes de executar. Idempotente. Transação única. A última linha deve ser commit;
begin;
-- Matrícula 360° — migração 39: a demonstração passa a mostrar também o agente comercial, a pré-matrícula com registro acadêmico
-- (migração 37) e o marketing próprio (migração 38), com dados fictícios coerentes com a carga da migração 36.
--   * Configuração da demonstração: agente ligado (sem efeito externo: não há chave de integração criada), formalização por
--     pré-matrícula, pontuação do Playbook, ficha oficial dos cursos e termo de pré-matrícula publicado.
--   * Origem dos leads (UTM e página), conversas registradas pelo agente, qualificação, transferências para a equipe.
--   * Fila de registro acadêmico em todas as situações, com cadastro completo (CPF fictício com dígitos válidos).
--   * Página de captação publicada com visitas dos últimos 30 dias, três segmentos, disparos (gerado, agendado, rascunho) e
--     um fluxo de nutrição ativo. Tudo em modo simulação: nenhuma mensagem sai.
--   * "Restaurar" limpa e recria também esses dados; a carga é aplicada agora às IES de demonstração existentes.
-- Idempotente.

-- CPF fictício com dígitos verificadores válidos, derivado de um número (só para dados de demonstração).
create or replace function privado.cpf_demo(p_n bigint) returns text
language plpgsql immutable set search_path = '' as $$
declare b text := lpad(((p_n * 7919 + 100000003) % 999999999)::text, 9, '0'); s int; d1 int; d2 int; i int;
begin
  s := 0; for i in 1..9 loop s := s + substr(b, i, 1)::int * (11 - i); end loop;
  d1 := case when s % 11 < 2 then 0 else 11 - s % 11 end;
  s := 0; for i in 1..9 loop s := s + substr(b, i, 1)::int * (12 - i); end loop; s := s + d1 * 2;
  d2 := case when s % 11 < 2 then 0 else 11 - s % 11 end;
  return b || d1::text || d2::text;
end $$;

-- Limpeza da demonstração: inclui as tabelas novas que não têm ies_id (visitas das páginas e eventos de mensagens).
-- Chaves de integração ficam (configuração).
create or replace function privado.limpar_demo(p_ies bigint) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare t text; n int; total int := 0; passe int; restam int; manter constant text[] := array['ies','campus','cursos','escopos','usuarios','matriz_permissoes','auditoria',
  'convites','convites_usos','automacoes','trilhas_intervencao','documentos_exigidos','contratos_modelo','modelos_mensagem','integracoes','formularios',
  'funis','funil_versoes','funil_etapas','funil_cadencias','funil_metas','trilhas','modulos','rubricas','rubrica_criterios','cenarios','avaliacoes','pdis','progresso_modulos',
  'planos','objetivos','acoes','concorrencia','protocolos','chaves_integracao'];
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

-- Carga dos módulos de agente, registro acadêmico e marketing (depois de privado.semear_demo).
create or replace function privado.semear_demo_extra(p_ies bigint, p_usuario uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_coorte text; v_form bigint; v_pag bigint; v_slug text := 'demo' || p_ies || '-vestibular'; rr record; i int; n_conv int := 0; n_reg int := 0;
  seg_meta bigint; seg_doc bigint; seg_perd bigint; d_ger bigint; d_ag bigint; v_fluxo bigint; n_msg int := 0; st text;
  saidas constant text[] := array[
    'Primeiro contato: apresentei o curso, a rotina das aulas e perguntei quando pretende começar.',
    'Retomada: enviei a mensalidade oficial e a condição vigente; perguntei qual horário funciona melhor.',
    'Apresentei os diferenciais da ficha oficial do curso e convidei para a aula experimental.',
    'Expliquei as etapas da pré-matrícula no portal e enviei o link pessoal.'];
  entradas constant text[] := array[
    'Quer começar no próximo semestre; trabalha durante o dia e prefere o noturno.',
    'Perguntou sobre bolsas e se pode parcelar a primeira mensalidade.',
    'Está comparando com outra instituição; o preço pesa mais que a distância.',
    'Pediu para falar com a família antes de decidir.',
    'Confirmou interesse e perguntou quais documentos precisa enviar.'];
begin
  if not coalesce((select demonstracao from public.ies where id = p_ies), false) then raise exception 'Só IES de demonstração recebem carga sintética' using errcode = '42501'; end if;
  select max(coorte) into v_coorte from public.oportunidades where ies_id = p_ies;

  -- configuração e ficha dos cursos
  update public.ies set agente_ativo = true, agente_desconto_max_pct = 20, formalizacao = 'pre_matricula', modelo_score = 'playbook-2027', envio_modo = 'simulacao'
   where id = p_ies;
  update public.cursos c set ficha_atualizada_em = now(), ficha = jsonb_build_object(
      'duracao', case when c.modalidade = 'ead' then '4 semestres' when c.nome ilike 'Direito%' then '10 semestres' else '8 semestres' end,
      'requisitos', 'Ensino médio completo (certificado e histórico). Processo seletivo online ou nota do ENEM.',
      'rotina', case when c.modalidade = 'ead' then 'Aulas online com encontros presenciais de avaliação no polo, uma vez por bimestre.'
                     when c.turno = 'noturno' then 'Aulas de segunda a sexta, das 19h às 22h30.' else 'Aulas de segunda a sexta, das 7h30 às 11h40.' end,
      'diferenciais', 'Exemplo fictício: atividades práticas desde o primeiro período, laboratório próprio e programa de estágio com parceiros.',
      'situacao_regulatoria', 'Exemplo fictício: curso autorizado (portaria de demonstração).',
      'custos_adicionais', 'Sem taxa de matrícula. Material didático incluso.',
      'condicao_vigente', 'Exemplo fictício: até 20% de desconto para matrículas confirmadas até o fim do mês.',
      'inicio', 'Início das aulas na primeira semana do semestre letivo.',
      'observacoes', 'Aproveitamento de estudos e transferência: transferir para a secretaria.')
   where c.ies_id = p_ies;
  if not exists (select 1 from public.contratos_modelo where ies_id = p_ies and ativo) then
    insert into public.contratos_modelo(ies_id, versao, texto, ativo, criado_por)
    values (p_ies, (select coalesce(max(versao), 0) + 1 from public.contratos_modelo where ies_id = p_ies),
      'TERMO DE CONFIRMAÇÃO DE PRÉ-MATRÍCULA (DEMONSTRAÇÃO)' || chr(10) || chr(10) ||
      'Confirmo meu interesse no curso, turno, modalidade e condição comercial indicados nesta página. Estou ciente de que **esta confirmação não substitui o contrato de prestação de serviços educacionais**, que será enviado pela instituição depois da conferência dos documentos e do registro acadêmico. Autorizo o tratamento dos meus dados para esta finalidade, conforme a política de privacidade. Texto fictício, apenas para demonstração.', true, p_usuario);
  end if;

  -- formulário e página de captação
  select id into v_form from public.formularios where slug = v_slug;
  if v_form is null then
    insert into public.formularios(ies_id, slug, titulo, descricao, cursos, coorte, texto_consentimento, versao_consentimento, criado_por)
    values (p_ies, v_slug, 'Vestibular ' || v_coorte || ' (demonstração)', 'Inscrição fictícia para demonstração.',
            (select array_agg(id order by id) from public.cursos where ies_id = p_ies), v_coorte,
            'Autorizo a instituição a entrar em contato por e-mail, telefone e WhatsApp sobre cursos, processo seletivo e matrícula. Posso pedir o descadastro a qualquer momento. Texto fictício de demonstração.', 1, p_usuario)
    returning id into v_form;
  else
    update public.formularios set coorte = v_coorte, cursos = (select array_agg(id order by id) from public.cursos where ies_id = p_ies), ativo = true where id = v_form;
  end if;
  insert into public.paginas_captacao(ies_id, slug, titulo, formulario_id, cor, publicada, criado_por, atualizado_por, blocos)
  values (p_ies, v_slug, 'Vestibular ' || v_coorte || ' · Demonstração', v_form, '#1b64be', true, p_usuario, p_usuario, privado.validar_blocos(jsonb_build_array(
    jsonb_build_object('tipo', 'destaque', 'titulo', 'Seu futuro começa aqui', 'texto', 'Graduação presencial e EaD com inscrições abertas para ' || v_coorte || '. Página fictícia de demonstração.', 'botao', 'Quero me inscrever'),
    jsonb_build_object('tipo', 'numeros', 'titulo', 'A instituição em números (fictícios)', 'itens', jsonb_build_array(
      jsonb_build_object('titulo', '25 anos', 'texto', 'de história'), jsonb_build_object('titulo', '5 cursos', 'texto', 'presenciais e EaD'),
      jsonb_build_object('titulo', '92%', 'texto', 'de satisfação'), jsonb_build_object('titulo', '0', 'texto', 'taxa de matrícula'))),
    jsonb_build_object('tipo', 'beneficios', 'titulo', 'Por que estudar conosco', 'itens', jsonb_build_array(
      jsonb_build_object('titulo', 'Prática desde o início', 'texto', 'Laboratórios e projetos reais a partir do primeiro período.'),
      jsonb_build_object('titulo', 'Bolsas e condições', 'texto', 'Programas institucionais, ProUni e FIES conforme o edital.'),
      jsonb_build_object('titulo', 'Matrícula 100% digital', 'texto', 'Documentos e confirmação pelo celular, com acompanhamento da equipe.'))),
    jsonb_build_object('tipo', 'depoimentos', 'titulo', 'Quem estuda aqui (depoimentos fictícios)', 'itens', jsonb_build_array(
      jsonb_build_object('titulo', 'Ana, Direito', 'texto', 'A matrícula foi toda pelo celular e tiraram minhas dúvidas na hora.'),
      jsonb_build_object('titulo', 'Pedro, Gestão de RH (EaD)', 'texto', 'Consigo estudar à noite depois do trabalho.'))),
    jsonb_build_object('tipo', 'faq', 'titulo', 'Perguntas frequentes', 'itens', jsonb_build_array(
      jsonb_build_object('titulo', 'Como é o processo seletivo?', 'texto', 'Redação online ou nota do ENEM, conforme o edital.'),
      jsonb_build_object('titulo', 'Tem taxa de matrícula?', 'texto', 'Não. Os valores estão na ficha de cada curso.'),
      jsonb_build_object('titulo', 'Posso usar o FIES ou o ProUni?', 'texto', 'Sim, conforme as regras e o calendário do programa.'))),
    jsonb_build_object('tipo', 'chamada', 'titulo', 'Garanta sua vaga', 'texto', 'Inscrição gratuita em menos de 2 minutos.', 'botao', 'Inscrever-me agora'))))
  returning id into v_pag;
  insert into public.visitas_pagina(pagina_id, dia, origem, visitas)
  select v_pag, (now() at time zone 'America/Sao_Paulo')::date - g.d, u.org, 5 + abs(hashtext(g.d::text || u.org)) % case u.org when 'meta' then 60 when 'google' then 40 when 'instagram' then 25 else 15 end
    from generate_series(0, 29) g(d) cross join unnest(array['meta','google','instagram','direto']) u(org)
  on conflict do nothing;

  -- origem dos leads da coorte atual (UTM, campanha e página)
  update public.oportunidades x set origem_lead = jsonb_strip_nulls(jsonb_build_object(
      'canal', case k.canal when 'meta_ads' then 'meta' when 'google_ads' then 'google' else (array['direto','instagram','indicacao'])[1 + abs(hashtext(x.id::text)) % 3] end,
      'utm_source', case k.canal when 'meta_ads' then 'meta' when 'google_ads' then 'google' end,
      'utm_medium', case when k.canal is not null then 'cpc' end, 'utm_campaign', k.codigo,
      'pagina', case when abs(hashtext(x.id::text || 'p')) % 10 < 6 then v_slug end))
    from (select o2.id, c.canal, c.codigo from public.oportunidades o2 left join public.campanhas c on c.id = o2.campanha_id where o2.ies_id = p_ies and o2.coorte = v_coorte) k
   where x.id = k.id;

  -- conversas do agente, qualificação e transferências
  for rr in select x.id, x.etapa, x.criado_em, row_number() over (order by x.id) rn from public.oportunidades x
            where x.ies_id = p_ies and x.coorte = v_coorte and x.etapa in ('contato','inscrito','pre_matricula','matricula_comercial') order by x.id limit 70 loop
    insert into public.interacoes(ies_id, oportunidade_id, tipo, resumo, usuario_id, direcao, autor, em) values
      (p_ies, rr.id, 'agente_ia', saidas[1], null, 'saida', 'agente', rr.criado_em + interval '2 minutes'),
      (p_ies, rr.id, 'agente_ia', entradas[1 + abs(hashtext(rr.id::text)) % 5], null, 'entrada', 'agente', rr.criado_em + interval '40 minutes'),
      (p_ies, rr.id, 'agente_ia', saidas[2 + abs(hashtext(rr.id::text || 's')) % 3], null, 'saida', 'agente', rr.criado_em + interval '45 minutes');
    update public.oportunidades set ultima_interacao_em = rr.criado_em + interval '45 minutes',
      qualificacao = jsonb_build_object('ingresso_imediato', abs(hashtext(rr.id::text || 'i')) % 3 > 0, 'requisitos_atendidos', true,
                                        'investimento_compativel', abs(hashtext(rr.id::text || 'v')) % 2 = 0, 'objetivo', 'carreira na área do curso'),
      humano_solicitado_em = case when rr.etapa = 'contato' and rr.rn % 9 = 0 then now() - interval '3 hours' end
     where id = rr.id;
    n_conv := n_conv + 1;
  end loop;

  -- registro acadêmico (pré-matrícula concluída e efetivadas da coorte atual) com cadastro completo
  insert into public.cadastros_candidato(pessoa_id, ies_id, cpf, rg, rg_orgao, nascimento, cep, logradouro, numero, bairro, cidade, uf)
  select o.pessoa_id, p_ies, privado.cpf_demo(o.pessoa_id), (10000000 + o.pessoa_id)::text, 'SSP-UF', date '2000-01-01' + (abs(hashtext(o.id::text)) % 4000),
         '01000' || lpad((abs(hashtext(o.id::text)) % 1000)::text, 3, '0'), 'Rua Fictícia de Demonstração', (10 + o.id % 900)::text, 'Centro', 'Cidade Exemplo', 'SP'
    from public.oportunidades o where o.ies_id = p_ies and o.coorte = v_coorte and o.etapa in ('pre_matricula','matricula_comercial','confirmado')
     and (o.etapa <> 'pre_matricula' or o.id % 2 = 0)
  on conflict (pessoa_id) do nothing;
  for rr in select x.id, x.etapa, row_number() over (order by x.id) rn from public.oportunidades x
            where x.ies_id = p_ies and x.coorte = v_coorte and x.etapa in ('matricula_comercial','confirmado') loop
    st := case when rr.etapa = 'confirmado' then 'contrato_assinado' else (array['aguardando_registro','aguardando_registro','aguardando_registro','registrado','registrado','contrato_enviado','contrato_assinado'])[1 + rr.rn % 7] end;
    insert into public.registros_academicos(oportunidade_id, ies_id, situacao, numero_matricula, acolhido_em, atualizado_por, atualizado_em)
    values (rr.id, p_ies, st, case when st <> 'aguardando_registro' then 'RA' || replace(v_coorte, '.', '') || lpad(rr.id::text, 5, '0') end,
            case when rr.etapa = 'confirmado' and rr.rn % 2 = 0 then now() - interval '1 day' end, p_usuario, now() - make_interval(hours => (rr.rn % 48)::int))
    on conflict (oportunidade_id) do update set situacao = excluded.situacao, numero_matricula = excluded.numero_matricula, acolhido_em = excluded.acolhido_em;
    n_reg := n_reg + 1;
  end loop;

  -- segmentos, disparos e fluxo (modo simulação)
  insert into public.segmentos(ies_id, nome, filtro, criado_por) values
    (p_ies, 'Leads do Meta sem resposta há 3 dias', jsonb_build_object('canais', jsonb_build_array('meta'), 'coortes', jsonb_build_array(v_coorte), 'etapas', jsonb_build_array('novo','contato'), 'sem_interacao_dias', 3), p_usuario)
    returning id into seg_meta;
  insert into public.segmentos(ies_id, nome, filtro, criado_por) values
    (p_ies, 'Pré-matrícula com documentos pendentes', jsonb_build_object('coortes', jsonb_build_array(v_coorte), 'etapas', jsonb_build_array('pre_matricula')), p_usuario)
    returning id into seg_doc;
  insert into public.segmentos(ies_id, nome, filtro, criado_por) values
    (p_ies, 'Perdidos das coortes anteriores (consentimento)', jsonb_build_object('etapas', jsonb_build_array('perdido'), 'base_legal', jsonb_build_array('consentimento')), p_usuario)
    returning id into seg_perd;
  insert into public.disparos(ies_id, nome, segmento_id, canal, assunto, corpo, agendado_para, status, criado_por, aprovado_por)
  values (p_ies, 'Convite para a aula experimental', seg_meta, 'email', '{{nome}}, venha para a aula experimental de {{curso}}',
          'Olá {{nome}}! No sábado tem aula experimental de {{curso}} na {{instituicao}}. Responda esta mensagem para garantir sua vaga. Para sair da lista: {{descadastro}}',
          now() - interval '2 days', 'agendado', p_usuario, p_usuario) returning id into d_ger;
  perform privado.auto_disparos(p_ies);
  insert into public.disparos(ies_id, nome, segmento_id, canal, corpo, agendado_para, status, criado_por, aprovado_por)
  values (p_ies, 'Lembrete: documentos da pré-matrícula', seg_doc, 'whatsapp',
          'Oi {{nome}}! Falta pouco para garantir sua vaga em {{curso}}: envie os documentos pelo seu link pessoal do portal. Para não receber mais: {{descadastro}}',
          now() + interval '2 days', 'agendado', p_usuario, p_usuario) returning id into d_ag;
  insert into public.disparos(ies_id, nome, segmento_id, canal, assunto, corpo, status, criado_por)
  values (p_ies, 'Nova chance: condições para o próximo semestre', seg_perd, 'email', '{{nome}}, temos novidades para o próximo semestre',
          'Olá {{nome}}! Abrimos as inscrições para o próximo semestre com novas condições. Quer conversar? Para sair da lista: {{descadastro}}', 'rascunho', p_usuario);
  insert into public.fluxos_nutricao(ies_id, nome, segmento_id, passos, ativo, criado_por, ativado_por)
  values (p_ies, 'Nutrição de leads do Meta', seg_meta, privado.validar_passos(jsonb_build_array(
      jsonb_build_object('dia', 0, 'canal', 'whatsapp', 'corpo', 'Oi {{nome}}! Vi seu interesse em {{curso}}. Quer saber a mensalidade e a rotina das aulas? Para sair: {{descadastro}}'),
      jsonb_build_object('dia', 2, 'canal', 'email', 'assunto', '{{nome}}, conheça o curso de {{curso}}', 'corpo', 'Separamos os diferenciais e a condição vigente do curso. Para sair da lista: {{descadastro}}'),
      jsonb_build_object('dia', 5, 'canal', 'whatsapp', 'corpo', '{{nome}}, ficou alguma dúvida de horário ou de investimento? Posso ajudar. Para sair: {{descadastro}}'))),
    true, p_usuario, p_usuario) returning id into v_fluxo;
  perform privado.auto_nutricao(p_ies);
  update public.fluxo_inscricoes set inicio_em = now() - interval '3 days' where fluxo_id = v_fluxo;
  perform privado.auto_nutricao(p_ies);
  select count(*) into n_msg from public.mensagens where ies_id = p_ies and origem in ('disparo','fluxo');

  return jsonb_build_object('conversas_agente', n_conv, 'registros_academicos', n_reg, 'pagina', v_slug, 'mensagens_simuladas', n_msg);
end $$;
revoke execute on function privado.cpf_demo(bigint), privado.limpar_demo(bigint), privado.semear_demo_extra(bigint, uuid) from public, anon, authenticated;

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
  perform privado.auditar(p_ies, 'demo.restaurar', 'ies', p_ies::text, a || r);
  return a || r;
end $$;

-- Aplica a carga nova às demonstrações já existentes (recria o movimento; configuração, equipe e convites ficam).
do $$ declare i record; v_master uuid := (select id from public.usuarios where master and revogado_em is null order by id limit 1); begin
  if v_master is null then return; end if;
  for i in select id from public.ies where demonstracao loop
    perform privado.limpar_demo(i.id);
    perform privado.semear_demo(i.id, v_master);
    perform privado.semear_demo_extra(i.id, v_master);
  end loop;
end $$;

revoke execute on all functions in schema public from public, anon;
grant execute on function public.rpc_master_criar_demo(text), public.rpc_restaurar_demo(bigint) to authenticated;
select privado.conceder_publico();

commit;
