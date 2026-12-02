-- Matrícula 360° — migração 41: scripts de situação (visualizou sem responder, decisor, ameaça de avaliação, reclamação pública) e reputação online.
-- Para o SQL Editor do projeto jbimijcvvekomovodfze. Requer as migrações anteriores (até a 040).
-- CONFIRA o projeto na URL antes de executar. Idempotente. Transação única. A última linha deve ser commit;
begin;
-- Matrícula 360° — migração 41: scripts de situação e reputação online.
--   * Quatro scripts novos de situação: "visualizou e não respondeu", "quem decide não responde", ameaça de avaliação ruim
--     para conseguir desconto e resposta a reclamação pública.
--   * Reputação (regra automática "reputacao", de hora em hora):
--       - quem responde a uma pesquisa de ingressante ou aluno recebe o convite para avaliar a instituição no Google,
--         QUALQUER QUE SEJA A NOTA. Não há convite seletivo só para satisfeitos ("review gating"), que as políticas do
--         Google proíbem [não verificado: conferir a política vigente];
--       - nota igual ou abaixo do alerta (padrão 6) gera atendimento: caso para aluno confirmado ou tarefa para o
--         responsável nas demais etapas;
--       - no máximo um convite por pessoa a cada 180 dias. O convite passa pela caixa de saída: respeita descadastro e
--         base legal e fica simulado até o envio real ser ligado.
-- Idempotente.

-- ---------------------------------------------------------------- scripts de situação
create or replace function privado.scripts_situacao(p_ies bigint) returns int
language plpgsql security definer set search_path = '' as $$
declare s jsonb; n int := 0;
  lista constant jsonb := $json$[
  {"codigo":"visualizou-sem-resposta","categoria":"tempo","titulo":"Visualizou a mensagem e não respondeu","canais":["whatsapp"],
   "gatilhos":["(mensagem lida, sem resposta há 2 ou 3 dias)"],
   "objetivo":"Voltar uma única vez com uma pergunta fácil de responder, sem cobrar a resposta.",
   "acolhimento":"Oi, {{nome}}! Sei que a rotina é corrida.",
   "perguntas":["O que ficou faltando para você decidir: horário, valor ou documentos?"],
   "resposta":"Para facilitar: prefere que eu te mande um resumo curto do {{curso}} com a mensalidade e a rotina, ou uma ligação rápida de 5 minutos? Se agora não for o momento, me diga quando posso voltar a falar com você.",
   "evidencias":"Resumo da proposta com validade real.",
   "avanco":"Qual opção fica melhor para você?",
   "evitar":"Repetir a mesma mensagem; cobrar a resposta; mandar várias mensagens seguidas; contatar fora do horário permitido.",
   "referencia":"Playbook §20"},
  {"codigo":"decisor-nao-responde","categoria":"familia","titulo":"Quem decide (família ou responsável) não responde",
   "gatilhos":["meu pai ainda não viu","minha mãe vai ver","estou esperando a resposta de casa"],
   "objetivo":"Ajudar o candidato a levar a informação a quem decide, sem passar por cima dele.",
   "acolhimento":"Entendo, {{nome}}. Decidir em família leva um tempo mesmo.",
   "perguntas":["Quem mais participa da decisão?","O que você acha que vai pesar mais para eles: valor, rotina ou o curso em si?"],
   "resposta":"Posso preparar um resumo de uma página com o curso, a duração, a rotina, o investimento e a condição vigente [com validade], para você mostrar a eles. Se preferirem, também agendo uma conversa com todos, por telefone ou na unidade.",
   "evidencias":"Resumo da proposta; opção de visita.",
   "avanco":"Quer que eu envie o resumo agora para você encaminhar?",
   "evitar":"Pedir o contato do familiar para abordar por conta própria; pressionar por prazo.",
   "referencia":"Playbook §11 e §17"},
  {"codigo":"ameaca-avaliacao","categoria":"outra","titulo":"Ameaça de avaliação ruim para conseguir desconto",
   "gatilhos":["se não der desconto vou falar mal","vou postar no Reclame Aqui","vou dar uma estrela"],
   "objetivo":"Separar uma reclamação legítima de uma pressão por desconto e manter a regra de autonomia.",
   "acolhimento":"Entendo sua insatisfação, {{nome}}, e quero resolver o que for possível.",
   "perguntas":["Aconteceu algum problema no atendimento ou na matrícula que eu possa corrigir agora?"],
   "resposta":"Se houve algum problema, vou tratar com a equipe responsável e te dar retorno até [prazo]. Sobre o valor, a condição que posso oferecer é [condição dentro da autonomia]; um pedido diferente passa pela coordenação, que analisa e responde formalmente. Você é livre para avaliar a instituição como quiser: nosso compromisso é resolver o que estiver ao nosso alcance.",
   "evidencias":"Histórico do atendimento; matriz de descontos aprovada.",
   "avanco":"Posso registrar agora o problema que você enfrentou para a equipe tratar?",
   "evitar":"Conceder desconto em troca de avaliação; pedir para não avaliar; responder com ironia ou ameaça; discutir em público.",
   "referencia":"Playbook §41; política de avaliações das plataformas"},
  {"codigo":"reclamacao-publica","categoria":"credibilidade","titulo":"Resposta a reclamação pública (Google ou Reclame Aqui)","canais":["whatsapp","telefone"],
   "gatilhos":["(avaliação negativa ou reclamação publicada)"],
   "objetivo":"Responder rápido, em tom respeitoso, assumindo o próximo passo, sem expor dados da pessoa.",
   "acolhimento":"Olá, {{nome}}. Lamentamos a experiência que você relatou.",
   "perguntas":["(no canal privado) Pode me contar o que aconteceu, para eu encaminhar à área certa?"],
   "resposta":"Resposta pública sugerida: \"Olá. Lamentamos a sua experiência e já entramos em contato pelo canal privado para entender o ocorrido e resolver. Seguimos à disposição.\" No canal privado: entender o caso, registrar e dar retorno com prazo [prazo].",
   "evidencias":"Registro do caso e do retorno dado.",
   "avanco":"Combinamos um retorno até [data]?",
   "evitar":"Expor dados pessoais, de matrícula ou financeiros na resposta pública; discutir detalhes em público; demorar mais de 1 dia útil.",
   "referencia":"Playbook §29"}
  ]$json$::jsonb;
begin
  for s in select * from jsonb_array_elements(lista) loop
    insert into public.scripts_venda(ies_id, codigo, categoria, titulo, gatilhos, produtos, canais, objetivo, acolhimento, perguntas, resposta, evidencias, avanco, evitar, referencia, padrao)
    values (p_ies, s->>'codigo', s->>'categoria', s->>'titulo', array(select jsonb_array_elements_text(coalesce(s->'gatilhos', '[]'))), array['todos'],
      coalesce(nullif(array(select jsonb_array_elements_text(s->'canais')), '{}'), array['whatsapp','telefone','presencial']),
      s->>'objetivo', s->>'acolhimento', array(select jsonb_array_elements_text(coalesce(s->'perguntas', '[]'))), s->>'resposta', s->>'evidencias', s->>'avanco', s->>'evitar', s->>'referencia', true)
    on conflict (ies_id, codigo) do nothing;
    if found then n := n + 1; end if;
  end loop;
  return n;
end $$;
select privado.scripts_situacao(id) from public.ies;
create or replace function privado.ies_scripts_padrao() returns trigger
language plpgsql security definer set search_path = '' as $$ begin perform privado.scripts_padrao(new.id); perform privado.scripts_situacao(new.id); return new; end $$;

-- ---------------------------------------------------------------- reputação online
alter table public.ies add column if not exists avaliacao_link text check (avaliacao_link is null or (avaliacao_link ~ '^https://\S{8,}$' and length(avaliacao_link) <= 300));
alter table public.ies add column if not exists avaliacao_canal text not null default 'whatsapp' check (avaliacao_canal in ('whatsapp','email'));
alter table public.ies add column if not exists avaliacao_texto text not null default
  'Olá, {{nome}}! Obrigado por responder à nossa pesquisa. Sua opinião ajuda outros estudantes a escolher: se puder, avalie a {{instituicao}} no Google: {{link_avaliacao}}. Para não receber mais mensagens: {{descadastro}}'
  check (length(avaliacao_texto) between 30 and 1000);
alter table public.ies add column if not exists avaliacao_nota_alerta int not null default 6 check (avaliacao_nota_alerta between 0 and 9);

create table if not exists public.reputacao_respostas (
  resposta_id bigint primary key references public.respostas_pesquisa(id),
  ies_id bigint not null references public.ies(id),
  oportunidade_id bigint not null references public.oportunidades(id),
  nps int,
  convite text not null check (convite in ('na_fila','simulado','bloqueado','sem_link','ja_convidado','fora_do_publico')),
  caso_id bigint references public.casos(id),
  tarefa_id bigint references public.tarefas(id),
  processado_em timestamptz not null default now()
);
create index if not exists reputacao_ies on public.reputacao_respostas(ies_id, processado_em desc);
create index if not exists reputacao_op on public.reputacao_respostas(oportunidade_id);
create index if not exists reputacao_caso on public.reputacao_respostas(caso_id);
create index if not exists reputacao_tarefa on public.reputacao_respostas(tarefa_id);
alter table public.reputacao_respostas enable row level security;
revoke all on public.reputacao_respostas from anon, authenticated;
do $$ begin
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'privado' and p.proname = 'mfa_ok') then
    execute 'drop policy if exists mfa_obrigatorio on public.reputacao_respostas; create policy mfa_obrigatorio on public.reputacao_respostas as restrictive for all to authenticated using ((select privado.mfa_ok()))';
  end if;
  alter table public.automacoes drop constraint if exists automacoes_codigo_check;
  alter table public.automacoes add constraint automacoes_codigo_check check (codigo in ('ciclo_maim','regua','expirar_propostas','rematricula',
    'escalonar_casos','casos_financeiros','bloqueio_inadimplentes','limpeza_tecnica','disparos','nutricao','reputacao'));
end $$;

-- Processa as respostas novas (últimos 30 dias): convite para avaliar (todas as notas) e atendimento para nota baixa.
create or replace function privado.auto_reputacao(p_ies bigint) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare i public.ies; r record; v_convite text; v_caso bigint; v_tarefa bigint; st text; n_conv int := 0; n_alerta int := 0; n_total int := 0;
begin
  select * into i from public.ies where id = p_ies;
  for r in select rp.id, rp.oportunidade_id, rp.nps, pq.publico, pq.nome pesquisa, o.etapa, o.pessoa_id, o.responsavel_id, o.ies_id, o.curso_id
             from public.respostas_pesquisa rp join public.pesquisas pq on pq.id = rp.pesquisa_id join public.oportunidades o on o.id = rp.oportunidade_id
            where pq.ies_id = p_ies and rp.respondido_em > now() - interval '30 days'
              and not exists (select 1 from public.reputacao_respostas x where x.resposta_id = rp.id)
            order by rp.id limit 500 loop
    n_total := n_total + 1; v_caso := null; v_tarefa := null;
    -- convite para avaliar: independente da nota
    if r.publico not in ('ingressante','aluno') then v_convite := 'fora_do_publico';
    elsif i.avaliacao_link is null then v_convite := 'sem_link';
    elsif exists (select 1 from public.reputacao_respostas x join public.oportunidades o2 on o2.id = x.oportunidade_id
                   where o2.pessoa_id = r.pessoa_id and x.convite in ('na_fila','simulado') and x.processado_em > now() - interval '180 days') then v_convite := 'ja_convidado';
    else
      st := privado.enfileirar(r.oportunidade_id, i.avaliacao_canal, case when i.avaliacao_canal = 'email' then 'Sua opinião sobre a {{instituicao}}' end,
              replace(i.avaliacao_texto, '{{link_avaliacao}}', i.avaliacao_link), 'reputacao');
      v_convite := case st when 'pendente' then 'na_fila' when 'simulada' then 'simulado' else 'bloqueado' end;
      if v_convite <> 'bloqueado' then n_conv := n_conv + 1; end if;
    end if;
    -- nota baixa: atendimento (caso para aluno confirmado; tarefa nas demais etapas em que cabe agendamento)
    if r.nps is not null and r.nps <= i.avaliacao_nota_alerta then
      if r.etapa = 'confirmado' then
        -- caso já aberto para o aluno: registra a nova nota nele em vez de abrir outro
        select c.id into v_caso from public.casos c where c.oportunidade_id = r.oportunidade_id and c.motivo = 'outro' and c.status in ('aberto','em_atendimento') order by c.id desc limit 1;
        if v_caso is not null then
          insert into public.casos_eventos(caso_id, tipo, texto) values (v_caso, 'nota', left(format('Nova resposta com nota %s na pesquisa "%s".', r.nps, r.pesquisa), 1000));
          update public.casos set prioridade = 'alta' where id = v_caso;
        else
        v_caso := privado.abrir_caso((select o from public.oportunidades o where o.id = r.oportunidade_id), 'outro', 'automacao', 'alta',
          left(format('Nota %s na pesquisa "%s". Entrar em contato, entender o motivo e registrar o retorno.', r.nps, r.pesquisa), 1000), null);
        end if;
      elsif r.etapa in ('novo','contato','inscrito','pre_matricula','matricula_comercial') then
        insert into public.tarefas(ies_id, oportunidade_id, tipo, canal, responsavel_id, vence_em, descricao)
        values (r.ies_id, r.oportunidade_id, 'agendamento', 'telefone', coalesce(r.responsavel_id, privado.distribuir(r.ies_id, r.curso_id)), now() + interval '1 day',
                left(format('Nota %s na pesquisa "%s": ligar, entender o motivo e registrar.', r.nps, r.pesquisa), 300))
        returning id into v_tarefa;
      end if;
      n_alerta := n_alerta + 1;
    end if;
    insert into public.reputacao_respostas(resposta_id, ies_id, oportunidade_id, nps, convite, caso_id, tarefa_id)
    values (r.id, p_ies, r.oportunidade_id, r.nps, v_convite, v_caso, v_tarefa);
  end loop;
  return jsonb_build_object('respostas', n_total, 'convites', n_conv, 'alertas', n_alerta);
end $$;

create or replace function privado.automacoes_padrao(p_ies bigint) returns void
language sql security definer set search_path = '' as $$
  insert into public.automacoes(ies_id, codigo, ativa, parametros) values
    (p_ies, 'ciclo_maim', true, '{}'), (p_ies, 'regua', true, '{}'), (p_ies, 'expirar_propostas', true, '{}'),
    (p_ies, 'rematricula', true, '{}'), (p_ies, 'escalonar_casos', true, '{"horas_vencido": 24}'),
    (p_ies, 'casos_financeiros', true, '{"dias_atraso": 30}'), (p_ies, 'bloqueio_inadimplentes', false, '{"dias_atraso": 60}'),
    (p_ies, 'limpeza_tecnica', true, '{}'), (p_ies, 'disparos', true, '{}'), (p_ies, 'nutricao', true, '{}'), (p_ies, 'reputacao', true, '{}')
  on conflict (ies_id, codigo) do nothing;
$$;

create or replace function privado.executar_automacoes(p_ies bigint default null, p_origem text default 'agendador') returns jsonb
language plpgsql security definer set search_path = '' as $$
declare i record; a public.automacoes; r jsonb; tudo jsonb := '{}'::jsonb; por_ies jsonb; ex bigint; mudou boolean;
begin
  for i in select id from public.ies where status = 'ativa' and (p_ies is null or id = p_ies) loop
    perform privado.automacoes_padrao(i.id);
    insert into public.automacoes_execucoes(ies_id, origem, inicio) values (i.id, p_origem, clock_timestamp()) returning id into ex;
    por_ies := '{}'::jsonb; mudou := false;
    for a in select * from public.automacoes where ies_id = i.id and ativa order by codigo loop
      begin
        r := case a.codigo
          when 'ciclo_maim' then privado.auto_ciclo_maim(i.id)
          when 'regua' then privado.auto_regua(i.id)
          when 'expirar_propostas' then privado.auto_expirar_propostas(i.id)
          when 'rematricula' then privado.auto_rematricula(i.id)
          when 'escalonar_casos' then privado.auto_escalonar_casos(i.id, coalesce((a.parametros->>'horas_vencido')::int, 24))
          when 'casos_financeiros' then privado.auto_casos_financeiros(i.id, coalesce((a.parametros->>'dias_atraso')::int, 30))
          when 'bloqueio_inadimplentes' then privado.auto_bloqueio_inadimplentes(i.id, coalesce((a.parametros->>'dias_atraso')::int, 60))
          when 'limpeza_tecnica' then privado.auto_limpeza(i.id)
          when 'disparos' then privado.auto_disparos(i.id)
          when 'nutricao' then privado.auto_nutricao(i.id)
          when 'reputacao' then privado.auto_reputacao(i.id) end;
      exception when others then r := jsonb_build_object('erro', sqlerrm);
      end;
      update public.automacoes set ultima_execucao = now(), ultimo_resultado = r where ies_id = i.id and codigo = a.codigo;
      por_ies := por_ies || jsonb_build_object(a.codigo, r);
      if exists (select 1 from jsonb_each(r) e where e.key = 'erro' or (jsonb_typeof(e.value) = 'number' and (e.value)::text <> '0')) then mudou := true; end if;
    end loop;
    update public.automacoes_execucoes set fim = clock_timestamp(), resultado = por_ies where id = ex;
    if mudou or p_origem = 'manual' then perform privado.auditar(i.id, 'automacao.executar', 'ies', i.id::text, jsonb_build_object('origem', p_origem, 'resultado', por_ies)); end if;
    tudo := tudo || jsonb_build_object(i.id::text, por_ies);
  end loop;
  delete from public.automacoes_execucoes where inicio < now() - interval '90 days';
  return tudo;
end $$;

select privado.automacoes_padrao(id) from public.ies;

-- Tela: configuração e resumo da reputação.
create or replace function public.rpc_reputacao(p_ies bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare i public.ies;
begin
  perform privado.autorizar(p_ies, 'marketing.gerir');
  select * into i from public.ies where id = p_ies;
  return jsonb_build_object('avaliacao_link', i.avaliacao_link, 'avaliacao_canal', i.avaliacao_canal, 'avaliacao_texto', i.avaliacao_texto,
    'avaliacao_nota_alerta', i.avaliacao_nota_alerta, 'pode_gerir', privado.eh_master() or privado.tem_acesso_ies(p_ies, array['gestor']),
    'automacao_ativa', coalesce((select ativa from public.automacoes where ies_id = p_ies and codigo = 'reputacao'), false),
    'ultimos_90d', (select jsonb_build_object('respostas', count(*), 'convites', count(*) filter (where convite in ('na_fila','simulado')),
        'sem_link', count(*) filter (where convite = 'sem_link'), 'bloqueados', count(*) filter (where convite = 'bloqueado'),
        'alertas', count(*) filter (where caso_id is not null or tarefa_id is not null),
        'promotores', count(*) filter (where nps >= 9), 'neutros', count(*) filter (where nps between 7 and 8), 'detratores', count(*) filter (where nps <= 6))
      from public.reputacao_respostas where ies_id = p_ies and processado_em > now() - interval '90 days'),
    'alertas_abertos', (select coalesce(jsonb_agg(jsonb_build_object('oportunidade_id', x.oportunidade_id, 'nps', x.nps, 'em', x.processado_em,
        'tipo', case when x.caso_id is not null then 'caso' else 'tarefa' end) order by x.processado_em desc), '[]'::jsonb)
      from (select * from public.reputacao_respostas r where r.ies_id = p_ies and (
              exists (select 1 from public.casos c where c.id = r.caso_id and c.status in ('aberto','em_atendimento'))
           or exists (select 1 from public.tarefas t where t.id = r.tarefa_id and t.status = 'aberta')) order by r.processado_em desc limit 30) x));
end $$;

create or replace function public.rpc_configurar_reputacao(p_ies bigint, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform privado.autorizar(p_ies, 'marketing.aprovar');
  if p_dados ? 'avaliacao_link' and nullif(trim(p_dados->>'avaliacao_link'), '') is not null and (trim(p_dados->>'avaliacao_link') !~ '^https://\S{8,}$' or length(trim(p_dados->>'avaliacao_link')) > 300) then
    raise exception 'Link de avaliação deve começar com https://' using errcode = '22023'; end if;
  if p_dados ? 'avaliacao_texto' and (position('{{link_avaliacao}}' in p_dados->>'avaliacao_texto') = 0 or position('{{descadastro}}' in p_dados->>'avaliacao_texto') = 0) then
    raise exception 'O texto precisa ter {{link_avaliacao}} e {{descadastro}}' using errcode = '22023'; end if;
  begin
    update public.ies set
      avaliacao_link = case when p_dados ? 'avaliacao_link' then nullif(trim(p_dados->>'avaliacao_link'), '') else avaliacao_link end,
      avaliacao_canal = coalesce(p_dados->>'avaliacao_canal', avaliacao_canal),
      avaliacao_texto = coalesce(nullif(trim(p_dados->>'avaliacao_texto'), ''), avaliacao_texto),
      avaliacao_nota_alerta = coalesce((p_dados->>'avaliacao_nota_alerta')::int, avaliacao_nota_alerta)
     where id = p_ies;
  exception when check_violation then raise exception 'Confira canal (whatsapp ou email), texto (30 a 1000 caracteres) e nota de alerta (0 a 9)' using errcode = '22023';
  end;
  perform privado.auditar(p_ies, 'reputacao.configurar', 'ies', p_ies::text, p_dados - 'avaliacao_texto');
  return public.rpc_reputacao(p_ies);
end $$;

revoke execute on function privado.scripts_situacao(bigint), privado.ies_scripts_padrao(), privado.auto_reputacao(bigint), privado.automacoes_padrao(bigint),
  privado.executar_automacoes(bigint, text) from public, anon, authenticated;
revoke execute on all functions in schema public from public, anon;
grant execute on function public.rpc_reputacao(bigint), public.rpc_configurar_reputacao(bigint, jsonb) to authenticated;
select privado.conceder_publico();

commit;
