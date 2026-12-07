-- Matrícula 360° — migração 46 (atendimento WhatsApp nativo), PARTE C de 3: tela da equipe, configuração, simulador e demonstração.
-- Para o SQL Editor do projeto jbimijcvvekomovodfze. Requer a PARTE B da migração 46 já aplicada.
-- CONFIRA o projeto na URL antes de executar. Idempotente. Transação única. A última linha deve ser commit;
begin;
-- (continuação da migração 46)
-- ---------------------------------------------------------------- equipe
-- Quem vê a conversa: gestor e coordenação do curso; comercial do curso vê a fila, as suas e as dos seus candidatos.
-- Conversa ainda sem curso: equipe da instituição (só telefone mascarado e nome do perfil).
create or replace function privado.wa_membro(p_ies bigint) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.escopos e join public.usuarios u on u.id = e.usuario_id join public.ies i on i.id = e.ies_id
                  where e.usuario_id = (select auth.uid()) and e.revogado_em is null and u.revogado_em is null and i.status = 'ativa'
                    and e.ies_id = p_ies and e.papel in ('gestor','coordenador','comercial'))
$$;

create or replace function privado.wa_ve(p_conv bigint) returns boolean
language sql stable security definer set search_path = '' as $$
  select case when o.id is null then privado.tem_acesso_ies(cv.ies_id, array['gestor','coordenador','comercial'])
                                     or (privado.wa_membro(cv.ies_id) and (cv.estado = 'fila' or cv.atendente_id = (select auth.uid())))
              else privado.tem_acesso(cv.ies_id, o.curso_id, array['gestor','coordenador'])
                   or (privado.tem_acesso(cv.ies_id, o.curso_id, array['comercial'])
                       and (o.responsavel_id = (select auth.uid()) or cv.atendente_id = (select auth.uid()) or cv.estado = 'fila')) end
    from public.wa_conversas cv left join public.oportunidades o on o.id = cv.oportunidade_id where cv.id = p_conv
$$;

create or replace function privado.wa_carregar(p_conv bigint, p_operacao text) returns public.wa_conversas
language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas;
begin
  perform privado.exigir_usuario();
  select * into cv from public.wa_conversas where id = p_conv for update;
  if not found or not coalesce(privado.wa_ve(p_conv), false) then perform privado.erro_http(404, 'P0002', 'Conversa não encontrada'); end if;
  perform privado.autorizar(cv.ies_id, p_operacao);
  return cv;
end $$;

-- Atendente atual ou gestor; quem está livre assume ao responder.
create or replace function privado.wa_assumir(p_conv bigint) returns void
language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas;
begin
  select * into cv from public.wa_conversas where id = p_conv;
  if cv.estado = 'humano' and cv.atendente_id is not null and cv.atendente_id <> (select auth.uid()) and not privado.tem_acesso_ies(cv.ies_id, array['gestor']) then
    perform privado.erro_http(409, '55000', 'Conversa com outro atendente: peça a transferência');
  end if;
  update public.wa_conversas set estado = 'humano', atendente_id = case when cv.estado = 'humano' and cv.atendente_id is not null then cv.atendente_id else (select auth.uid()) end,
         atualizado_em = now() where id = p_conv;
end $$;

create or replace function privado.wa_janela(p_conv bigint) returns void
language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas;
begin
  select * into cv from public.wa_conversas where id = p_conv;
  if cv.optout_em is not null or exists (select 1 from public.pessoas where id = cv.pessoa_id and optout_whatsapp) then
    perform privado.erro_http(409, '55000', 'O candidato pediu para não receber mensagens pelo WhatsApp');
  end if;
  if cv.janela_ate is null or cv.janela_ate < now() then
    perform privado.erro_http(409, '55000', 'Janela de 24 horas fechada: o WhatsApp só aceita mensagem-modelo aprovada até o candidato escrever de novo');
  end if;
end $$;

create or replace function privado.wa_resumo_conversa(cv public.wa_conversas) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', cv.id, 'estado', cv.estado, 'passo', cv.passo, 'motivo', cv.motivo, 'prioridade', cv.prioridade,
    'nome', coalesce((select case when p.nome like 'Contato WhatsApp%' then coalesce(cv.nome_perfil, p.nome) else p.nome end from public.pessoas p where p.id = cv.pessoa_id), cv.nome_perfil, 'Contato sem nome'),
    'telefone', privado.mascarar_tel(cv.telefone), 'simulada', cv.simulada,
    'oportunidade_id', cv.oportunidade_id,
    'curso', (select c.nome || ' · ' || c.turno from public.oportunidades o join public.cursos c on c.id = o.curso_id where o.id = cv.oportunidade_id),
    'etapa', (select o.etapa from public.oportunidades o where o.id = cv.oportunidade_id),
    'atendente_id', cv.atendente_id, 'atendente', privado.nome_usuario(cv.atendente_id),
    'fila_desde', cv.fila_desde, 'janela_ate', cv.janela_ate, 'janela_aberta', cv.janela_ate is not null and cv.janela_ate > now(),
    'optout', cv.optout_em is not null or exists (select 1 from public.pessoas p where p.id = cv.pessoa_id and p.optout_whatsapp),
    'atualizado_em', cv.atualizado_em,
    'ultima', (select jsonb_build_object('texto', left(coalesce(m.texto, case when m.midia is not null then '[' || m.midia || ']' end), 140), 'direcao', m.direcao, 'autor', m.autor, 'em', m.em)
                 from public.wa_mensagens m where m.conversa_id = cv.id order by m.id desc limit 1))
$$;

create or replace function public.rpc_wa_painel(p_ies bigint, p_filtro text default 'fila')
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cfg public.wa_config; v_conf boolean; desde timestamptz := now() - interval '7 days';
begin
  perform privado.autorizar(p_ies, 'whatsapp.ver');
  if p_filtro not in ('fila','minhas','humano','robo','encerradas','todas') then raise exception 'Filtro inválido' using errcode = '22023'; end if;
  select * into cfg from public.wa_config where ies_id = p_ies;
  v_conf := privado.pode(p_ies, 'whatsapp.configurar');
  return jsonb_build_object(
    'pode_atender', privado.pode(p_ies, 'whatsapp.atender'), 'pode_configurar', v_conf,
    'demonstracao', coalesce((select demonstracao from public.ies where id = p_ies), false),
    'config', jsonb_build_object('ativo', coalesce(cfg.ativo, false), 'numero_exibido', cfg.numero_exibido, 'coorte', privado.wa_coorte(p_ies),
      'coorte_configurada', cfg.coorte, 'horario', coalesce(cfg.horario, '{"inicio":"08:00","fim":"20:00","dias":[1,2,3,4,5,6]}'::jsonb),
      'horario_texto', privado.wa_horario_texto(p_ies), 'no_horario', privado.wa_no_horario(p_ies),
      'boas_vindas', cfg.boas_vindas, 'aviso_privacidade_url', cfg.aviso_privacidade_url, 'enviar_videos', coalesce(cfg.enviar_videos, true),
      'ia_ativo', false, 'endereco_publico', (select endereco_publico from public.ies where id = p_ies),
      'phone_number_id', case when v_conf then cfg.phone_number_id end,
      'chave_whatsapp', exists (select 1 from public.chaves_integracao k where k.ies_id = p_ies and k.revogada_em is null and 'whatsapp' = any (k.escopos)),
      'cursos', case when v_conf then (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'nome', c.nome || ' · ' || c.turno, 'nivel', c.nivel) order by c.nome, c.turno), '[]'::jsonb)
                                         from public.cursos c where c.ies_id = p_ies) end),
    'indicadores', (select jsonb_build_object(
        'conversas', count(*) filter (where cv.ultima_entrada_em >= desde),
        'transferidas', count(*) filter (where cv.fila_desde >= desde),
        'aguardando', count(*) filter (where cv.estado = 'fila'),
        'em_atendimento', count(*) filter (where cv.estado = 'humano'),
        'primeira_resposta_min', round(avg(extract(epoch from (cv.respondida_em - cv.fila_desde)) / 60) filter (where cv.fila_desde >= desde and cv.respondida_em is not null)),
        'leads', (select count(*) from public.oportunidades o where o.ies_id = p_ies and o.origem_lead->>'canal' = 'whatsapp' and o.criado_em >= desde),
        'links', (select count(*) from public.auditoria a where a.ies_id = p_ies and a.acao = 'portal.gerar_acesso' and a.dados->>'por' = 'robo_whatsapp' and a.em >= desde),
        'descadastros', (select count(*) from public.auditoria a where a.ies_id = p_ies and a.acao = 'titular.optout' and a.dados->>'por' = 'candidato no WhatsApp' and a.em >= desde))
      from public.wa_conversas cv where cv.ies_id = p_ies),
    'conversas', (select coalesce(jsonb_agg(privado.wa_resumo_conversa(cv) order by
                     case when p_filtro = 'fila' then -cv.prioridade else 0 end, case when p_filtro = 'fila' then cv.fila_desde end, cv.atualizado_em desc), '[]'::jsonb)
      from (select * from public.wa_conversas x where x.ies_id = p_ies
              and case p_filtro when 'fila' then x.estado = 'fila'
                                when 'minhas' then x.estado = 'humano' and x.atendente_id = (select auth.uid())
                                when 'humano' then x.estado = 'humano'
                                when 'robo' then x.estado = 'robo' and x.atualizado_em >= desde
                                when 'encerradas' then x.estado = 'encerrada' and x.atualizado_em >= desde
                                else x.atualizado_em >= now() - interval '30 days' end
              and privado.wa_ve(x.id)
            order by x.atualizado_em desc limit 100) cv));
end $$;

create or replace function public.rpc_wa_conversa(p_id bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas := privado.wa_carregar(p_id, 'whatsapp.ver');
begin
  return privado.wa_resumo_conversa(cv) || jsonb_build_object(
    'pode_atender', privado.pode(cv.ies_id, 'whatsapp.atender'),
    'sou_atendente', cv.atendente_id = (select auth.uid()),
    'coach_sugestao_id', cv.coach_sugestao_id,
    'ultima_entrada', (select m.texto from public.wa_mensagens m where m.conversa_id = cv.id and m.direcao = 'entrada' and m.texto is not null order by m.id desc limit 1),
    'mensagens', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'direcao', x.direcao, 'autor', x.autor, 'tipo', x.tipo, 'texto', x.texto, 'opcoes', x.opcoes,
        'midia', x.midia, 'status', x.status, 'erro', x.erro, 'usuario', privado.nome_usuario(x.usuario_id), 'video_id', x.video_id, 'em', x.em) order by x.id), '[]'::jsonb)
      from (select * from public.wa_mensagens m where m.conversa_id = cv.id order by m.id desc limit 200) x));
end $$;

create or replace function public.rpc_wa_assumir(p_id bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas := privado.wa_carregar(p_id, 'whatsapp.atender');
begin
  perform privado.wa_assumir(cv.id);
  perform privado.auditar(cv.ies_id, 'whatsapp.assumir', 'wa_conversa', cv.id::text, jsonb_build_object('oportunidade_id', cv.oportunidade_id, 'de', cv.estado));
  return public.rpc_wa_conversa(cv.id);
end $$;

create or replace function public.rpc_wa_responder(p_id bigint, p_texto text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas := privado.wa_carregar(p_id, 'whatsapp.atender'); v_id bigint;
begin
  if length(coalesce(trim(p_texto), '')) not between 1 and 4096 then raise exception 'Escreva a mensagem (até 4096 caracteres)' using errcode = '22023'; end if;
  perform privado.wa_janela(cv.id);
  perform privado.wa_assumir(cv.id);
  update public.wa_conversas set respondida_em = coalesce(respondida_em, now()) where id = cv.id;
  v_id := privado.wa_sair(cv.id, 'equipe', 'texto', trim(p_texto), null, (select auth.uid()));
  return jsonb_build_object('mensagem_id', v_id, 'status', (select status from public.wa_mensagens where id = v_id));
end $$;

create or replace function public.rpc_wa_enviar_video(p_id bigint, p_video bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas := privado.wa_carregar(p_id, 'whatsapp.atender'); i public.ies; r jsonb; v_id bigint;
begin
  if cv.oportunidade_id is null then perform privado.erro_http(409, '55000', 'Conversa ainda sem curso: o vídeo do curso depende da escolha do candidato'); end if;
  perform privado.wa_janela(cv.id);
  select * into i from public.ies where id = cv.ies_id;
  if i.videos_link_rastreado and i.endereco_publico is null then
    perform privado.erro_http(409, '55000', 'Configure o endereço público do site (página Vídeos) ou use o link direto do vídeo');
  end if;
  perform privado.wa_assumir(cv.id);
  r := privado.video_enviar(cv.oportunidade_id, p_video, 'manual', 'equipe', (select auth.uid()));
  update public.wa_conversas set respondida_em = coalesce(respondida_em, now()) where id = cv.id;
  v_id := privado.wa_sair(cv.id, 'equipe', 'texto', r->>'texto', null, (select auth.uid()), p_video);
  return r || jsonb_build_object('mensagem_id', v_id);
end $$;

create or replace function public.rpc_wa_transferir(p_id bigint, p_usuario uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas := privado.wa_carregar(p_id, 'whatsapp.atender'); v_curso bigint;
begin
  if cv.estado = 'humano' and cv.atendente_id is not null and cv.atendente_id <> (select auth.uid()) and not privado.tem_acesso_ies(cv.ies_id, array['gestor']) then
    perform privado.erro_http(409, '55000', 'Só o atendente atual ou o gestor transfere a conversa');
  end if;
  select curso_id into v_curso from public.oportunidades where id = cv.oportunidade_id;
  if not exists (select 1 from public.escopos e join public.usuarios u on u.id = e.usuario_id
                  where e.usuario_id = p_usuario and e.ies_id = cv.ies_id and e.revogado_em is null and u.revogado_em is null
                    and e.papel in ('gestor','coordenador','comercial')
                    and (e.abrangencia = 'ies' or (v_curso is not null and privado.escopo_cobre(e.abrangencia, e.campus_id, e.curso_id, v_curso)))) then
    raise exception 'Escolha alguém da equipe com acesso a este curso' using errcode = '22023';
  end if;
  update public.wa_conversas set estado = 'humano', atendente_id = p_usuario, atualizado_em = now() where id = cv.id;
  perform privado.auditar(cv.ies_id, 'whatsapp.transferir', 'wa_conversa', cv.id::text, jsonb_build_object('de', cv.atendente_id, 'para', p_usuario));
  return public.rpc_wa_conversa(cv.id);
end $$;

-- Equipe com acesso ao curso da conversa (para transferir).
create or replace function public.rpc_wa_equipe(p_id bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas := privado.wa_carregar(p_id, 'whatsapp.atender'); v_curso bigint;
begin
  select curso_id into v_curso from public.oportunidades where id = cv.oportunidade_id;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'nome', u.nome) order by u.nome), '[]'::jsonb)
    from public.usuarios u where u.revogado_em is null and exists (select 1 from public.escopos e where e.usuario_id = u.id and e.ies_id = cv.ies_id and e.revogado_em is null
      and e.papel in ('gestor','coordenador','comercial') and (e.abrangencia = 'ies' or (v_curso is not null and privado.escopo_cobre(e.abrangencia, e.campus_id, e.curso_id, v_curso)))));
end $$;

create or replace function public.rpc_wa_devolver(p_id bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas := privado.wa_carregar(p_id, 'whatsapp.atender');
begin
  update public.wa_conversas set estado = 'robo', passo = case when oportunidade_id is null then 'inicio' else 'menu' end, atendente_id = null, motivo = null,
         prioridade = 0, fila_desde = null, contexto = contexto - 'falhas', atualizado_em = now() where id = cv.id;
  perform privado.auditar(cv.ies_id, 'whatsapp.devolver', 'wa_conversa', cv.id::text, jsonb_build_object('oportunidade_id', cv.oportunidade_id));
  return public.rpc_wa_conversa(cv.id);
end $$;

create or replace function public.rpc_wa_encerrar(p_id bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cv public.wa_conversas := privado.wa_carregar(p_id, 'whatsapp.atender');
begin
  update public.wa_conversas set estado = 'encerrada', encerrada_em = now(), atendente_id = null, fila_desde = null, motivo = null, prioridade = 0,
         atualizado_em = now() where id = cv.id;
  perform privado.auditar(cv.ies_id, 'whatsapp.encerrar', 'wa_conversa', cv.id::text, jsonb_build_object('oportunidade_id', cv.oportunidade_id));
  return public.rpc_wa_conversa(cv.id);
end $$;

-- ---------------------------------------------------------------- configuração e simulador (gestor)
create or replace function public.rpc_wa_configurar(p_ies bigint, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare cfg public.wa_config; h jsonb := p_dados->'horario'; v_url text; v_bv text; v_pos bigint[];
begin
  perform privado.autorizar(p_ies, 'whatsapp.configurar');
  if p_dados is null or jsonb_typeof(p_dados) <> 'object' then raise exception 'Dados inválidos' using errcode = '22023'; end if;
  if coalesce((p_dados->>'ia_ativo')::boolean, false) then
    perform privado.erro_http(409, '0A000', 'IA no WhatsApp travada: ativação depende de decisão formal (fornecedor, contrato, custo e base legal)');
  end if;
  insert into public.wa_config(ies_id) values (p_ies) on conflict (ies_id) do nothing;
  select * into cfg from public.wa_config where ies_id = p_ies for update;
  if p_dados ? 'phone_number_id' then cfg.phone_number_id := nullif(regexp_replace(coalesce(p_dados->>'phone_number_id', ''), '\s', '', 'g'), '');
    if cfg.phone_number_id is not null and cfg.phone_number_id !~ '^\d{6,20}$' then raise exception 'Identificador do número (Meta): só dígitos' using errcode = '22023'; end if; end if;
  if p_dados ? 'numero_exibido' then cfg.numero_exibido := nullif(left(trim(coalesce(p_dados->>'numero_exibido', '')), 30), ''); end if;
  if p_dados ? 'coorte' then cfg.coorte := nullif(p_dados->>'coorte', '');
    if cfg.coorte is not null and cfg.coorte !~ '^\d{4}\.[12]$' then raise exception 'Coorte no formato AAAA.1 ou AAAA.2' using errcode = '22023'; end if; end if;
  if h is not null then
    if coalesce(h->>'inicio', '') !~ '^([01]\d|2[0-3]):[0-5]\d$' or coalesce(h->>'fim', '') !~ '^([01]\d|2[0-3]):[0-5]\d$' or h->>'inicio' >= h->>'fim'
       or jsonb_typeof(h->'dias') <> 'array' or jsonb_array_length(h->'dias') = 0
       or exists (select 1 from jsonb_array_elements_text(h->'dias') d where d !~ '^[0-6]$') then
      raise exception 'Horário: início e fim HH:MM (início antes do fim) e dias de 0 (domingo) a 6 (sábado)' using errcode = '22023';
    end if;
    cfg.horario := jsonb_build_object('inicio', h->>'inicio', 'fim', h->>'fim', 'dias', (select jsonb_agg(distinct d::int order by d::int) from jsonb_array_elements_text(h->'dias') d));
  end if;
  if p_dados ? 'boas_vindas' then v_bv := nullif(trim(coalesce(p_dados->>'boas_vindas', '')), '');
    if v_bv is not null and length(v_bv) not between 10 and 500 then raise exception 'Boas-vindas com 10 a 500 caracteres' using errcode = '22023'; end if;
    cfg.boas_vindas := v_bv; end if;
  if p_dados ? 'aviso_privacidade_url' then v_url := nullif(trim(coalesce(p_dados->>'aviso_privacidade_url', '')), '');
    if v_url is not null and (v_url !~ '^https://[^\s/@]+\.[a-z]{2,}(/\S*)?$' or length(v_url) > 300) then raise exception 'Aviso de privacidade: link https://' using errcode = '22023'; end if;
    cfg.aviso_privacidade_url := v_url; end if;
  if p_dados ? 'enviar_videos' then cfg.enviar_videos := coalesce((p_dados->>'enviar_videos')::boolean, true); end if;
  if p_dados ? 'ativo' then cfg.ativo := coalesce((p_dados->>'ativo')::boolean, false); end if;
  if cfg.ativo then
    if coalesce((select demonstracao from public.ies where id = p_ies), false) then raise exception 'Instituição de demonstração não liga o WhatsApp real: use o simulador' using errcode = '22023'; end if;
    if cfg.phone_number_id is null then raise exception 'Informe o identificador do número na Meta antes de ligar' using errcode = '22023'; end if;
  end if;
  if p_dados ? 'cursos_pos' then
    if jsonb_typeof(p_dados->'cursos_pos') <> 'array' then raise exception 'cursos_pos: lista de cursos' using errcode = '22023'; end if;
    select coalesce(array_agg(x::bigint), '{}') into v_pos from jsonb_array_elements_text(p_dados->'cursos_pos') x;
    if exists (select 1 from unnest(v_pos) c where not exists (select 1 from public.cursos k where k.id = c and k.ies_id = p_ies)) then
      raise exception 'Curso inválido na lista de pós-graduação' using errcode = '22023'; end if;
    update public.cursos set nivel = case when id = any (v_pos) then 'pos' else 'graduacao' end where ies_id = p_ies;
  end if;
  update public.wa_config set ativo = cfg.ativo, phone_number_id = cfg.phone_number_id, numero_exibido = cfg.numero_exibido, coorte = cfg.coorte, horario = cfg.horario,
         boas_vindas = cfg.boas_vindas, aviso_privacidade_url = cfg.aviso_privacidade_url, enviar_videos = cfg.enviar_videos,
         atualizado_por = (select auth.uid()), atualizado_em = now() where ies_id = p_ies;
  perform privado.auditar(p_ies, 'whatsapp.configurar', 'ies', p_ies::text, jsonb_strip_nulls(jsonb_build_object('ativo', cfg.ativo, 'numero_exibido', cfg.numero_exibido,
    'coorte', cfg.coorte, 'horario', cfg.horario, 'enviar_videos', cfg.enviar_videos, 'cursos_pos', to_jsonb(v_pos),
    'boas_vindas_alterada', p_dados ? 'boas_vindas', 'phone_number_id_alterado', p_dados ? 'phone_number_id')));
  return jsonb_build_object('ativo', cfg.ativo, 'coorte', privado.wa_coorte(p_ies));
end $$;

-- Simulador: o gestor conversa com o robô como se fosse o candidato. Só com o canal desligado; nada sai do sistema.
create or replace function public.rpc_wa_simular(p_ies bigint, p_telefone text, p_nome text, p_texto text, p_opcao text default null, p_midia text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_tel text := regexp_replace(coalesce(p_telefone, ''), '\D', '', 'g'); r jsonb; v_titulo text;
begin
  perform privado.autorizar(p_ies, 'whatsapp.configurar');
  if coalesce((select ativo from public.wa_config where ies_id = p_ies), false) then
    perform privado.erro_http(409, '55000', 'Com o canal ligado, teste com um celular de verdade');
  end if;
  if length(v_tel) in (10, 11) then v_tel := '55' || v_tel; end if;
  if v_tel !~ '^\d{12,13}$' then raise exception 'Telefone de teste: DDD e número' using errcode = '22023'; end if;
  if nullif(trim(coalesce(p_texto, '')), '') is null and p_opcao is null and p_midia is null then raise exception 'Escreva a mensagem ou escolha uma opção' using errcode = '22023'; end if;
  if (select count(*) from public.wa_mensagens m join public.wa_conversas c on c.id = m.conversa_id
       where m.ies_id = p_ies and c.simulada and m.direcao = 'entrada' and m.em > now() - interval '1 minute') >= 60 then
    perform privado.erro_http(429, '54000', 'Muitas mensagens simuladas em um minuto');
  end if;
  if p_opcao is not null then
    select o->>'titulo' into v_titulo from public.wa_mensagens m join public.wa_conversas c on c.id = m.conversa_id,
           jsonb_array_elements(case when m.tipo = 'lista' then m.opcoes->'itens' else m.opcoes end) o
     where c.ies_id = p_ies and c.wa_id = v_tel and m.direcao = 'saida' and m.tipo in ('botoes','lista') and o->>'id' = p_opcao order by m.id desc limit 1;
  end if;
  r := privado.wa_entrada(p_ies, jsonb_build_object('wa_id', v_tel, 'nome', nullif(trim(coalesce(p_nome, '')), ''),
         'tipo', case when p_midia is not null then 'midia' when p_opcao is not null then 'resposta' else 'texto' end,
         'texto', coalesce(nullif(trim(coalesce(p_texto, '')), ''), v_titulo), 'opcao_id', p_opcao, 'midia', p_midia), true);
  return r;
end $$;

-- ---------------------------------------------------------------- demonstração
-- Conversas fictícias geradas pelo próprio robô (telefones fictícios, marcadas como simulação): fila com pedido de inscrição,
-- dúvida de preço com sugestões do Coach, pedido de atendente, uma em atendimento, uma resolvida pelo robô e um descadastro.
create or replace function privado.semear_demo_whatsapp(p_ies bigint) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare c1 bigint; c2 bigint; t text; k int; n int := 0; v_atend uuid; v_conv bigint;
  roteiros constant text[][] := array[
    array['Oi, boa noite', 'cursos', 'C1', 'inscrever', ''],
    array['Olá', 'cursos', 'C2', 'duvida', 'Achei a mensalidade cara, tem algum desconto?'],
    array['Bom dia! Quero falar com um atendente', '', '', '', ''],
    array['Oi', 'cursos', 'C1', 'duvida', 'Vocês têm estágio desde o começo do curso?'],
    array['Boa tarde', 'cursos', 'C2', '', ''],
    array['Oi', 'cursos', 'C1', '', 'sair']];
  nomes constant text[] := array['Mariana Lopes (fictício)','Carlos Eduardo (fictício)','Patrícia Gomes (fictício)','Rafael Souza (fictício)','Juliana Reis (fictício)','Bruno Alves (fictício)'];
begin
  insert into public.wa_config(ies_id, numero_exibido, enviar_videos) values (p_ies, '(00) 0000-0000 (fictício)', true) on conflict (ies_id) do nothing;
  select id into c1 from public.cursos where ies_id = p_ies order by id limit 1;
  select id into c2 from public.cursos where ies_id = p_ies order by id offset 1 limit 1;
  if c1 is null then return jsonb_build_object('wa_conversas', 0); end if;
  c2 := coalesce(c2, c1);
  for k in 1..6 loop
    t := '5500900000' || lpad(k::text, 3, '0');
    if exists (select 1 from public.wa_conversas where ies_id = p_ies and wa_id = t) then continue; end if;
    perform privado.wa_entrada(p_ies, jsonb_build_object('wa_id', t, 'nome', nomes[k], 'tipo', 'texto', 'texto', roteiros[k][1]), true);
    if roteiros[k][2] <> '' then perform privado.wa_entrada(p_ies, jsonb_build_object('wa_id', t, 'tipo', 'resposta', 'opcao_id', roteiros[k][2], 'texto', 'Ver os cursos'), true); end if;
    if roteiros[k][3] <> '' then
      perform privado.wa_entrada(p_ies, jsonb_build_object('wa_id', t, 'tipo', 'resposta', 'texto', 'Curso',
        'opcao_id', 'curso:' || case roteiros[k][3] when 'C1' then c1 else c2 end), true);
    end if;
    if roteiros[k][4] <> '' then perform privado.wa_entrada(p_ies, jsonb_build_object('wa_id', t, 'tipo', 'resposta', 'opcao_id', roteiros[k][4], 'texto', roteiros[k][4]), true); end if;
    if roteiros[k][5] <> '' then perform privado.wa_entrada(p_ies, jsonb_build_object('wa_id', t, 'tipo', 'texto', 'texto', roteiros[k][5]), true); end if;
    n := n + 1;
  end loop;
  -- contatos fictícios completos, como o resto da demonstração
  update public.pessoas p set email = 'whatsapp' || p.id || '@exemplo.invalid'
    from public.wa_conversas c where c.pessoa_id = p.id and c.ies_id = p_ies and c.wa_id like '5500900000%' and p.email is null;
  -- uma conversa em atendimento humano, com resposta da equipe (só se a demonstração já tiver alguém da equipe)
  select id into v_conv from public.wa_conversas where ies_id = p_ies and wa_id = '5500900000004' and estado = 'fila';
  select coalesce(o.responsavel_id, (select e.usuario_id from public.escopos e where e.ies_id = p_ies and e.revogado_em is null and e.papel in ('comercial','gestor')
                                       order by e.papel, e.usuario_id limit 1))
    into v_atend from public.wa_conversas cv join public.oportunidades o on o.id = cv.oportunidade_id where cv.id = v_conv;
  if v_conv is not null and v_atend is not null then
    update public.wa_conversas set estado = 'humano', atendente_id = v_atend, respondida_em = fila_desde + interval '4 minutes' where id = v_conv;
    insert into public.wa_mensagens(ies_id, conversa_id, direcao, autor, tipo, texto, status, usuario_id)
    values (p_ies, v_conv, 'saida', 'equipe', 'texto', 'Oi, Rafael! Temos sim: o estágio supervisionado começa no 1º ano, no núcleo de prática. Quer que eu te mande a grade?', 'simulada', v_atend);
  end if;
  -- espalha as conversas no tempo (as mensagens mantêm a ordem)
  update public.wa_mensagens m set em = m.em - make_interval(hours => (right(c.wa_id, 1)::int * 5))
    from public.wa_conversas c where c.id = m.conversa_id and c.ies_id = p_ies and c.wa_id like '5500900000%';
  update public.wa_conversas set ultima_entrada_em = ultima_entrada_em - make_interval(hours => (right(wa_id, 1)::int * 5)),
         fila_desde = fila_desde - make_interval(hours => (right(wa_id, 1)::int * 5)), respondida_em = respondida_em - make_interval(hours => (right(wa_id, 1)::int * 5)),
         atualizado_em = atualizado_em - make_interval(hours => (right(wa_id, 1)::int * 5))
   where ies_id = p_ies and wa_id like '5500900000%';
  return jsonb_build_object('wa_conversas', n);
end $$;

-- ================================================================ demonstração: limpeza e criação
-- Limpeza da demonstração: igual à migração 45, mantendo também a configuração do WhatsApp.
create or replace function privado.limpar_demo(p_ies bigint) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare t text; n int; total int := 0; passe int; restam int; manter constant text[] := array['ies','campus','cursos','escopos','usuarios','matriz_permissoes','auditoria',
  'convites','convites_usos','automacoes','trilhas_intervencao','documentos_exigidos','contratos_modelo','modelos_mensagem','integracoes','formularios',
  'funis','funil_versoes','funil_etapas','funil_cadencias','funil_metas','trilhas','modulos','rubricas','rubrica_criterios','cenarios','avaliacoes','pdis','progresso_modulos',
  'planos','objetivos','acoes','concorrencia','protocolos','chaves_integracao','videos','wa_config'];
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
  perform privado.auditar(p_ies, 'demo.restaurar', 'ies', p_ies::text, a || r);
  return a || r;
end $$;


-- Demonstrações existentes: só acrescenta as conversas fictícias.
do $$ declare i record; begin
  for i in select id from public.ies where demonstracao and not exists (select 1 from public.wa_conversas c where c.ies_id = ies.id) loop
    perform privado.semear_demo_whatsapp(i.id);
  end loop;
end $$;

revoke execute on function privado.wa_tel(text), privado.wa_coorte(bigint), privado.wa_no_horario(bigint), privado.wa_horario_texto(bigint), privado.wa_reais(int),
  privado.wa_sair(bigint, text, text, text, jsonb, uuid, bigint), privado.wa_fila(bigint, text, int, text), privado.wa_perguntar_nivel(bigint, text),
  privado.wa_listar_cursos(bigint, text, int, bigint[]), privado.wa_vincular(bigint, bigint), privado.wa_apresentar_curso(bigint), privado.wa_saudar(bigint),
  privado.wa_link_portal(bigint), privado.wa_pode_link(bigint), privado.wa_duvida(bigint, text), privado.wa_nao_entendi(bigint),
  privado.wa_cursos_texto(bigint, text, text), privado.wa_escolher(bigint, bigint[], text), privado.wa_robo(bigint, bigint), privado.wa_entrada(bigint, jsonb, boolean),
  privado.wa_api(text, text), privado.wa_reservar(bigint, bigint, int), privado.wa_membro(bigint), privado.wa_ve(bigint), privado.wa_carregar(bigint, text),
  privado.wa_assumir(bigint), privado.wa_janela(bigint), privado.wa_resumo_conversa(public.wa_conversas), privado.semear_demo_whatsapp(bigint),
  privado.limpar_demo(bigint) from public, anon, authenticated;
revoke execute on all functions in schema public from public, anon;
grant execute on function public.rpc_criar_chave_integracao(bigint, text, text[]), public.rpc_wa_painel(bigint, text), public.rpc_wa_conversa(bigint),
  public.rpc_wa_assumir(bigint), public.rpc_wa_responder(bigint, text), public.rpc_wa_enviar_video(bigint, bigint), public.rpc_wa_transferir(bigint, uuid),
  public.rpc_wa_equipe(bigint), public.rpc_wa_devolver(bigint), public.rpc_wa_encerrar(bigint), public.rpc_wa_configurar(bigint, jsonb),
  public.rpc_wa_simular(bigint, text, text, text, text, text), public.rpc_master_criar_demo(text), public.rpc_restaurar_demo(bigint) to authenticated;
select privado.conceder_publico();

commit;
