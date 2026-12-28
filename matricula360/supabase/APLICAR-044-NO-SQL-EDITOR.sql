-- Matrícula 360° — migração 44: coach ao vivo (versão 1 determinística; versão 2 com IA travada para ativação futura).
-- Para o SQL Editor do projeto jbimijcvvekomovodfze. Requer as migrações anteriores (até a 043).
-- CONFIRA o projeto na URL antes de executar. Idempotente. Transação única. A última linha deve ser commit;
begin;
-- Matrícula 360° — migração 44: coach ao vivo (versão 1, determinística).
--   * O atendente cola a mensagem do candidato; o sistema identifica a objeção por um léxico de termos e pelas frases-gatilho dos
--     scripts, e devolve até 3 scripts da biblioteca (migração 40) já preenchidos com o nome, o curso e a instituição.
--   * Alertas de contexto: pedido de descadastro ou desistência (não insistir), sinal de compra (parar de argumentar e avançar),
--     pedido de desconto (limite do curso), canal com descadastro, objeções abertas, documentos pendentes e bolsas vigentes.
--   * Sem IA, sem serviço externo, sem custo. O texto da mensagem não é guardado: o registro tem só categorias, termos do léxico,
--     scripts sugeridos e o escolhido (minimização, LGPD art. 6º, III [Não verificado: enquadramento a validar com o DPO]).
--   * O agente comercial (chave com escopo agente) recebe a mesma análise, só com scripts aprovados e canal WhatsApp.
--   * Versão 2 (IA) fica preparada e travada: ies.coach_ia_ativo com restrição que impede ligar. Ligar exige nova migração,
--     autorização formal e provedor contratado.
-- Idempotente.

insert into public.matriz_permissoes(operacao, modulo, descricao, papeis, abrangencia_minima, rpc) values
  ('coach.usar', 'CRM Educacional', 'Coach ao vivo: sugestões de resposta durante o atendimento', array['gestor','coordenador','comercial'], 'curso', 'rpc_coach')
on conflict (operacao) do update set modulo = excluded.modulo, descricao = excluded.descricao, papeis = excluded.papeis,
  abrangencia_minima = excluded.abrangencia_minima, rpc = excluded.rpc;

-- ---------------------------------------------------------------- versão 2 (IA): preparada e travada
alter table public.ies add column if not exists coach_ia_ativo boolean not null default false;
do $$ begin
  alter table public.ies drop constraint if exists ies_coach_ia_desligado;
  alter table public.ies add constraint ies_coach_ia_desligado check (not coach_ia_ativo);
end $$;

-- ---------------------------------------------------------------- normalização
-- Minúsculas, sem acento, só letras, dígitos e %, espaços simples. Sem extensões (unaccent, pg_trgm).
create or replace function privado.normalizar(p text) returns text
language sql immutable set search_path = '' as $$
  select trim(regexp_replace(translate(lower(coalesce(p, '')), 'áàâãäéèêëíìîïóòôõöúùûüçñ', 'aaaaaeeeeiiiiooooouuuucn'), '[^a-z0-9%]+', ' ', 'g'))
$$;

-- ---------------------------------------------------------------- léxico
-- Termo casa quando começa numa fronteira de palavra (prefixo): "barat" casa "barato" e "baratinho".
-- ies_id nulo = léxico padrão; a instituição pode acrescentar termos ou zerar o peso de um termo padrão.
create table if not exists public.coach_termos (
  id bigint generated always as identity primary key,
  ies_id bigint references public.ies(id),
  categoria text not null check (categoria in ('preco','horario','distancia','documentacao','concorrencia','credibilidade','tempo','familia','outra',
    'vou_pensar','financiamento','ead_qualidade','empregabilidade','sinal_compra','desistencia','desconto')),
  termo text not null check (termo ~ '^[a-z0-9][a-z0-9 ]{1,58}[a-z0-9]$'),
  peso int not null check (peso between 0 and 5),
  criado_por uuid references public.usuarios(id),
  criado_em timestamptz not null default now()
);
create unique index if not exists coach_termos_unico on public.coach_termos(coalesce(ies_id, 0), categoria, termo);
create index if not exists coach_termos_ies on public.coach_termos(ies_id);
create index if not exists coach_termos_criado_por on public.coach_termos(criado_por);

insert into public.coach_termos(ies_id, categoria, termo, peso)
select null, x.c, x.t, x.p from (values
  ('preco','caro',5),('preco','barat',4),('preco','valor',3),('preco','preco',4),('preco','mensalidade',3),('preco','puxado',4),('preco','salgado',4),
  ('preco','pesado',3),('preco','dinheiro',3),('preco','pagar',2),('preco','custa',3),('preco','custo',3),('preco','desconto',3),('preco','orcamento',4),
  ('preco','apertad',3),('preco','desempregad',3),('preco','nao cabe',4),('preco','grana',3),('preco','condicao',2),
  ('financiamento','fies',5),('financiamento','prouni',5),('financiamento','bolsa',4),('financiamento','financ',5),('financiamento','parcel',3),
  ('financiamento','credito',3),('financiamento','perder o emprego',5),('financiamento','nao conseguir pagar',5),('financiamento','medo de nao',2),
  ('horario','horario',5),('horario','trabalh',3),('horario','turno',3),('horario','plantao',5),('horario','escala',4),('horario','12x36',5),
  ('horario','noite',2),('horario','manha',2),('horario','saio tarde',5),('horario','expediente',4),('horario','nao tenho tempo',4),
  ('tempo','proximo semestre',5),('tempo','semestre que vem',5),('tempo','ano que vem',5),('tempo','mais pra frente',4),('tempo','mais para frente',4),
  ('tempo','nao e o momento',5),('tempo','agora nao',3),('tempo','depois',2),('tempo','momento',2),
  ('distancia','longe',5),('distancia','distan',3),('distancia','transporte',4),('distancia','onibus',4),('distancia','outra cidade',5),
  ('distancia','deslocamento',4),('distancia','conducao',4),('distancia','passagem',3),('distancia','perto',2),('distancia','moro em',2),
  ('documentacao','document',5),('documentacao','certificado',5),('documentacao','historico',5),('documentacao','anexar',4),('documentacao','anexo',3),
  ('documentacao','cpf',3),('documentacao','comprovante',4),('documentacao','nao consigo enviar',5),('documentacao','upload',4),('documentacao','ensino medio',3),
  ('concorrencia','outra faculdade',5),('concorrencia','outra instituicao',5),('concorrencia','concorrente',5),('concorrencia','a outra',3),
  ('concorrencia','na outra',4),('concorrencia','inscrevi em outra',5),('concorrencia','mais famosa',4),('concorrencia','mais conhecida',4),
  ('concorrencia','federal',3),('concorrencia','publica',2),
  ('credibilidade','mec',5),('credibilidade','reconhecid',4),('credibilidade','confiavel',5),('credibilidade','confianca',4),('credibilidade','nunca ouvi',5),
  ('credibilidade','nao conheco',4),('credibilidade','diploma vale',5),('credibilidade','autorizad',4),('credibilidade','golpe',5),
  ('credibilidade','reclame aqui',4),('credibilidade','reclamac',3),('credibilidade','avaliac',2),
  ('familia','meu pai',5),('familia','minha mae',5),('familia','meus pais',5),('familia','minha esposa',5),('familia','meu marido',5),
  ('familia','minha mulher',4),('familia','meu esposo',5),('familia','familia',4),('familia','responsavel',3),('familia','falar com',2),
  ('familia','ver com',2),('familia','consultar',3),('familia','empresa vai pagar',4),('familia','em casa',2),('familia','de casa',2),
  ('vou_pensar','vou pensar',5),('vou_pensar','vou analisar',5),('vou_pensar','depois eu vejo',5),('vou_pensar','te dou um retorno',5),
  ('vou_pensar','dou retorno',4),('vou_pensar','te retorno',4),('vou_pensar','deixa eu ver',4),('vou_pensar','vou ver',3),('vou_pensar','vou avaliar',4),
  ('vou_pensar','refletir',4),('vou_pensar','pensando',3),
  ('ead_qualidade','ead',4),('ead_qualidade','a distancia',5),('ead_qualidade','online',4),('ead_qualidade','disciplina',3),('ead_qualidade','me perder',4),
  ('ead_qualidade','presencial',2),('ead_qualidade','semipresencial',3),('ead_qualidade','virtual',3),('ead_qualidade','aula gravada',4),
  ('ead_qualidade','video aula',3),('ead_qualidade','videoaula',3),
  ('empregabilidade','emprego',4),('empregabilidade','mercado',5),('empregabilidade','salario',5),('empregabilidade','quanto ganha',5),
  ('empregabilidade','da dinheiro',4),('empregabilidade','carreira',4),('empregabilidade','estagio',4),('empregabilidade','vaga',2),
  ('empregabilidade','oab',4),('empregabilidade','concurso',3),('empregabilidade','trabalhar na area',5),('empregabilidade','vale a pena',3),
  ('empregabilidade','profissao',3),
  ('outra','transfer',4),('outra','aproveit',4),('outra','ja fiz faculdade',5),('outra','parei de estudar',5),('outra','medo de reprovar',5),
  ('outra','matematica',3),('outra','acompanhar',3),('outra','faz tempo que',3),('outra','segunda graduacao',4),('outra','falar mal',4),
  ('outra','uma estrela',4),('outra','vou postar',3),
  ('sinal_compra','quero me matricular',5),('sinal_compra','como faco para me matricular',5),('sinal_compra','como faco pra me matricular',5),
  ('sinal_compra','como faco a matricula',5),('sinal_compra','como me matriculo',5),('sinal_compra','quero fazer a matricula',5),
  ('sinal_compra','quero fazer minha matricula',5),('sinal_compra','proximo passo',4),('sinal_compra','manda o link',5),('sinal_compra','onde assino',5),
  ('sinal_compra','quero fechar',5),('sinal_compra','vamos fechar',5),('sinal_compra','pode fazer minha',4),('sinal_compra','fechado',3),
  ('sinal_compra','como pago',4),('sinal_compra','como faco o pagamento',4),('sinal_compra','quero garantir',4),('sinal_compra','garantir minha vaga',5),
  ('sinal_compra','quero a vaga',4),
  ('desistencia','nao quero mais',5),('desistencia','pare de mandar',5),('desistencia','para de mandar',5),('desistencia','parem de mandar',5),
  ('desistencia','sair da lista',5),('desistencia','me tira da lista',5),('desistencia','me tire da lista',5),('desistencia','nao me mande',5),
  ('desistencia','nao mande mais',5),('desistencia','descadastr',5),('desistencia','nao tenho mais interesse',5),('desistencia','perdi o interesse',5),
  ('desistencia','nao tenho interesse',5),('desistencia','desisti',4),('desistencia','nao me ligue',5),('desistencia','para de ligar',5),
  ('desistencia','pare de ligar',5),('desistencia','spam',3),
  ('desconto','desconto',5),('desconto','abatimento',5),('desconto','faz por menos',5),('desconto','melhorar o valor',5),('desconto','melhora o valor',5),
  ('desconto','melhorar o preco',5),('desconto','consegue menos',4),('desconto','tem como melhorar',4),('desconto','baixar o valor',4)
) as x(c, t, p)
on conflict (coalesce(ies_id, 0), categoria, termo) do nothing;

-- ---------------------------------------------------------------- registro (sem o texto da mensagem)
create table if not exists public.coach_sugestoes (
  id bigint generated always as identity primary key,
  ies_id bigint not null references public.ies(id),
  oportunidade_id bigint not null references public.oportunidades(id),
  usuario_id uuid references public.usuarios(id),
  autor text not null default 'equipe' check (autor in ('equipe','agente')),
  canal text not null check (canal in ('whatsapp','telefone','presencial')),
  categorias text[] not null default '{}',
  termos text[] not null default '{}',
  alertas text[] not null default '{}',
  scripts bigint[] not null default '{}',
  manual boolean not null default false,
  script_escolhido bigint references public.scripts_venda(id),
  uso_id bigint references public.scripts_usos(id),
  escolhido_em timestamptz,
  em timestamptz not null default now()
);
create index if not exists coach_sug_ies_em on public.coach_sugestoes(ies_id, em);
create index if not exists coach_sug_op on public.coach_sugestoes(oportunidade_id);
create index if not exists coach_sug_usuario on public.coach_sugestoes(usuario_id, em);
create index if not exists coach_sug_script on public.coach_sugestoes(script_escolhido);
create index if not exists coach_sug_uso on public.coach_sugestoes(uso_id);
do $$ declare t text; begin
  foreach t in array array['coach_termos','coach_sugestoes'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'privado' and p.proname = 'mfa_ok') then
      execute format('drop policy if exists mfa_obrigatorio on public.%I; create policy mfa_obrigatorio on public.%I as restrictive for all to authenticated using ((select privado.mfa_ok()))', t, t);
    end if;
  end loop;
end $$;

-- ---------------------------------------------------------------- análise
-- Pontos por categoria: soma dos pesos dos termos encontrados. O termo da instituição substitui o padrão (peso 0 desliga).
create or replace function privado.coach_categorias(p_ies bigint, p_msg text)
returns table(categoria text, pontos int, termos text[])
language sql stable security definer set search_path = '' as $$
  with lex as (
    select distinct on (t.categoria, t.termo) t.categoria, t.termo, t.peso
      from public.coach_termos t where t.ies_id = p_ies or t.ies_id is null
     order by t.categoria, t.termo, t.ies_id nulls last)
  select l.categoria, sum(l.peso)::int, array_agg(l.termo order by l.peso desc, l.termo)
    from lex l where l.peso > 0 and (' ' || p_msg) like ('% ' || l.termo || '%')
   group by l.categoria
$$;

-- Núcleo comum à equipe e ao agente. p_aprovados: só scripts aprovados (agente). Devolve a resposta e registra a sugestão.
create or replace function privado.coach_nucleo(p_op bigint, p_mensagem text, p_canal text, p_categoria text, p_aprovados boolean, p_autor text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.oportunidades; c public.cursos; p public.pessoas; v_msg text; v_prod text; v_cats jsonb; v_sug jsonb; v_alertas jsonb := '[]'::jsonb;
  v_ids bigint[]; v_tipos text[] := '{}'; v_id bigint; v_desist int; v_compra int; v_desc int; v_melhor int; v_pct numeric; v_lim numeric;
  v_contexto jsonb; v_termos text[];
  categorias_objecao constant text[] := array['preco','horario','distancia','documentacao','concorrencia','credibilidade','tempo','familia','outra',
    'vou_pensar','financiamento','ead_qualidade','empregabilidade'];
  vazias constant text[] := array['estou','tenho','agora','ainda','outra','outro','fazer','sobre','quero','depois','muito','minha','nossa','vamos','porque',
    'quando','entao','tambem','mesmo','assim','sempre','nunca','todos','todas','coisa','preciso','posso','consigo','seria','achei','fiquei','gente','voces','vale'];
begin
  if p_canal not in ('whatsapp','telefone','presencial') then raise exception 'Canal: whatsapp, telefone ou presencial' using errcode = '22023'; end if;
  if length(coalesce(trim(p_mensagem), '')) not between 2 and 2000 then raise exception 'Cole a mensagem do candidato (2 a 2000 caracteres)' using errcode = '22023'; end if;
  if p_categoria is not null and not (p_categoria = any (categorias_objecao)) then raise exception 'Categoria de objeção inválida' using errcode = '22023'; end if;
  select * into o from public.oportunidades where id = p_op;
  select * into c from public.cursos where id = o.curso_id;
  select * into p from public.pessoas where id = o.pessoa_id;
  v_msg := privado.normalizar(p_mensagem);
  v_prod := case when o.forma_ingresso = 'pos_graduacao' then 'pos' when c.modalidade = 'ead' then 'graduacao_ead'
                 when c.modalidade = 'semipresencial' then 'semipresencial' else 'graduacao_presencial' end;

  -- categorias detectadas (objeções e intenções especiais)
  select coalesce(jsonb_agg(jsonb_build_object('categoria', x.categoria, 'pontos', x.pontos, 'termos', to_jsonb(x.termos)) order by x.pontos desc, x.categoria), '[]'::jsonb),
         coalesce(max(x.pontos) filter (where x.categoria = 'desistencia'), 0), coalesce(max(x.pontos) filter (where x.categoria = 'sinal_compra'), 0),
         coalesce(max(x.pontos) filter (where x.categoria = 'desconto'), 0), coalesce(max(x.pontos) filter (where x.categoria = any (categorias_objecao)), 0)
    into v_cats, v_desist, v_compra, v_desc, v_melhor
    from privado.coach_categorias(o.ies_id, v_msg) x;
  select coalesce(array_agg(distinct t order by t), '{}') into v_termos from jsonb_array_elements(v_cats) e, jsonb_array_elements_text(e->'termos') t;
  v_pct := nullif(substring(v_msg from '(\d{1,3}) ?(?:%|por ?cento)'), '')::numeric;
  if v_pct is not null then v_desc := greatest(v_desc, 5); end if;

  -- alertas
  if v_desist >= 4 then
    v_tipos := v_tipos || 'desistencia'::text;
    v_alertas := v_alertas || jsonb_build_object('tipo', 'desistencia', 'nivel', 'critico',
      'mensagem', 'O candidato pediu para parar o contato ou disse que desistiu. Não insista nem argumente: agradeça, confirme o pedido e registre o descadastro do canal na ficha.');
  end if;
  if v_compra >= 4 then
    v_tipos := v_tipos || 'sinal_compra'::text;
    v_alertas := v_alertas || jsonb_build_object('tipo', 'sinal_compra', 'nivel', 'atencao',
      'mensagem', 'Sinal de compra: pare de argumentar. Confirme curso e turno e conduza para o próximo passo da matrícula.',
      'proxima_acao', privado.proxima_acao(o.id));
  end if;
  if v_desc >= 4 then
    v_lim := case when p_autor = 'agente' then privado.autonomia_agente(o.ies_id, c.id) else c.desconto_max_pct end;
    v_tipos := v_tipos || 'desconto'::text;
    v_alertas := v_alertas || jsonb_build_object('tipo', 'desconto', 'nivel', case when v_pct > v_lim then 'critico' else 'atencao' end,
      'limite_pct', v_lim, 'pedido_pct', v_pct,
      'mensagem', case when v_pct > v_lim then format('O candidato fala em %s%%, acima do limite de %s%% para este curso. Não prometa: registre a proposta, que vai para aprovação do gestor.', v_pct, v_lim)
                       else format('Pedido de desconto: o limite para este curso é %s%%. Investigue o motivo antes de oferecer condição; acima do limite, só com aprovação do gestor.', v_lim) end);
  end if;
  if (p_canal = 'whatsapp' and p.optout_whatsapp) or (p_canal = 'telefone' and p.optout_telefone) then
    v_tipos := v_tipos || 'canal_descadastrado'::text;
    v_alertas := v_alertas || jsonb_build_object('tipo', 'canal_descadastrado', 'nivel', 'critico',
      'mensagem', 'Este candidato pediu descadastro neste canal. Só responda se ele mesmo procurou a instituição, e sem oferta ativa.');
  end if;

  -- scripts: pontos da categoria + frases-gatilho contidas na mensagem + palavras dos gatilhos + bônus pela taxa de superação
  -- pedido de desconto também conta como objeção de preço
  with cat as (
    select k categoria, sum(n)::int pontos from (
      select e->>'categoria' k, (e->>'pontos')::int n from jsonb_array_elements(v_cats) e
      union all select 'preco', v_desc where v_desc >= 4) z group by k),
  base as (
    select s.*, coalesce(cat.pontos, 0) p_cat,
      (select count(*) from unnest(s.gatilhos) g where left(g, 1) <> '(' and length(privado.normalizar(g)) >= 5
          and (' ' || v_msg || ' ') like ('% ' || privado.normalizar(g) || ' %'))::int frases,
      (select least(3, count(distinct w)) from unnest(s.gatilhos) g, regexp_split_to_table(privado.normalizar(g), ' ') w
        where left(g, 1) <> '(' and length(w) >= 5 and not (w = any (vazias)) and (' ' || v_msg || ' ') like ('% ' || w || ' %'))::int palavras,
      exists (select 1 from unnest(s.gatilhos) g where left(g, 1) <> '(') responde_mensagem,
      (select count(*) filter (where u.resultado = 'superada')::numeric / nullif(count(*) filter (where u.resultado <> 'pendente'), 0)
         from public.scripts_usos u where u.script_id = s.id) taxa,
      (select count(*) filter (where u.resultado <> 'pendente') from public.scripts_usos u where u.script_id = s.id) fechados
      from public.scripts_venda s left join cat on cat.categoria = s.categoria
     where s.ies_id = o.ies_id and s.ativo and p_canal = any (s.canais) and ('todos' = any (s.produtos) or v_prod = any (s.produtos))
       and (not p_aprovados or s.aprovado_em is not null)
       and (p_categoria is null or s.categoria = p_categoria)),
  pont as (
    select b.*, b.p_cat + 6 * b.frases + b.palavras + case when b.fechados >= 3 then round(2 * coalesce(b.taxa, 0))::int else 0 end total
      from base b where p_categoria is not null or (b.responde_mensagem and (b.p_cat > 0 or b.frases > 0))),
  rank as (
    select pt.*, row_number() over (partition by pt.categoria order by pt.total desc, (pt.aprovado_em is not null) desc, pt.id) rc from pont pt),
  top3 as (
    select r.* from rank r
     where r.rc <= 2 and (p_categoria is not null or r.total >= 3)
       -- desistência ou sinal de compra mais forte que a objeção: não sugere argumento
       and (p_categoria is not null or (v_desist < 4 and v_compra <= v_melhor))
     order by r.total desc, (r.aprovado_em is not null) desc, r.id limit 3)
  select coalesce(jsonb_agg(jsonb_build_object(
      'script_id', t.id, 'codigo', t.codigo, 'categoria', t.categoria, 'titulo', t.titulo, 'aprovado', t.aprovado_em is not null,
      'pontos', t.total,
      'confianca', case when t.frases > 0 or t.total >= 10 then 'alta' when t.total >= 6 then 'media' else 'baixa' end,
      'motivos', to_jsonb(array_remove(array[
          case when t.frases > 0 then format('%s frase(s) típica(s) do script na mensagem', t.frases) end,
          case when t.p_cat > 0 then format('termos de %s', replace(t.categoria, '_', ' ')) end,
          case when t.fechados >= 3 then format('%s%% de superação em %s uso(s)', round(100 * coalesce(t.taxa, 0)), t.fechados) end,
          case when p_categoria is not null then 'categoria escolhida pelo atendente' end], null)),
      'objetivo', t.objetivo,
      'acolhimento', privado.render(t.acolhimento, o.id),
      'perguntas', (select coalesce(jsonb_agg(privado.render(q, o.id)), '[]'::jsonb) from unnest(t.perguntas) q),
      'resposta', privado.render(t.resposta, o.id),
      'evidencias', t.evidencias,
      'avanco', privado.render(t.avanco, o.id),
      'evitar', t.evitar,
      'texto', privado.render(concat_ws(chr(10) || chr(10), t.acolhimento, t.resposta, t.avanco), o.id))
      order by t.total desc, (t.aprovado_em is not null) desc, t.id), '[]'::jsonb),
    coalesce(array_agg(t.id order by t.total desc, (t.aprovado_em is not null) desc, t.id), '{}')
    into v_sug, v_ids
    from top3 t;

  if jsonb_array_length(v_sug) = 0 and v_desist < 4 and v_compra < 4 then v_tipos := v_tipos || 'sem_correspondencia'::text; end if;

  v_contexto := jsonb_build_object(
    'etapa', o.etapa,
    'curso', c.nome || ' · ' || c.turno, 'modalidade', c.modalidade, 'produto', v_prod,
    'desconto_max_pct', case when p_autor = 'agente' then privado.autonomia_agente(o.ies_id, c.id) else c.desconto_max_pct end,
    'objecoes_abertas', (select coalesce(jsonb_agg(distinct j.categoria), '[]'::jsonb) from public.objecoes j where j.oportunidade_id = o.id and j.status = 'aberta'),
    'documentos', case when o.etapa in ('inscrito','pre_matricula','matricula_comercial') then privado.docs_resumo(o.id) end,
    'proxima_acao', privado.proxima_acao(o.id),
    'bolsas', (select coalesce(jsonb_agg(jsonb_build_object('nome', b.nome, 'tipo', b.tipo, 'percentual_max', b.percentual_max) order by b.nome), '[]'::jsonb)
                 from public.programas_bolsa b where b.ies_id = o.ies_id and b.ativo and (b.validade_ate is null or b.validade_ate >= current_date)
                  and (b.cursos is null or o.curso_id = any (b.cursos))),
    'descadastro', jsonb_build_object('whatsapp', p.optout_whatsapp, 'email', p.optout_email, 'telefone', p.optout_telefone));

  insert into public.coach_sugestoes(ies_id, oportunidade_id, usuario_id, autor, canal, categorias, termos, alertas, scripts, manual)
  values (o.ies_id, o.id, case when p_autor = 'equipe' then (select auth.uid()) end, p_autor, p_canal,
          coalesce((select array_agg(e->>'categoria' order by (e->>'pontos')::int desc, e->>'categoria') from jsonb_array_elements(v_cats) e), '{}'),
          v_termos, v_tipos, v_ids, p_categoria is not null)
  returning id into v_id;
  if random() < 0.01 then delete from public.coach_sugestoes where em < now() - interval '180 days'; end if;

  return jsonb_build_object(
    'sugestao_id', v_id, 'canal', p_canal, 'versao', 'v1-deterministica',
    'categorias', v_cats,
    'sugestoes', v_sug,
    'alertas', v_alertas,
    'sem_correspondencia', 'sem_correspondencia' = any (v_tipos),
    'categorias_disponiveis', case when jsonb_array_length(v_sug) = 0 then to_jsonb(categorias_objecao) end,
    'contexto', v_contexto,
    'regra', 'Sugestão, não decisão: adapte ao tom da conversa, confirme dados na ficha oficial do curso e não prometa condição fora da sua autonomia.',
    'ia', jsonb_build_object('disponivel', false, 'ativo', false,
      'motivo', 'Versão 2 (IA) depende de autorização formal e de provedor contratado; ativação futura.'));
end $$;

-- ---------------------------------------------------------------- equipe
create or replace function public.rpc_coach(p_op bigint, p_mensagem text, p_canal text default 'whatsapp', p_categoria text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.oportunidades;
begin
  o := privado.carregar_op(p_op, array['comercial','gestor','coordenador']);
  if (select count(*) from public.coach_sugestoes where usuario_id = (select auth.uid()) and em > now() - interval '1 minute') >= 60 then
    perform privado.erro_http(429, '54000', 'Muitas consultas ao coach em um minuto: aguarde um pouco');
  end if;
  return privado.coach_nucleo(o.id, p_mensagem, coalesce(p_canal, 'whatsapp'), nullif(p_categoria, ''), false, 'equipe');
end $$;

-- Usa o script sugerido: registra o uso (e a objeção) pela rotina da biblioteca e liga à sugestão.
create or replace function public.rpc_coach_usar(p_sugestao bigint, p_script bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare g public.coach_sugestoes; r jsonb;
begin
  perform privado.exigir_usuario();
  select * into g from public.coach_sugestoes where id = p_sugestao for update;
  if not found or g.autor <> 'equipe' or g.usuario_id is distinct from (select auth.uid()) then perform privado.erro_http(404, 'P0002', 'Sugestão não encontrada'); end if;
  r := public.rpc_usar_script(g.oportunidade_id, p_script);
  update public.coach_sugestoes set script_escolhido = p_script, uso_id = (r->>'uso_id')::bigint, escolhido_em = now() where id = g.id;
  return r || jsonb_build_object('sugestao_id', g.id);
end $$;

-- Painel do gestor: uso do coach, categorias mais frequentes e mensagens sem script correspondente (lacuna na biblioteca).
create or replace function public.rpc_coach_resumo(p_ies bigint, p_dias int default 30)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_dias int := least(greatest(coalesce(p_dias, 30), 1), 180);
begin
  perform privado.autorizar(p_ies, 'scripts.gerir');
  return (with g as (select * from public.coach_sugestoes where ies_id = p_ies and em > now() - make_interval(days => v_dias))
  select jsonb_build_object(
    'dias', v_dias,
    'consultas', count(*),
    'equipe', count(*) filter (where autor = 'equipe'),
    'agente', count(*) filter (where autor = 'agente'),
    'com_sugestao', count(*) filter (where cardinality(scripts) > 0),
    'sem_correspondencia', count(*) filter (where 'sem_correspondencia' = any (alertas)),
    'escolhidas', count(*) filter (where script_escolhido is not null),
    'taxa_uso_pct', round(100.0 * count(*) filter (where script_escolhido is not null) / nullif(count(*) filter (where cardinality(scripts) > 0), 0), 1),
    'alertas', jsonb_build_object('desistencia', count(*) filter (where 'desistencia' = any (alertas)),
                                  'sinal_compra', count(*) filter (where 'sinal_compra' = any (alertas)),
                                  'desconto', count(*) filter (where 'desconto' = any (alertas)),
                                  'canal_descadastrado', count(*) filter (where 'canal_descadastrado' = any (alertas))),
    'por_categoria', (select coalesce(jsonb_agg(jsonb_build_object('categoria', k, 'consultas', n, 'escolhidas', e) order by n desc, k), '[]'::jsonb)
                        from (select g2.categorias[1] k, count(*) n, count(*) filter (where g2.script_escolhido is not null) e from g g2
                               where cardinality(g2.categorias) > 0 group by 1) z),
    'scripts', (select coalesce(jsonb_agg(jsonb_build_object('script_id', s.id, 'titulo', s.titulo, 'categoria', s.categoria, 'sugerido', z.sug, 'escolhido', z.esc)
                   order by z.esc desc, z.sug desc) filter (where s.id is not null), '[]'::jsonb)
                  from (select x sid, count(*) sug, count(*) filter (where g3.script_escolhido = x) esc from g g3, unnest(g3.scripts) x group by x
                         order by 3 desc, 2 desc limit 10) z join public.scripts_venda s on s.id = z.sid),
    'termos_proprios', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'categoria', t.categoria, 'termo', t.termo, 'peso', t.peso) order by t.categoria, t.termo), '[]'::jsonb)
                          from public.coach_termos t where t.ies_id = p_ies),
    'termos_padrao', (select count(*) from public.coach_termos where ies_id is null),
    'ia', jsonb_build_object('disponivel', false, 'ativo', (select coach_ia_ativo from public.ies where id = p_ies),
      'motivo', 'Versão 2 (IA) depende de autorização formal e de provedor contratado; ativação futura.'))
  from g);
end $$;

-- Ajuste do léxico pela instituição: acrescenta termo, muda o peso (0 desliga um termo padrão) ou remove (p_peso nulo).
create or replace function public.rpc_coach_termo(p_ies bigint, p_categoria text, p_termo text, p_peso int default 3)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_termo text := privado.normalizar(p_termo); v_id bigint;
begin
  perform privado.autorizar(p_ies, 'scripts.gerir');
  if p_categoria not in ('preco','horario','distancia','documentacao','concorrencia','credibilidade','tempo','familia','outra','vou_pensar','financiamento',
                         'ead_qualidade','empregabilidade','sinal_compra','desistencia','desconto') then raise exception 'Categoria inválida' using errcode = '22023'; end if;
  if v_termo !~ '^[a-z0-9][a-z0-9 ]{1,58}[a-z0-9]$' then raise exception 'Termo com 3 a 60 letras ou números' using errcode = '22023'; end if;
  if p_peso is null then
    delete from public.coach_termos where ies_id = p_ies and categoria = p_categoria and termo = v_termo returning id into v_id;
    perform privado.auditar(p_ies, 'coach.termo_remover', 'ies', p_ies::text, jsonb_build_object('categoria', p_categoria, 'termo', v_termo));
    return jsonb_build_object('removido', v_id is not null, 'termo', v_termo);
  end if;
  if p_peso not between 0 and 5 then raise exception 'Peso de 0 a 5 (0 desliga o termo)' using errcode = '22023'; end if;
  if (select count(*) from public.coach_termos where ies_id = p_ies) >= 300 then raise exception 'Limite de 300 termos próprios' using errcode = '22023'; end if;
  insert into public.coach_termos(ies_id, categoria, termo, peso, criado_por) values (p_ies, p_categoria, v_termo, p_peso, (select auth.uid()))
  on conflict (coalesce(ies_id, 0), categoria, termo) do update set peso = excluded.peso, criado_por = excluded.criado_por, criado_em = now()
  returning id into v_id;
  perform privado.auditar(p_ies, 'coach.termo_salvar', 'ies', p_ies::text, jsonb_build_object('categoria', p_categoria, 'termo', v_termo, 'peso', p_peso));
  return jsonb_build_object('id', v_id, 'termo', v_termo, 'peso', p_peso);
end $$;

-- Versão 2 (IA): desligar é sempre possível; ligar é recusado nesta versão.
create or replace function public.rpc_coach_ia(p_ies bigint, p_ativo boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform privado.autorizar(p_ies, 'agente.configurar');
  if coalesce(p_ativo, false) then
    perform privado.erro_http(409, '0A000', 'Versão 2 (IA) depende de autorização formal e de provedor contratado; ativação futura.');
  end if;
  update public.ies set coach_ia_ativo = false where id = p_ies;
  return jsonb_build_object('ativo', false);
end $$;

-- ---------------------------------------------------------------- agente comercial
create or replace function public.rpc_api_coach(p_chave text, p_op bigint, p_mensagem text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ies bigint := privado.api_ies(p_chave, 'agente', 'coach'); o public.oportunidades;
begin
  o := privado.api_op(v_ies, p_op);
  return privado.coach_nucleo(o.id, p_mensagem, 'whatsapp', null, true, 'agente')
    || jsonb_build_object('regra', 'Use só os scripts devolvidos aqui e a ficha oficial do curso. Diante de desistência, pare; diante de pedido acima da autonomia, transfira para a equipe.');
end $$;

revoke execute on function privado.normalizar(text), privado.coach_categorias(bigint, text),
  privado.coach_nucleo(bigint, text, text, text, boolean, text) from public, anon, authenticated;
revoke execute on all functions in schema public from public, anon;
grant execute on function public.rpc_coach(bigint, text, text, text), public.rpc_coach_usar(bigint, bigint), public.rpc_coach_resumo(bigint, int),
  public.rpc_coach_termo(bigint, text, text, int), public.rpc_coach_ia(bigint, boolean) to authenticated;
select privado.conceder_publico();

commit;
