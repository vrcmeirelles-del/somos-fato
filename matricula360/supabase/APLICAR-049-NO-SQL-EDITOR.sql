-- Matrícula 360° — migração 049, PARTE A de 1.
-- Para o SQL Editor do projeto jbimijcvvekomovodfze. Requer as migrações anteriores (até a 048).
-- CONFIRA o projeto na URL antes de executar. Idempotente. Transação única. A última linha deve ser commit;
begin;
-- Matrícula 360° — migração 49: prazo de atendimento da captação para a Vértice (Automação 360°).
--   * Política da instituição: primeiro atendimento em até N dias úteis (padrão 2, decisão do responsável em 01/01/2027).
--     Dias úteis = segunda a sexta no fuso America/Sao_Paulo. Feriados NÃO são descontados (limitação declarada na política).
--   * Conta como atendimento: contato de saída registrado pela equipe (ligação, WhatsApp, e-mail, visita, reunião) ou tarefa
--     de primeiro contato concluída. Não contam: anotação interna, mensagem recebida do candidato e resposta automática do agente.
--   * rpc_api_indicadores ganha o bloco "atendimento" (aditivo, o contrato continua m360.indicadores.v1): por curso, só contagens.
--     Nenhum nome, e-mail, telefone, documento, identificador de pessoa ou de oportunidade, nem texto livre.
--   * Nada é enviado, atribuído ou alterado: é só leitura. Idempotente.

alter table public.ies add column if not exists sla_captacao_dias_uteis int not null default 2
  check (sla_captacao_dias_uteis between 1 and 10);

-- Prazo = início + N dias úteis (segunda a sexta, America/Sao_Paulo). Sem feriados.
create or replace function privado.somar_dias_uteis(p_inicio timestamptz, p_dias int) returns timestamptz
language plpgsql stable set search_path = '' as $$
declare d timestamp := p_inicio at time zone 'America/Sao_Paulo'; n int := 0;
begin
  if p_inicio is null or p_dias is null or p_dias < 0 then return null; end if;
  while n < p_dias loop
    d := d + interval '1 day';
    if extract(isodow from d) < 6 then n := n + 1; end if;
  end loop;
  return d at time zone 'America/Sao_Paulo';
end $$;

-- Atendimento da captação por curso. Janela de 30 dias para o fluxo (prazos que venceram nos últimos 30 dias);
-- "sem_atendimento" é o estoque atual: oportunidades ainda em "novo", sem atendimento e com o prazo vencido.
create or replace function privado.atendimento_captacao(p_ies bigint, p_dias int) returns jsonb
language sql stable security definer set search_path = '' as $$
  with base as (
    select o.curso_id, o.etapa, privado.somar_dias_uteis(o.criado_em, p_dias) prazo,
           least((select min(i.em) from public.interacoes i
                   where i.oportunidade_id = o.id and i.usuario_id is not null and i.autor = 'equipe'
                     and i.direcao = 'saida' and i.tipo in ('ligacao','whatsapp_manual','email_manual','visita','reuniao')),
                 (select min(t.encerrada_em) from public.tarefas t
                   where t.oportunidade_id = o.id and t.tipo = 'primeiro_contato' and t.status = 'concluida')) atendido_em
      from public.oportunidades o
     where o.ies_id = p_ies and (o.etapa = 'novo' or o.criado_em >= now() - interval '60 days')
  ), c as (
    select b.curso_id,
           count(*) filter (where b.etapa = 'novo' and b.atendido_em is null and b.prazo < now()) sem_atendimento,
           count(*) filter (where b.prazo >= now() - interval '30 days' and b.prazo < now()) prazos_vencidos,
           count(*) filter (where b.prazo >= now() - interval '30 days' and b.prazo < now() and b.atendido_em <= b.prazo) no_prazo,
           count(*) filter (where b.prazo >= now() - interval '30 days' and b.prazo < now()
                              and ((b.atendido_em > b.prazo) or (b.atendido_em is null and b.etapa = 'novo'))) fora_do_prazo,
           count(*) filter (where b.prazo >= now() - interval '30 days' and b.prazo < now() and b.atendido_em is null and b.etapa <> 'novo') sem_registro
      from base b group by b.curso_id
  )
  select jsonb_build_object(
    'politica', jsonb_build_object('versao', 'captacao-sla-v1-' || p_dias || 'du', 'dias_uteis', p_dias, 'fuso', 'America/Sao_Paulo',
      'feriados_descontados', false, 'janela_dias', 30,
      'conta_como_atendimento', 'Contato de saída da equipe (ligação, WhatsApp, e-mail, visita, reunião) ou tarefa de primeiro contato concluída.'),
    'gerado_em', now(),
    'totais', jsonb_build_object('sem_atendimento', coalesce(sum(c.sem_atendimento), 0), 'prazos_vencidos', coalesce(sum(c.prazos_vencidos), 0),
      'no_prazo', coalesce(sum(c.no_prazo), 0), 'fora_do_prazo', coalesce(sum(c.fora_do_prazo), 0), 'sem_registro', coalesce(sum(c.sem_registro), 0)),
    'cursos', coalesce(jsonb_agg(jsonb_build_object('curso_id', cu.id, 'codigo_vertice', cu.codigo_vertice,
      'sem_atendimento', c.sem_atendimento, 'prazos_vencidos', c.prazos_vencidos, 'no_prazo', c.no_prazo,
      'fora_do_prazo', c.fora_do_prazo, 'sem_registro', c.sem_registro) order by cu.id) filter (where cu.id is not null), '[]'::jsonb))
  from c join public.cursos cu on cu.id = c.curso_id and cu.ies_id = p_ies;
$$;

-- Leitura pela Vértice: igual à migração 43, mais o bloco "atendimento".
create or replace function public.rpc_api_indicadores(p_chave text default null, p_coorte text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ies bigint; v_coortes text[]; v_dias int;
begin
  v_ies := privado.api_ies(p_chave, 'indicadores', 'indicadores');
  select i.sla_captacao_dias_uteis into v_dias from public.ies i where i.id = v_ies;
  if p_coorte is not null and p_coorte !~ '^\d{4}\.[12]$' then raise exception 'Coorte no formato AAAA.1 ou AAAA.2' using errcode = '22023'; end if;
  if p_coorte is not null then v_coortes := array[p_coorte];
  else
    select coalesce(array_agg(k order by k desc), '{}') into v_coortes from (
      select k from (select coorte k from public.oportunidades where ies_id = v_ies union select coorte from public.metas where ies_id = v_ies) u
       order by k desc limit 3) z;
  end if;
  return jsonb_build_object(
    'contrato', 'm360.indicadores.v1',
    'instituicao', (select nome from public.ies where id = v_ies),
    'gerado_em', now(),
    'coortes', (select coalesce(jsonb_agg(privado.indicadores_coorte(v_ies, k) order by k desc), '[]'::jsonb) from unnest(v_coortes) k),
    'metodos', jsonb_build_object(
      'leads', 'Oportunidades abertas na coorte (uma pessoa pode ter uma por curso).',
      'inscritos', 'Oportunidades hoje em inscrito, pré-matrícula, matrícula comercial ou confirmado, mais as que tiveram matrícula comercial e foram canceladas.',
      'matriculas', 'Oportunidades com matrícula comercial registrada (inclui as canceladas depois).',
      'ingressantes', 'Pessoas com ingresso confirmado (validação documental, financeira e acadêmica).',
      'conversao', 'Ingressantes ÷ leads.',
      'atingimento_meta', 'Ingressantes ÷ meta do curso na coorte.',
      'nps', 'Promotores (9–10) menos detratores (0–6), sobre as respostas de pesquisas de pessoas da coorte. N/D abaixo de 5 respostas.',
      'custos', 'Institucionais por coorte, sem rateio por curso. Custo por matrícula = investimento ÷ ingressantes atribuídos a campanha. N/D sem custo lançado ou sem base.'),
    'atendimento', privado.atendimento_captacao(v_ies, v_dias),
    'privacidade', 'Só números agregados. Nenhum dado pessoal, identificador de pessoa ou texto livre.');
end $$;

revoke execute on function privado.somar_dias_uteis(timestamptz, int), privado.atendimento_captacao(bigint, int) from public, anon, authenticated;
revoke execute on all functions in schema public from public, anon;
select privado.conceder_publico();

commit;
