-- Matrícula 360° — migração 46 (atendimento WhatsApp nativo), PARTE B de 3: robô sem IA e API das Edge Functions.
-- Para o SQL Editor do projeto jbimijcvvekomovodfze. Requer a PARTE A da migração 46 já aplicada.
-- CONFIRA o projeto na URL antes de executar. Idempotente. Transação única. A última linha deve ser commit;
begin;
-- (continuação da migração 46)
-- ---------------------------------------------------------------- robô (máquina de estados, sem IA)
-- Encaminha a dúvida livre: o Coach classifica (sem responder sozinho) e a conversa vai para a fila com as sugestões prontas.
create or replace function privado.wa_duvida(p_conv bigint, p_texto text) returns void
language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas; r jsonb; cat text;
begin
  select * into cv from public.wa_conversas where id = p_conv;
  if cv.oportunidade_id is not null and length(coalesce(trim(p_texto), '')) between 2 and 2000 then
    begin
      r := privado.coach_nucleo(cv.oportunidade_id, p_texto, 'whatsapp', null, true, 'agente');
      cat := r->'categorias'->0->>'categoria';
      update public.wa_conversas set coach_sugestao_id = (r->>'sugestao_id')::bigint where id = p_conv;
    exception when others then r := null;
    end;
  end if;
  perform privado.wa_fila(p_conv, 'Dúvida' || coalesce(' (' || case cat when 'preco' then 'preço' when 'horario' then 'horário' when 'distancia' then 'distância'
      when 'documentacao' then 'documentação' when 'concorrencia' then 'concorrência' when 'familia' then 'família' when 'vou_pensar' then 'vai pensar'
      when 'ead_qualidade' then 'qualidade do EaD' else replace(cat, '_', ' ') end || ')', ''), case when cat in ('preco','financiamento','vou_pensar') then 1 else 0 end,
    'Obrigado! Encaminhei sua dúvida para a nossa equipe, que responde por aqui.');
end $$;

-- Não entendeu: tenta de novo uma vez; na segunda, passa para a equipe.
create or replace function privado.wa_nao_entendi(p_conv bigint) returns void
language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas; f int;
begin
  select * into cv from public.wa_conversas where id = p_conv;
  f := coalesce((cv.contexto->>'falhas')::int, 0) + 1;
  if f >= 2 then
    update public.wa_conversas set contexto = contexto - 'falhas' where id = p_conv;
    perform privado.wa_fila(p_conv, 'O robô não entendeu a mensagem', 0, null);
    return;
  end if;
  update public.wa_conversas set contexto = contexto || jsonb_build_object('falhas', f) where id = p_conv;
  if cv.passo = 'curso' then
    perform privado.wa_sair(p_conv, 'robo', 'texto', 'Não encontrei esse curso. Escolha na lista ou escreva "atendente".');
    perform privado.wa_listar_cursos(p_conv, cv.contexto->>'nivel', 0, null);
  elsif cv.passo = 'confirmar_link' then
    perform privado.wa_sair(p_conv, 'robo', 'botoes', 'Não entendi. Posso gerar seu link pessoal de inscrição?',
      '[{"id":"sim_link","titulo":"Sim, enviar o link"},{"id":"nao_link","titulo":"Agora não"}]'::jsonb);
  elsif cv.passo in ('menu','duvida') and cv.oportunidade_id is not null then
    perform privado.wa_sair(p_conv, 'robo', 'botoes', 'Não entendi. Escolha uma opção ou escreva sua dúvida:',
      '[{"id":"inscrever","titulo":"Quero me inscrever"},{"id":"duvida","titulo":"Tenho uma dúvida"},{"id":"equipe","titulo":"Falar com a equipe"}]'::jsonb);
  else
    perform privado.wa_perguntar_nivel(p_conv, 'Não entendi.');
  end if;
end $$;

-- Cursos cujo nome casa com o texto (nome contido no texto, ou texto de 4+ letras contido no nome).
create or replace function privado.wa_cursos_texto(p_ies bigint, p_txt text, p_nivel text) returns bigint[]
language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(c.id order by c.nome, c.turno), '{}') from public.cursos c
   where c.ies_id = p_ies and (p_nivel is null or c.nivel = p_nivel) and p_txt <> ''
     and (position(privado.normalizar(c.nome) in p_txt) > 0 or (length(p_txt) >= 4 and position(p_txt in privado.normalizar(c.nome)) > 0))
$$;

create or replace function privado.wa_escolher(p_conv bigint, p_ids bigint[], p_nivel text) returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  if cardinality(p_ids) = 1 then
    perform privado.wa_vincular(p_conv, p_ids[1]);
    perform privado.wa_apresentar_curso(p_conv);
    return true;
  elsif cardinality(p_ids) > 1 then
    perform privado.wa_listar_cursos(p_conv, p_nivel, 0, p_ids);
    return true;
  end if;
  return false;
end $$;

create or replace function privado.wa_robo(p_conv bigint, p_msg bigint) returns void
language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas; m public.wa_mensagens; txt text; opc text; optado boolean; motivo text; prio int := 0; v_curso bigint; v_link text;
  tem_pos boolean; v_nivel text; ids bigint[];
begin
  select * into cv from public.wa_conversas where id = p_conv;
  select * into m from public.wa_mensagens where id = p_msg;
  txt := privado.normalizar(m.texto);
  opc := m.opcoes->>'id';
  optado := cv.optout_em is not null or exists (select 1 from public.pessoas where id = cv.pessoa_id and optout_whatsapp);

  -- 1. descadastro pela conversa (vale em qualquer estado, inclusive com atendente)
  if opc is null and (txt ~ '^(sair|parar|pare|stop|cancelar|descadastrar|remover|chega)$'
                      or txt ~ '(nao quero (mais )?(receber|mensage)|para de (me )?mandar|parem de (me )?mandar|me (tira|remove|tirem) (da|dessa|desta) lista)') then
    if not optado then
      update public.pessoas set optout_whatsapp = true where id = cv.pessoa_id;
      update public.wa_conversas set optout_em = now(), estado = 'encerrada', encerrada_em = now(), passo = 'inicio', atendente_id = null, fila_desde = null,
             contexto = '{}'::jsonb, atualizado_em = now() where id = p_conv;
      perform privado.auditar(cv.ies_id, 'titular.optout', case when cv.oportunidade_id is null then 'wa_conversa' else 'oportunidade' end,
        coalesce(cv.oportunidade_id, cv.id)::text, jsonb_build_object('canais', jsonb_build_array('whatsapp'), 'por', 'candidato no WhatsApp'));
      perform privado.wa_sair(p_conv, 'robo', 'texto', 'Pronto: você não vai mais receber mensagens nossas por aqui. Se mudar de ideia, é só escrever.');
    end if;
    return;
  end if;

  -- 2. quem pediu para sair só volta com "Sim" explícito
  if optado then
    if cv.passo = 'optin' then
      if opc = 'optin_sim' or (opc is null and txt ~ '^(sim|s|quero|pode)\M') then
        update public.pessoas set optout_whatsapp = false where id = cv.pessoa_id;
        update public.wa_conversas set optout_em = null, estado = 'robo', passo = 'inicio', atualizado_em = now() where id = p_conv;
        perform privado.auditar(cv.ies_id, 'titular.optin', case when cv.oportunidade_id is null then 'wa_conversa' else 'oportunidade' end,
          coalesce(cv.oportunidade_id, cv.id)::text, jsonb_build_object('canal', 'whatsapp', 'por', 'candidato no WhatsApp'));
        perform privado.wa_saudar(p_conv);
      else
        update public.wa_conversas set estado = 'encerrada', encerrada_em = now(), passo = 'inicio', atualizado_em = now() where id = p_conv;
        perform privado.wa_sair(p_conv, 'robo', 'texto', 'Combinado: não enviaremos mensagens.');
      end if;
      return;
    end if;
    update public.wa_conversas set estado = 'robo', passo = 'optin', encerrada_em = null, atualizado_em = now() where id = p_conv;
    perform privado.wa_sair(p_conv, 'robo', 'botoes', 'Você pediu para não receber nossas mensagens por aqui. Quer voltar a conversar com a gente?',
      '[{"id":"optin_sim","titulo":"Sim, quero"},{"id":"optin_nao","titulo":"Não"}]'::jsonb);
    return;
  end if;

  -- 3. com a equipe: o robô fica mudo
  if cv.estado in ('fila','humano') then return; end if;

  -- 4. conversa encerrada: reabre
  if cv.estado = 'encerrada' then
    update public.wa_conversas set estado = 'robo', passo = 'inicio', encerrada_em = null, motivo = null, prioridade = 0, fila_desde = null, respondida_em = null,
           atendente_id = null, coach_sugestao_id = null, contexto = '{}'::jsonb, atualizado_em = now() where id = p_conv;
    select * into cv from public.wa_conversas where id = p_conv;
  end if;

  -- 5. arquivos: não guarda; áudio vai para a equipe
  if m.tipo = 'midia' then
    if m.midia = 'audio' then
      perform privado.wa_fila(p_conv, 'Áudio recebido', 0, 'Recebi seu áudio. Vou passar para alguém da equipe ouvir e te responder.');
      return;
    end if;
    if m.midia in ('imagem','documento') then
      perform privado.wa_sair(p_conv, 'robo', 'texto', 'Por segurança, fotos e documentos não são recebidos por aqui: eles entram só pelo portal de inscrição.');
    end if;
    if cv.passo = 'inicio' then perform privado.wa_saudar(p_conv); end if;
    return;
  end if;

  -- 6. transferências obrigatórias (especificação do agente, §3)
  if opc is null and txt <> '' then
    if txt ~ '\m(reclama|procon|advogad|processar|processo judicial|denunci)' then motivo := 'Reclamação ou tema jurídico'; prio := 2;
    elsif txt ~ '\m(menor de idade|sou menor|meu filho|minha filha|tenho 1[3-7] anos)' then motivo := 'Possível menor de idade'; prio := 1;
    elsif txt ~ '\m(colegio|ensino medio|ensino fundamental|curso tecnico|tecnico em)' then motivo := 'Colégio ou curso técnico';
    elsif txt ~ '\m(aproveitamento|dispensa de disciplina|transferencia|transferir|segunda graduacao)' then motivo := 'Aproveitamento ou transferência';
    elsif txt ~ '\m(atendente|humano|pessoa de verdade|falar com alguem|falar com uma pessoa|consultor|consultora|me liga|ligacao|telefonema)' then motivo := 'Pediu atendente';
    end if;
    if motivo is not null then
      if cv.passo = 'inicio' then
        perform privado.wa_sair(p_conv, 'robo', 'texto', 'Olá! Aqui é o atendimento digital da ' || (select nome from public.ies where id = cv.ies_id) || '.');
      end if;
      perform privado.wa_fila(p_conv, motivo, prio, null);
      return;
    end if;
  end if;
  if opc = 'equipe' then perform privado.wa_fila(p_conv, 'Pediu atendente', 0, null); return; end if;

  tem_pos := exists (select 1 from public.cursos where ies_id = cv.ies_id and nivel = 'pos');

  -- 7. passos
  if cv.passo = 'inicio' then
    perform privado.wa_saudar(p_conv);

  elsif cv.passo = 'nivel' then
    if opc in ('grad','pos','cursos') then
      perform privado.wa_listar_cursos(p_conv, case opc when 'grad' then 'graduacao' when 'pos' then 'pos' end, 0, null);
    elsif not privado.wa_escolher(p_conv, privado.wa_cursos_texto(cv.ies_id, txt, null), null) then
      if tem_pos and txt ~ '\m(pos|especializacao|mba)\M' then perform privado.wa_listar_cursos(p_conv, 'pos', 0, null);
      elsif txt ~ '\m(graduacao|faculdade|bacharelado|licenciatura|tecnologo|curso|cursos|vestibular|enem)' then
        perform privado.wa_listar_cursos(p_conv, case when tem_pos then 'graduacao' end, 0, null);
      else perform privado.wa_nao_entendi(p_conv);
      end if;
    end if;

  elsif cv.passo = 'curso' then
    v_nivel := cv.contexto->>'nivel';
    if opc ~ '^curso:\d+$' then
      v_curso := substr(opc, 7)::bigint;
      if exists (select 1 from public.cursos where id = v_curso and ies_id = cv.ies_id) then
        perform privado.wa_vincular(p_conv, v_curso);
        perform privado.wa_apresentar_curso(p_conv);
      else perform privado.wa_nao_entendi(p_conv);
      end if;
    elsif opc ~ '^mais:\d+$' then
      perform privado.wa_listar_cursos(p_conv, v_nivel, least(substr(opc, 6)::int, 1000), null);
    else
      ids := privado.wa_cursos_texto(cv.ies_id, txt, v_nivel);
      if cardinality(ids) = 0 then ids := privado.wa_cursos_texto(cv.ies_id, txt, null); end if;
      if not privado.wa_escolher(p_conv, ids, v_nivel) then perform privado.wa_nao_entendi(p_conv); end if;
    end if;

  elsif cv.passo = 'menu' then
    if opc = 'inscrever' or (opc is null and txt ~ '\m(inscrever|inscricao|matricular|quero me inscrever|quero fazer)') then
      if privado.wa_pode_link(p_conv) then
        update public.wa_conversas set passo = 'confirmar_link', atualizado_em = now() where id = p_conv;
        perform privado.wa_sair(p_conv, 'robo', 'botoes', 'Posso gerar seu link pessoal de inscrição? Ele leva às etapas de dados, documentos e confirmação.',
          '[{"id":"sim_link","titulo":"Sim, enviar o link"},{"id":"nao_link","titulo":"Agora não"}]'::jsonb);
      else
        perform privado.wa_fila(p_conv, 'Quer se inscrever', 1, 'Ótimo! Vou chamar alguém da nossa equipe para montar sua inscrição com você.');
      end if;
    elsif opc = 'duvida' then
      update public.wa_conversas set passo = 'duvida', atualizado_em = now() where id = p_conv;
      perform privado.wa_sair(p_conv, 'robo', 'texto', 'Pode escrever sua dúvida.');
    elsif opc is null and txt ~ '\m(outro curso|outros cursos|ver cursos|mudar de curso|trocar de curso)' then
      perform privado.wa_perguntar_nivel(p_conv);
    elsif opc is null and txt <> '' then
      perform privado.wa_duvida(p_conv, m.texto);
    else perform privado.wa_nao_entendi(p_conv);
    end if;

  elsif cv.passo = 'duvida' then
    if opc is null and txt <> '' then perform privado.wa_duvida(p_conv, m.texto); else perform privado.wa_nao_entendi(p_conv); end if;

  elsif cv.passo = 'confirmar_link' then
    if opc = 'sim_link' or (opc is null and txt ~ '^(sim|s|pode|quero|claro|ok)\M') then
      v_link := privado.wa_link_portal(p_conv);
      update public.wa_conversas set passo = 'menu', atualizado_em = now() where id = p_conv;
      if v_link is null then
        perform privado.wa_fila(p_conv, 'Link do portal: verificar proposta ou limite', 1, 'Vou pedir para alguém da equipe gerar o seu link.');
      else
        perform privado.wa_sair(p_conv, 'robo', 'texto', 'Este é o seu link pessoal de inscrição: ' || v_link
          || E'\nEle é só seu: não compartilhe. Documentos entram só pelo portal, nunca por aqui.');
      end if;
    elsif opc = 'nao_link' or (opc is null and txt ~ '^(nao|n|agora nao|depois)\M') then
      update public.wa_conversas set passo = 'menu', atualizado_em = now() where id = p_conv;
      perform privado.wa_sair(p_conv, 'robo', 'texto', 'Tudo bem! Quando quiser, é só escrever.');
    else perform privado.wa_nao_entendi(p_conv);
    end if;

  else
    perform privado.wa_saudar(p_conv);
  end if;
end $$;

-- Entrada normalizada (a Edge Function traduz o JSON da Meta para este formato):
-- {wa_id, nome, id_externo, tipo: texto|resposta|midia|outro, texto, opcao_id, midia}
create or replace function privado.wa_entrada(p_ies bigint, p_evento jsonb, p_simulada boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_wa text := regexp_replace(coalesce(p_evento->>'wa_id', ''), '\D', '', 'g'); v_tel text; v_ext text := nullif(left(p_evento->>'id_externo', 160), '');
  v_tipo text := coalesce(p_evento->>'tipo', 'texto'); v_txt text := nullif(left(p_evento->>'texto', 4096), ''); v_opc text := nullif(left(p_evento->>'opcao_id', 40), '');
  v_midia text := p_evento->>'midia'; v_nome text := nullif(left(regexp_replace(trim(coalesce(p_evento->>'nome', '')), '[[:cntrl:]]', '', 'g'), 80), '');
  v_conv bigint; v_msg bigint; cv public.wa_conversas; p public.pessoas;
begin
  if v_wa !~ '^\d{10,15}$' then raise exception 'wa_id inválido' using errcode = '22023'; end if;
  v_tel := privado.wa_tel(v_wa);
  if v_tel !~ '^\d{10,13}$' then raise exception 'Telefone inválido' using errcode = '22023'; end if;
  if v_ext is not null and exists (select 1 from public.wa_mensagens where ies_id = p_ies and id_externo = v_ext) then
    return jsonb_build_object('duplicada', true, 'conversa_id', (select conversa_id from public.wa_mensagens where ies_id = p_ies and id_externo = v_ext));
  end if;
  if v_tipo not in ('texto','resposta','midia','outro') then v_tipo := 'outro'; end if;
  if v_tipo = 'resposta' and v_opc is null then v_tipo := 'texto'; end if;
  if v_tipo = 'midia' and (v_midia is null or v_midia not in ('imagem','documento','audio','video','figurinha','localizacao','contato')) then v_midia := 'outro'; end if;
  if v_tipo <> 'midia' then v_midia := null; end if;
  insert into public.wa_conversas(ies_id, wa_id, telefone, nome_perfil, simulada) values (p_ies, v_wa, v_tel, v_nome, p_simulada)
  on conflict (ies_id, wa_id) do update set nome_perfil = coalesce(excluded.nome_perfil, public.wa_conversas.nome_perfil), simulada = excluded.simulada
  returning id into v_conv;
  select * into cv from public.wa_conversas where id = v_conv for update;
  -- reconhece quem já está no cadastro (mesmo telefone) e a oportunidade mais recente em aberto
  if cv.pessoa_id is null then
    select * into p from public.pessoas where ies_id = p_ies and anonimizada_em is null and telefone is not null
       and (telefone = v_tel or (left(telefone, 2) = left(v_tel, 2) and right(telefone, 8) = right(v_tel, 8)))
     order by (telefone = v_tel) desc, id limit 1;
    if p.id is not null then
      update public.wa_conversas set pessoa_id = p.id,
             oportunidade_id = coalesce(oportunidade_id, (select o.id from public.oportunidades o where o.pessoa_id = p.id and o.etapa not in ('perdido','cancelado') order by o.id desc limit 1))
       where id = v_conv;
    end if;
  end if;
  insert into public.wa_mensagens(ies_id, conversa_id, direcao, autor, tipo, texto, opcoes, midia, id_externo, status)
  values (p_ies, v_conv, 'entrada', 'candidato', v_tipo, case when v_tipo = 'midia' then null else v_txt end,
          case when v_opc is not null then jsonb_build_object('id', v_opc) end, v_midia, v_ext, 'recebida')
  returning id into v_msg;
  update public.wa_conversas set ultima_entrada_em = now(), janela_ate = now() + interval '24 hours', atualizado_em = now() where id = v_conv;
  perform privado.wa_robo(v_conv, v_msg);
  if random() < 0.01 then delete from public.wa_mensagens where ies_id = p_ies and em < now() - interval '180 days'; end if;
  return jsonb_build_object('duplicada', false, 'conversa_id', v_conv, 'mensagem_id', v_msg);
end $$;

-- ---------------------------------------------------------------- API do canal (escopo "whatsapp", Edge Functions)
create or replace function privado.wa_api(p_chave text, p_operacao text) returns public.wa_config
language plpgsql security definer set search_path = '' as $$
declare v_ies bigint := privado.api_ies(p_chave, 'whatsapp', p_operacao); cfg public.wa_config;
begin
  select * into cfg from public.wa_config where ies_id = v_ies;
  if not found or not cfg.ativo then perform privado.erro_http(503, '57014', 'Atendimento WhatsApp desligado pela instituição'); end if;
  return cfg;
end $$;

-- Reserva as mensagens de saída (todas as pendentes da conversa, ou um lote geral) e devolve o que a Edge Function deve enviar.
create or replace function privado.wa_reservar(p_ies bigint, p_conv bigint, p_limite int) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare m record; itens jsonb := '[]'::jsonb;
begin
  for m in select x.id, x.tipo, x.texto, x.opcoes, c.wa_id, c.janela_ate from public.wa_mensagens x join public.wa_conversas c on c.id = x.conversa_id
            where x.id in (select y.id from public.wa_mensagens y where y.ies_id = p_ies and y.direcao = 'saida' and (p_conv is null or y.conversa_id = p_conv)
                             and (y.status = 'pendente' or (y.status = 'reservada' and y.reservada_em < now() - interval '2 minutes' and y.tentativas < 3))
                           order by y.id limit least(greatest(coalesce(p_limite, 50), 1), 200) for update skip locked)
            order by x.id loop
    if m.janela_ate is null or m.janela_ate < now() then
      update public.wa_mensagens set status = 'falhou', erro = 'Janela de 24 horas fechada: só mensagem-modelo aprovada' where id = m.id;
      continue;
    end if;
    update public.wa_mensagens set status = 'reservada', reservada_em = now(), tentativas = tentativas + 1 where id = m.id;
    itens := itens || jsonb_build_array(jsonb_build_object('id', m.id, 'para', m.wa_id, 'tipo', m.tipo, 'texto', m.texto, 'opcoes', m.opcoes));
  end loop;
  return itens;
end $$;

create or replace function public.rpc_api_wa_receber(p_chave text, p_evento jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cfg public.wa_config := privado.wa_api(p_chave, 'wa_receber'); r jsonb;
begin
  if p_evento is null or jsonb_typeof(p_evento) <> 'object' then raise exception 'Evento inválido' using errcode = '22023'; end if;
  if coalesce(p_evento->>'phone_number_id', '') <> cfg.phone_number_id then perform privado.erro_http(404, 'P0002', 'Número não configurado nesta instituição'); end if;
  r := privado.wa_entrada(cfg.ies_id, p_evento, false);
  return r || jsonb_build_object('saida', privado.wa_reservar(cfg.ies_id, (r->>'conversa_id')::bigint, 50));
end $$;

create or replace function public.rpc_api_wa_saida(p_chave text, p_limite int default 50)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cfg public.wa_config := privado.wa_api(p_chave, 'wa_saida'); itens jsonb;
begin
  itens := privado.wa_reservar(cfg.ies_id, null, p_limite);
  return jsonb_build_object('itens', itens, 'quantidade', jsonb_array_length(itens));
end $$;

-- Resultado do envio ({id, status: enviada|falhou, id_externo, erro}) e status da Meta ({id_externo, status: entregue|lida|falhou, erro}).
create or replace function public.rpc_api_wa_status(p_chave text, p_itens jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cfg public.wa_config := privado.wa_api(p_chave, 'wa_status'); x jsonb; m public.wa_mensagens; ok int := 0; ign int := 0; v text;
begin
  if p_itens is null or jsonb_typeof(p_itens) <> 'array' or jsonb_array_length(p_itens) > 500 then raise exception 'Itens: lista com até 500' using errcode = '22023'; end if;
  for x in select * from jsonb_array_elements(p_itens) loop
    m := null;
    if x ? 'id' then select * into m from public.wa_mensagens where id = (x->>'id')::bigint and ies_id = cfg.ies_id and direcao = 'saida' for update;
    elsif x ? 'id_externo' then select * into m from public.wa_mensagens where ies_id = cfg.ies_id and id_externo = left(x->>'id_externo', 160) and direcao = 'saida' for update;
    end if;
    if m.id is null then ign := ign + 1; continue; end if;
    v := x->>'status';
    if v = 'enviada' and m.status = 'reservada' and nullif(x->>'id_externo', '') is not null then
      update public.wa_mensagens set status = 'enviada', enviada_em = now(), id_externo = left(x->>'id_externo', 160), erro = null where id = m.id;
    elsif v = 'falhou' and m.status = 'reservada' then
      update public.wa_mensagens set status = case when m.tentativas >= 3 then 'falhou' else 'pendente' end, erro = left(coalesce(x->>'erro', 'falha sem detalhe'), 300) where id = m.id;
    elsif v = 'falhou' and m.status in ('enviada','entregue') then
      update public.wa_mensagens set status = 'falhou', erro = left(coalesce(x->>'erro', 'falha informada pela Meta'), 300) where id = m.id;
    elsif v = 'entregue' and m.status = 'enviada' then update public.wa_mensagens set status = 'entregue' where id = m.id;
    elsif v = 'lida' and m.status in ('enviada','entregue') then update public.wa_mensagens set status = 'lida' where id = m.id;
    else ign := ign + 1; continue;
    end if;
    ok := ok + 1;
  end loop;
  return jsonb_build_object('registrados', ok, 'ignorados', ign);
end $$;

-- permissões desta parte
do $$ declare f record; begin
  for f in select p.oid::regprocedure a from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'privado' and p.proname = any (array['wa_duvida', 'wa_nao_entendi', 'wa_cursos_texto', 'wa_escolher', 'wa_robo', 'wa_entrada', 'wa_api', 'wa_reservar']) loop
    execute format('revoke execute on function %s from public, anon', f.a);
  end loop;
end $$;
revoke execute on all functions in schema public from public, anon;
do $$ declare f record; begin
  for f in select p.oid::regprocedure a from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname = any (array['']) loop
    execute format('grant execute on function %s to authenticated', f.a);
  end loop;
end $$;
select privado.conceder_publico();

commit;
