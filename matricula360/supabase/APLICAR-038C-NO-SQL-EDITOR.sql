-- Matrícula 360° — migração 38, PARTE C de 3.
-- Para o SQL Editor do projeto jbimijcvvekomovodfze. Requer a PARTE B da migração 38 já aplicada.
-- CONFIRA o projeto na URL antes de executar. Idempotente. Transação única. A última linha deve ser commit;
begin;
-- (continuação da migração 38)
-- ---------------------------------------------------------------- API de envio (escopo "envio")
create or replace function privado.na_janela(p_ies bigint) returns boolean
language sql stable security definer set search_path = '' as $$
  select extract(dow from (now() at time zone 'America/Sao_Paulo'))::text in (select jsonb_array_elements_text(i.janela_envio->'dias'))
     and to_char(now() at time zone 'America/Sao_Paulo', 'HH24:MI') >= i.janela_envio->>'inicio'
     and to_char(now() at time zone 'America/Sao_Paulo', 'HH24:MI') < i.janela_envio->>'fim'
    from public.ies i where i.id = p_ies
$$;

-- Retira um lote da caixa de saída: devolve destino real, assunto, texto e o link de descadastro de cada mensagem.
create or replace function public.rpc_api_saida(p_chave text, p_canal text default null, p_limite int default 50)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ies bigint := privado.api_ies(p_chave, 'envio', 'saida'); m record; bloq text; t text; itens jsonb := '[]'::jsonb; p public.pessoas;
begin
  if (select envio_modo from public.ies where id = v_ies) <> 'integrador' then
    return jsonb_build_object('itens', itens, 'motivo', 'Instituição em modo simulação: nada a enviar');
  end if;
  if not privado.na_janela(v_ies) then return jsonb_build_object('itens', itens, 'motivo', 'Fora da janela de envio da instituição'); end if;
  for m in select * from public.mensagens where id in (
             select id from public.mensagens where ies_id = v_ies and (p_canal is null or canal = p_canal)
                and (status = 'pendente' or (status = 'reservada' and reservada_em < now() - interval '30 minutes' and tentativas < 3))
              order by id limit least(greatest(coalesce(p_limite, 50), 1), 200) for update skip locked) order by id loop
    bloq := privado.bloqueio_canal(m.oportunidade_id, m.canal);
    if bloq is not null then
      update public.mensagens set status = 'bloqueada', motivo = bloq where id = m.id;
      continue;
    end if;
    select pp.* into p from public.pessoas pp join public.oportunidades o on o.pessoa_id = pp.id where o.id = m.oportunidade_id;
    t := privado.novo_token();
    insert into public.tokens_descadastro(token_hash, pessoa_id, ies_id, canal, mensagem_id) values (privado.hash_token(t), p.id, v_ies, m.canal, m.id);
    update public.mensagens set status = 'reservada', reservada_em = now(), tentativas = tentativas + 1 where id = m.id;
    itens := itens || jsonb_build_array(jsonb_build_object('id', m.id, 'canal', m.canal, 'origem', m.origem,
      'para', case when m.canal = 'email' then p.email else case when length(p.telefone) in (10, 11) then '55' || p.telefone else p.telefone end end,
      'nome', split_part(p.nome, ' ', 1), 'assunto', m.assunto, 'corpo', replace(m.corpo, '{{descadastro}}', '/descadastro#' || t),
      'caminho_descadastro', '/descadastro#' || t));
  end loop;
  return jsonb_build_object('itens', itens, 'quantidade', jsonb_array_length(itens));
end $$;

-- Resultado do envio e eventos do provedor: enviada, falhou, devolvida (contato inválido), entregue, aberta, clicada, descadastro.
create or replace function public.rpc_api_saida_resultado(p_chave text, p_itens jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ies bigint := privado.api_ies(p_chave, 'envio', 'saida_resultado'); x jsonb; m public.mensagens; ok int := 0; ign int := 0; v text;
begin
  if p_itens is null or jsonb_typeof(p_itens) <> 'array' or jsonb_array_length(p_itens) > 500 then raise exception 'Itens: lista com até 500' using errcode = '22023'; end if;
  for x in select * from jsonb_array_elements(p_itens) loop
    select * into m from public.mensagens where id = (x->>'id')::bigint and ies_id = v_ies for update;
    if not found then ign := ign + 1; continue; end if;
    v := coalesce(x->>'status', x->>'evento');
    if v = 'enviada' and m.status = 'reservada' then
      update public.mensagens set status = 'enviada', enviada_em = now(), id_externo = left(x->>'id_externo', 120), erro = null where id = m.id;
    elsif v = 'falhou' and m.status = 'reservada' then
      update public.mensagens set status = case when m.tentativas >= 3 then 'falhou' else 'pendente' end, erro = left(coalesce(x->>'erro', 'falha sem detalhe'), 300) where id = m.id;
    elsif v = 'devolvida' then
      update public.mensagens set status = 'devolvida', erro = left(x->>'erro', 300) where id = m.id;
      update public.pessoas set email_invalido_em = case when m.canal = 'email' then now() else email_invalido_em end,
                                whatsapp_invalido_em = case when m.canal = 'whatsapp' then now() else whatsapp_invalido_em end
       where id = (select pessoa_id from public.oportunidades where id = m.oportunidade_id);
      insert into public.mensagens_eventos(mensagem_id, tipo) values (m.id, 'devolvida');
    elsif v in ('entregue','aberta','clicada') then
      insert into public.mensagens_eventos(mensagem_id, tipo) values (m.id, v);
    elsif v = 'descadastro' then
      insert into public.mensagens_eventos(mensagem_id, tipo) values (m.id, 'descadastro');
      update public.pessoas set optout_email = optout_email or m.canal = 'email', optout_whatsapp = optout_whatsapp or m.canal = 'whatsapp'
       where id = (select pessoa_id from public.oportunidades where id = m.oportunidade_id);
      perform privado.auditar(v_ies, 'titular.optout', 'oportunidade', m.oportunidade_id::text, jsonb_build_object('canais', jsonb_build_array(m.canal), 'por', 'provedor'));
    else ign := ign + 1; continue;
    end if;
    ok := ok + 1;
  end loop;
  return jsonb_build_object('registrados', ok, 'ignorados', ign);
end $$;

-- ---------------------------------------------------------------- descadastro por link
create or replace function public.rpc_publico_descadastro(p_token text, p_confirmar boolean default false, p_todos boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare k public.tokens_descadastro; p public.pessoas;
begin
  if p_token is null or length(p_token) <> 64 then perform privado.erro_http(404, 'P0002', 'Link inválido ou expirado'); end if;
  select * into k from public.tokens_descadastro where token_hash = privado.hash_token(p_token) for update;
  if not found or k.criado_em < now() - interval '180 days' then perform privado.erro_http(404, 'P0002', 'Link inválido ou expirado'); end if;
  select * into p from public.pessoas where id = k.pessoa_id;
  if p_confirmar then
    update public.pessoas set optout_email = optout_email or k.canal = 'email' or p_todos, optout_whatsapp = optout_whatsapp or k.canal = 'whatsapp' or p_todos,
      optout_telefone = optout_telefone or p_todos where id = p.id returning * into p;
    update public.tokens_descadastro set usado_em = coalesce(usado_em, now()) where token_hash = k.token_hash;
    perform privado.auditar(k.ies_id, 'descadastro.link', 'pessoa', p.id::text, jsonb_build_object('canal', k.canal, 'todos', p_todos));
  end if;
  return jsonb_build_object('instituicao', (select nome from public.ies where id = k.ies_id), 'canal', k.canal,
    'destino', case when k.canal = 'email' then privado.mascarar_email(p.email) else privado.mascarar_tel(p.telefone) end,
    'descadastrado', case when k.canal = 'email' then p.optout_email else p.optout_whatsapp end,
    'todos', p.optout_email and p.optout_whatsapp and p.optout_telefone);
end $$;

-- ---------------------------------------------------------------- conversões para anúncios (escopo "conversoes")
create or replace function public.rpc_api_conversoes(p_chave text, p_desde timestamptz)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ies bigint := privado.api_ies(p_chave, 'conversoes', 'conversoes');
begin
  if not (select compartilhar_conversoes from public.ies where id = v_ies) then
    perform privado.erro_http(403, '42501', 'Compartilhamento de conversões desligado pela instituição'); end if;
  if p_desde is null or p_desde < now() - interval '90 days' then raise exception 'Informe "desde" dos últimos 90 dias' using errcode = '22023'; end if;
  return jsonb_build_object('ate', now(), 'conversoes', (select coalesce(jsonb_agg(jsonb_build_object('evento', e.evento, 'em', e.em, 'oportunidade_id', o.id,
      'valor_centavos', c.mensalidade_centavos, 'gclid', o.origem_lead->>'gclid', 'fbclid', o.origem_lead->>'fbclid',
      'utm_source', o.origem_lead->>'utm_source', 'utm_campaign', o.origem_lead->>'utm_campaign',
      'email_sha256', case when p.email is not null then encode(sha256(convert_to(lower(trim(p.email)), 'UTF8')), 'hex') end,
      'telefone_sha256', case when p.telefone is not null then encode(sha256(convert_to('55' || p.telefone, 'UTF8')), 'hex') end) order by e.em), '[]'::jsonb)
    from (select a.em, a.entidade_id::bigint op, case when a.acao = 'oportunidade.criar' then 'lead'
                 when a.acao = 'oportunidade.confirmar' then 'matricula' else 'pre_matricula' end evento
            from public.auditoria a where a.ies_id = v_ies and a.em > p_desde and a.entidade = 'oportunidade' and a.entidade_id ~ '^\d+$'
             and (a.acao in ('oportunidade.criar','oportunidade.confirmar') or (a.acao = 'oportunidade.etapa' and a.dados->>'para' = 'pre_matricula'))
           order by a.em limit 5000) e
    join public.oportunidades o on o.id = e.op join public.pessoas p on p.id = o.pessoa_id join public.cursos c on c.id = o.curso_id
   where p.base_legal = 'consentimento' and p.anonimizada_em is null));
end $$;

-- ---------------------------------------------------------------- importação da base do RD Station
-- Linhas: {nome, email, telefone, curso, coorte, origem, campanha, consentimento, consentimento_em, optout_email, optout_whatsapp}.
-- Opções: {curso_id (padrão), coorte (padrão), forma_ingresso, base_sem_consentimento: null | 'legitimo_interesse', justificativa}.
create or replace function public.rpc_importar_leads(p_ies bigint, p_linhas jsonb, p_opcoes jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare x jsonb; n int := 0; criados int := 0; existentes int := 0; ignorados int := 0; erros jsonb := '[]'::jsonb;
  v_nome text; v_email text; v_tel text; v_curso bigint; v_coorte text; v_cons boolean; v_base text; v_pessoa public.pessoas; v_op bigint;
  sim constant text[] := array['sim','s','true','1','x','yes','verdadeiro'];
  v_forma text := coalesce(nullif(p_opcoes->>'forma_ingresso', ''), 'vestibular'); v_sem text := nullif(p_opcoes->>'base_sem_consentimento', '');
begin
  perform privado.autorizar(p_ies, 'marketing.aprovar');
  if p_linhas is null or jsonb_typeof(p_linhas) <> 'array' or jsonb_array_length(p_linhas) > 2000 then raise exception 'Envie até 2000 linhas por vez' using errcode = '22023'; end if;
  if v_sem is not null and (v_sem <> 'legitimo_interesse' or length(coalesce(trim(p_opcoes->>'justificativa'), '')) < 20) then
    raise exception 'Para importar sem consentimento: base legítimo interesse e justificativa (mínimo 20 caracteres)' using errcode = '22023'; end if;
  for x in select * from jsonb_array_elements(p_linhas) loop
    n := n + 1;
    v_nome := trim(coalesce(x->>'nome', ''));
    v_email := nullif(lower(trim(x->>'email')), '');
    v_tel := nullif(regexp_replace(coalesce(x->>'telefone', ''), '\D', '', 'g'), '');
    if v_tel is not null and length(v_tel) in (12, 13) and v_tel like '55%' then v_tel := substr(v_tel, 3); end if;
    v_cons := lower(trim(coalesce(x->>'consentimento', ''))) = any (sim);
    v_coorte := coalesce(nullif(x->>'coorte', ''), p_opcoes->>'coorte');
    v_curso := coalesce((select c.id from public.cursos c where c.ies_id = p_ies and nullif(trim(x->>'curso'), '') is not null
                          and lower(c.nome) = lower(trim(x->>'curso')) order by c.id limit 1), nullif(p_opcoes->>'curso_id', '')::bigint);
    if length(v_nome) < 3 then erros := erros || jsonb_build_object('linha', n, 'motivo', 'nome ausente'); ignorados := ignorados + 1; continue; end if;
    if v_email is not null and v_email !~ '^[^\s@]+@[^\s@]+\.[^\s@]+$' then v_email := null; end if;
    if v_tel is not null and length(v_tel) not between 10 and 11 then v_tel := null; end if;
    if v_email is null and v_tel is null then erros := erros || jsonb_build_object('linha', n, 'motivo', 'sem e-mail ou telefone válido'); ignorados := ignorados + 1; continue; end if;
    if v_curso is null or not exists (select 1 from public.cursos where id = v_curso and ies_id = p_ies) then
      erros := erros || jsonb_build_object('linha', n, 'motivo', 'curso não encontrado'); ignorados := ignorados + 1; continue; end if;
    if v_coorte is null or v_coorte !~ '^\d{4}\.[12]$' then erros := erros || jsonb_build_object('linha', n, 'motivo', 'coorte inválida'); ignorados := ignorados + 1; continue; end if;
    v_base := case when v_cons then 'consentimento' else v_sem end;
    if v_base is null then erros := erros || jsonb_build_object('linha', n, 'motivo', 'sem consentimento registrado'); ignorados := ignorados + 1; continue; end if;
    select * into v_pessoa from public.pessoas where ies_id = p_ies and ((v_email is not null and email = v_email) or (v_tel is not null and telefone = v_tel)) limit 1;
    if found then
      if v_pessoa.anonimizada_em is not null then ignorados := ignorados + 1; continue; end if;
      update public.pessoas set optout_email = optout_email or lower(coalesce(x->>'optout_email', '')) = any (sim),
                                optout_whatsapp = optout_whatsapp or lower(coalesce(x->>'optout_whatsapp', '')) = any (sim) where id = v_pessoa.id;
    else
      insert into public.pessoas(ies_id, nome, email, telefone, base_legal, origem, optout_email, optout_whatsapp, consentimento_em)
      values (p_ies, left(v_nome, 120), v_email, v_tel, v_base, 'importação RD Station',
              lower(coalesce(x->>'optout_email', '')) = any (sim), lower(coalesce(x->>'optout_whatsapp', '')) = any (sim),
              case when v_cons then coalesce(nullif(x->>'consentimento_em', '')::timestamptz, now()) end)
      returning * into v_pessoa;
    end if;
    if exists (select 1 from public.oportunidades where pessoa_id = v_pessoa.id and curso_id = v_curso and coorte = v_coorte) then existentes := existentes + 1; continue; end if;
    insert into public.oportunidades(ies_id, curso_id, pessoa_id, forma_ingresso, coorte, responsavel_id, origem_lead)
    values (p_ies, v_curso, v_pessoa.id, v_forma, v_coorte, privado.distribuir(p_ies, v_curso),
            privado.origem_lead(jsonb_build_object('canal', coalesce(nullif(x->>'origem', ''), 'rd_station'), 'campanha', x->>'campanha', 'utm_campaign', x->>'utm_campaign')) || '{"importado": "rd_station"}'::jsonb)
    returning id into v_op;
    criados := criados + 1;
  end loop;
  perform privado.auditar(p_ies, 'importacao.leads', 'ies', p_ies::text, jsonb_build_object('linhas', n, 'criados', criados, 'existentes', existentes,
    'ignorados', ignorados, 'base_sem_consentimento', v_sem, 'justificativa', left(p_opcoes->>'justificativa', 300)));
  return jsonb_build_object('linhas', n, 'criados', criados, 'existentes', existentes, 'ignorados', ignorados, 'erros', (select coalesce(jsonb_agg(e), '[]'::jsonb) from (select e from jsonb_array_elements(erros) e limit 100) z));
end $$;

-- ---------------------------------------------------------------- relatório de marketing
create or replace function public.rpc_marketing(p_ies bigint, p_desde date, p_ate date)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform privado.autorizar(p_ies, 'marketing.gerir');
  if p_desde is null or p_ate is null or p_ate < p_desde or p_ate - p_desde > 400 then raise exception 'Período inválido (até 400 dias)' using errcode = '22023'; end if;
  return jsonb_build_object('desde', p_desde, 'ate', p_ate,
    'paginas', (select coalesce(jsonb_agg(x order by (x->>'visitas')::int desc), '[]'::jsonb) from (
      select jsonb_build_object('slug', g.slug, 'titulo', g.titulo,
        'visitas', (select coalesce(sum(v.visitas), 0) from public.visitas_pagina v where v.pagina_id = g.id and v.dia between p_desde and p_ate),
        'leads', (select count(*) from public.oportunidades o where o.ies_id = p_ies and o.origem_lead->>'pagina' = g.slug and o.criado_em::date between p_desde and p_ate)) x
      from public.paginas_captacao g where g.ies_id = p_ies) z),
    'origens', (select coalesce(jsonb_agg(jsonb_build_object('canal', canal, 'leads', leads, 'pre_matriculas', pre, 'efetivadas', efet) order by leads desc), '[]'::jsonb) from (
      select coalesce(o.origem_lead->>'canal', 'sem origem') canal, count(*) leads,
             count(*) filter (where o.etapa in ('pre_matricula','matricula_comercial','confirmado')) pre, count(*) filter (where o.etapa = 'confirmado') efet
        from public.oportunidades o where o.ies_id = p_ies and o.criado_em::date between p_desde and p_ate group by 1) y),
    'campanhas', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'nome', c.nome, 'codigo', c.codigo, 'canal', c.canal, 'leads', w.leads, 'efetivadas', w.efet,
        'custo_centavos', w.custo, 'custo_por_lead', case when w.leads > 0 then round(w.custo::numeric / w.leads) end,
        'custo_por_matricula', case when w.efet > 0 then round(w.custo::numeric / w.efet) end) order by w.leads desc), '[]'::jsonb)
      from public.campanhas c cross join lateral (select
          (select count(*) from public.oportunidades o where o.campanha_id = c.id and o.criado_em::date between p_desde and p_ate) leads,
          (select count(*) from public.oportunidades o where o.campanha_id = c.id and o.etapa = 'confirmado' and o.criado_em::date between p_desde and p_ate) efet,
          (select coalesce(sum(k.valor_centavos), 0) from public.custos_campanha k where k.campanha_id = c.id and k.estornado_em is null and k.data between p_desde and p_ate) custo) w
      where c.ies_id = p_ies and (w.leads > 0 or w.custo > 0)),
    'envios', (select coalesce(jsonb_object_agg(canal || ':' || status, n), '{}'::jsonb) from (select canal, status, count(*) n from public.mensagens
                 where ies_id = p_ies and criado_em::date between p_desde and p_ate group by 1, 2) e),
    'eventos', (select coalesce(jsonb_object_agg(tipo, n), '{}'::jsonb) from (select ev.tipo, count(*) n from public.mensagens_eventos ev join public.mensagens m on m.id = ev.mensagem_id
                 where m.ies_id = p_ies and ev.em::date between p_desde and p_ate group by 1) f),
    'descadastros', (select count(*) from public.auditoria where ies_id = p_ies and acao in ('titular.optout','portal.optout','descadastro.link') and em::date between p_desde and p_ate));
end $$;

-- ---------------------------------------------------------------- inscrição pública grava a origem (UTM, gclid, fbclid, página)
create or replace function public.rpc_publico_inscrever(p_slug text, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare f public.formularios; v_origem text := privado.origem_hash(); v_email text := nullif(lower(trim(p_dados->>'email')), '');
  v_tel text := nullif(regexp_replace(coalesce(p_dados->>'telefone', ''), '\D', '', 'g'), ''); v_curso bigint := nullif(p_dados->>'curso_id', '')::bigint;
  v_nome text := trim(coalesce(p_dados->>'nome', '')); v_pessoa public.pessoas; v_op public.oportunidades; v_resp uuid; v_canal text; v_sla int;
  v_ehash text; v_token text; v_ol jsonb := privado.origem_lead(coalesce(p_dados->'origem', '{}'::jsonb)); neutra constant jsonb := jsonb_build_object('status', 'recebida', 'mensagem', 'Inscrição recebida. A equipe da instituição entrará em contato.');
begin
  select * into f from public.formularios where slug = lower(p_slug) and ativo;
  if not found or not exists (select 1 from public.ies where id = f.ies_id and status = 'ativa') then perform privado.erro_http(404, 'P0002', 'Formulário não encontrado'); end if;
  v_ehash := case when v_email is null then null else encode(sha256(convert_to(v_email, 'UTF8')), 'hex') end;
  -- campo-isca preenchido: robô. Resposta neutra, nada é criado.
  if coalesce(p_dados->>'site', '') <> '' then
    insert into public.inscricoes_publicas(formulario_id, ies_id, origem_hash, resultado) values (f.id, f.ies_id, v_origem, 'isca');
    return neutra;
  end if;
  if coalesce((p_dados->>'tempo_ms')::bigint, 0) < 3000 then
    insert into public.inscricoes_publicas(formulario_id, ies_id, origem_hash, resultado) values (f.id, f.ies_id, v_origem, 'rapida');
    raise exception 'Preenchimento muito rápido. Revise os dados e envie novamente.' using errcode = '22023';
  end if;
  if (select count(*) from public.inscricoes_publicas where origem_hash = v_origem and criado_em > now() - interval '10 minutes') >= 5
     or (select count(*) from public.inscricoes_publicas where formulario_id = f.id and criado_em > now() - interval '1 hour') >= 300
     or (v_ehash is not null and (select count(*) from public.inscricoes_publicas where email_hash = v_ehash and criado_em > now() - interval '1 day') >= 3) then
    insert into public.inscricoes_publicas(formulario_id, ies_id, origem_hash, email_hash, resultado) values (f.id, f.ies_id, v_origem, v_ehash, 'limite');
    perform privado.erro_http(429, '54000', 'Muitas tentativas. Aguarde alguns minutos.');
  end if;
  if coalesce((p_dados->>'aceite')::boolean, false) is not true or coalesce((p_dados->>'versao_consentimento')::int, -1) <> f.versao_consentimento then
    raise exception 'É preciso aceitar o termo de consentimento vigente' using errcode = '22023';
  end if;
  if length(v_nome) not between 3 and 120 then raise exception 'Informe seu nome completo' using errcode = '22023'; end if;
  if v_email is null or v_email !~ '^[^\s@]+@[^\s@]+\.[^\s@]+$' then raise exception 'Informe um e-mail válido' using errcode = '22023'; end if;
  if v_tel is not null and length(v_tel) not between 10 and 13 then raise exception 'Telefone inválido' using errcode = '22023'; end if;
  if v_curso is null or not (v_curso = any (f.cursos)) then raise exception 'Escolha um dos cursos do formulário' using errcode = '22023'; end if;

  select * into v_pessoa from public.pessoas where ies_id = f.ies_id and ((email is not null and email = v_email) or (v_tel is not null and telefone = v_tel)) limit 1 for update;
  if found then
    -- Pessoa já cadastrada: registra novo consentimento só se ela não tiver opt-out; não emite link (evita acesso por terceiros).
    update public.pessoas set consentimento_versao = f.versao_consentimento, consentimento_em = now(), consentimento_hash = encode(sha256(convert_to(f.texto_consentimento, 'UTF8')), 'hex')
     where id = v_pessoa.id and anonimizada_em is null;
    select * into v_op from public.oportunidades where pessoa_id = v_pessoa.id and curso_id = v_curso and coorte = f.coorte;
    if found then
      insert into public.inscricoes_publicas(formulario_id, ies_id, origem_hash, email_hash, resultado, oportunidade_id) values (f.id, f.ies_id, v_origem, v_ehash, 'duplicada', v_op.id);
      perform privado.inscrever_em_evento(f.evento_id, v_pessoa.id, v_op.id);
      return neutra;
    end if;
  else
    insert into public.pessoas(ies_id, nome, email, telefone, base_legal, origem, consentimento_versao, consentimento_em, consentimento_hash)
    values (f.ies_id, v_nome, v_email, v_tel, 'consentimento', 'formulário: ' || f.titulo, f.versao_consentimento, now(),
            encode(sha256(convert_to(f.texto_consentimento, 'UTF8')), 'hex')) returning * into v_pessoa;
    v_token := privado.emitir_acesso(v_pessoa.id, null);
  end if;
  v_resp := privado.distribuir(f.ies_id, v_curso);
  insert into public.oportunidades(ies_id, curso_id, pessoa_id, forma_ingresso, coorte, responsavel_id, campanha_id, origem_lead)
  values (f.ies_id, v_curso, v_pessoa.id, f.forma_ingresso, f.coorte, v_resp, f.campanha_id, v_ol) returning * into v_op;
  v_canal := case when not v_pessoa.optout_whatsapp and v_pessoa.telefone is not null then 'whatsapp'
                  when not v_pessoa.optout_email and v_pessoa.email is not null then 'email'
                  when not v_pessoa.optout_telefone and v_pessoa.telefone is not null then 'telefone' end;
  if v_canal is not null then
    select sla_horas into v_sla from public.ies where id = f.ies_id;
    insert into public.tarefas(ies_id, oportunidade_id, tipo, canal, responsavel_id, vence_em) values (f.ies_id, v_op.id, 'primeiro_contato', v_canal, v_resp, now() + make_interval(hours => v_sla));
  end if;
  perform privado.auditar(f.ies_id, 'oportunidade.criar', 'oportunidade', v_op.id::text,
    jsonb_build_object('curso_id', v_curso, 'forma_ingresso', f.forma_ingresso, 'coorte', f.coorte, 'origem', 'formulário público', 'formulario_id', f.id,
                       'campanha_id', f.campanha_id, 'consentimento_versao', f.versao_consentimento, 'responsavel_id', v_resp));
  insert into public.inscricoes_publicas(formulario_id, ies_id, origem_hash, email_hash, resultado, oportunidade_id) values (f.id, f.ies_id, v_origem, v_ehash, 'criada', v_op.id);
  perform privado.inscrever_em_evento(f.evento_id, v_pessoa.id, v_op.id);
  return neutra || case when v_token is not null then jsonb_build_object('portal', v_token) else '{}'::jsonb end;
end $$;

-- ---------------------------------------------------------------- chaves com os escopos de envio e de conversões
create or replace function public.rpc_criar_chave_integracao(p_ies bigint, p_nome text, p_escopos text[])
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v text := 'm360_' || privado.novo_token(); v_id bigint;
begin
  perform privado.autorizar(p_ies, 'agente.configurar');
  if length(coalesce(trim(p_nome), '')) not between 3 and 80 then raise exception 'Dê um nome à chave (3 a 80 caracteres)' using errcode = '22023'; end if;
  if p_escopos is null or cardinality(p_escopos) = 0 or not (p_escopos <@ array['leads','agente','envio','conversoes']) then raise exception 'Escopos válidos: leads, agente, envio, conversoes' using errcode = '22023'; end if;
  if (select count(*) from public.chaves_integracao where ies_id = p_ies and revogada_em is null) >= 10 then raise exception 'Limite de 10 chaves ativas: revogue uma antes' using errcode = '22023'; end if;
  insert into public.chaves_integracao(ies_id, nome, escopos, chave_hash, prefixo, criado_por)
  values (p_ies, trim(p_nome), (select array_agg(distinct e order by e) from unnest(p_escopos) e), privado.hash_token(v), left(v, 12), (select auth.uid())) returning id into v_id;
  perform privado.auditar(p_ies, 'integracao.chave_criar', 'ies', p_ies::text, jsonb_build_object('chave_id', v_id, 'escopos', p_escopos, 'prefixo', left(v, 12)));
  return jsonb_build_object('id', v_id, 'chave', v, 'aviso', 'Copie a chave agora: ela não será mostrada de novo.');
end $$;

revoke execute on function privado.origem_lead(jsonb), privado.campanha_por_codigo(bigint, text), privado.atribuir_campanha(), privado.validar_blocos(jsonb),
  privado.validar_filtro(jsonb), privado.segmento_ops(bigint, jsonb), privado.bloqueio_canal(bigint, text), privado.render(text, bigint),
  privado.enfileirar(bigint, text, text, text, text, bigint, bigint, bigint), privado.auto_regua(bigint), privado.auto_disparos(bigint),
  privado.validar_passos(jsonb), privado.auto_nutricao(bigint), privado.automacoes_padrao(bigint), privado.executar_automacoes(bigint, text),
  privado.na_janela(bigint) from public, anon, authenticated;
revoke execute on all functions in schema public from public, anon;
grant execute on function public.rpc_paginas(bigint), public.rpc_salvar_pagina(bigint, jsonb, bigint), public.rpc_segmentos(bigint),
  public.rpc_salvar_segmento(bigint, text, jsonb, bigint), public.rpc_previa_segmento(bigint, jsonb), public.rpc_disparos(bigint),
  public.rpc_salvar_disparo(bigint, jsonb, bigint), public.rpc_agendar_disparo(bigint, timestamptz), public.rpc_cancelar_disparo(bigint),
  public.rpc_fluxos(bigint), public.rpc_salvar_fluxo(bigint, jsonb, bigint), public.rpc_ativar_fluxo(bigint, boolean), public.rpc_envios(bigint, text),
  public.rpc_configurar_envios(bigint, jsonb), public.rpc_cancelar_pendentes(bigint, bigint, bigint), public.rpc_importar_leads(bigint, jsonb, jsonb),
  public.rpc_marketing(bigint, date, date), public.rpc_criar_chave_integracao(bigint, text, text[]) to authenticated;
select privado.conceder_publico();

commit;
