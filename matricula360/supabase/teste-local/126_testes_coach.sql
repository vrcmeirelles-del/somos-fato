-- Testes da migração 44: coach ao vivo (versão 1, determinística) e versão 2 travada.
\set ON_ERROR_STOP on
reset role;
create temp table co (chave text primary key, v text);
grant all on co to anon, authenticated;
insert into co select 'op', id::text from public.oportunidades o where ies_id = 1 and etapa in ('novo','contato','inscrito') and responsavel_id = teste.id('comercial_a')
  and forma_ingresso <> 'pos_graduacao' order by id limit 1;
insert into co select 'pessoa', pessoa_id::text from public.oportunidades where id = (select v::bigint from co where chave = 'op');
update public.pessoas set optout_whatsapp = false, optout_telefone = false where id = (select v::bigint from co where chave = 'pessoa');

select teste.ok(privado.normalizar('  Não É  CARO, né?! 50%  ') = 'nao e caro ne 50%', 'normalização: minúsculas, sem acento, sem pontuação');
select teste.ok((select count(*) >= 150 and count(distinct categoria) = 16 from public.coach_termos where ies_id is null), 'léxico padrão nas 16 categorias');
select teste.ok(not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'coach_sugestoes'
                              and (column_name like '%mensag%' or column_name like '%texto%')), 'registro do coach não guarda o texto da mensagem');
select teste.erro('update public.ies set coach_ia_ativo = true where id = 1', '23514', 'versão 2 (IA) travada no banco: nem atualização direta liga');

-- acesso
set role anon;
select set_config('request.jwt.claim.sub', '', false);
select teste.erro(format('select public.rpc_coach(%s, %L)', (select v from co where chave = 'op'), 'achei caro'), '42501', 'anônimo não usa o coach');
set role authenticated;
select set_config('request.jwt.claims', '', false);
select set_config('request.jwt.claim.sub', teste.id('comercial_b')::text, false);
select teste.erro(format('select public.rpc_coach(%s, %L)', (select v from co where chave = 'op'), 'achei caro'), 'P0002', 'outra IES não vê a oportunidade');
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
select teste.erro(format('select public.rpc_coach(%s, %L)', (select v from co where chave = 'op'), ' '), '22023', 'mensagem vazia recusada');
select teste.erro(format('select public.rpc_coach(%s, %L, %L)', (select v from co where chave = 'op'), 'achei caro', 'sinal_de_fumaca'), '22023', 'canal inválido recusado');
select teste.erro(format('select public.rpc_coach(%s, %L, %L, %L)', (select v from co where chave = 'op'), 'achei caro', 'whatsapp', 'astrologia'), '22023', 'categoria inválida recusada');

-- detecção
insert into co select 'caro', public.rpc_coach((select v::bigint from co where chave = 'op'), 'Achei muito caro, não esperava esse valor')::text;
select teste.ok((select r->'sugestoes'->0->>'codigo' = 'preco-caro' and r->'sugestoes'->0->>'confianca' = 'alta' and r->'categorias'->0->>'categoria' = 'preco'
                   and r->'sugestoes'->0->>'texto' not like '%{{%' and jsonb_array_length(r->'sugestoes') between 1 and 3
                   from (select v::jsonb r from co where chave = 'caro') x), 'preço: script "está caro" no topo, com confiança alta e nome preenchido');
select teste.ok((select (r->'ia'->>'disponivel')::boolean = false and r->>'versao' = 'v1-deterministica' and r->'contexto' ? 'proxima_acao'
                   and r->'contexto' ? 'bolsas' and r->'contexto' ? 'desconto_max_pct' from (select v::jsonb r from co where chave = 'caro') x),
  'resposta traz contexto (próxima ação, bolsas, limite) e IA indisponível');
select teste.ok(public.rpc_coach((select v::bigint from co where chave = 'op'), 'Vou pensar e te dou um retorno')->'sugestoes'->0->>'codigo' = 'vou-pensar', '"vou pensar" reconhecido');
select teste.ok(public.rpc_coach((select v::bigint from co where chave = 'op'), 'Trabalho de plantão 12x36')->'sugestoes'->0->>'codigo' = 'horario-plantao', 'plantão reconhecido');
select teste.ok(public.rpc_coach((select v::bigint from co where chave = 'op'), 'Esse curso é reconhecido pelo MEC?')->'sugestoes'->0->>'codigo' = 'credibilidade-reconhecido', 'MEC reconhecido');
select teste.ok(public.rpc_coach((select v::bigint from co where chave = 'op'), 'Só consigo fazer com FIES ou Prouni')->'sugestoes'->0->>'codigo' = 'fin-depende-fies', 'FIES e Prouni reconhecidos');
select teste.ok((select bool_and(s->>'codigo' <> 'pos-vale-a-pena') from jsonb_array_elements(
                   public.rpc_coach((select v::bigint from co where chave = 'op'), 'Vale a pena fazer pós? Vai me ajudar na carreira?')->'sugestoes') s),
  'script só de pós não aparece para candidato de graduação');
select teste.ok((select bool_and(s->>'codigo' <> 'visualizou-sem-resposta') and count(*) >= 1 from jsonb_array_elements(
                   public.rpc_coach((select v::bigint from co where chave = 'op'), 'Ligação: disse que é para o próximo semestre', 'telefone', 'tempo')->'sugestoes') s),
  'script só de WhatsApp não aparece no telefone');

-- intenções especiais
select teste.ok((select jsonb_array_length(r->'sugestoes') = 0 and r->'alertas'->0->>'tipo' = 'desistencia' and r->'alertas'->0->>'nivel' = 'critico'
                   from (select public.rpc_coach((select v::bigint from co where chave = 'op'), 'Não quero mais, pare de mandar mensagem') r) x),
  'desistência: nenhum argumento, alerta crítico para respeitar o pedido');
select teste.ok((select jsonb_array_length(r->'sugestoes') = 0 and exists (select 1 from jsonb_array_elements(r->'alertas') a where a->>'tipo' = 'sinal_compra' and a ? 'proxima_acao')
                   from (select public.rpc_coach((select v::bigint from co where chave = 'op'), 'Quero me matricular, como faço?') r) x),
  'sinal de compra: para de argumentar e mostra a próxima ação');
select teste.ok((select a->>'nivel' = 'critico' and (a->>'pedido_pct')::numeric = 99 from jsonb_array_elements(
                   public.rpc_coach((select v::bigint from co where chave = 'op'), 'Consegue 99% de desconto?')->'alertas') a where a->>'tipo' = 'desconto'),
  'desconto acima do limite do curso: alerta crítico, sem promessa');
select teste.ok((select r->'sugestoes'->0->>'categoria' = 'preco' from (select public.rpc_coach((select v::bigint from co where chave = 'op'), 'Consegue 99% de desconto?') r) x),
  'pedido de desconto puxa scripts de preço');
insert into co select 'nada', public.rpc_coach((select v::bigint from co where chave = 'op'), 'Bom dia')::text;
select teste.ok((select (r->>'sem_correspondencia')::boolean and jsonb_array_length(r->'categorias_disponiveis') = 13 from (select v::jsonb r from co where chave = 'nada') x),
  'sem correspondência: devolve as categorias para escolha manual');
select teste.ok((select count(*) >= 1 and bool_and(s->>'categoria' = 'familia') from jsonb_array_elements(
                   public.rpc_coach((select v::bigint from co where chave = 'op'), 'Bom dia', 'whatsapp', 'familia')->'sugestoes') s),
  'escolha manual da categoria pelo atendente');

-- canal descadastrado
reset role;
update public.pessoas set optout_whatsapp = true where id = (select v::bigint from co where chave = 'pessoa');
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
select teste.ok(exists (select 1 from jsonb_array_elements(public.rpc_coach((select v::bigint from co where chave = 'op'), 'achei caro')->'alertas') a
                        where a->>'tipo' = 'canal_descadastrado'), 'alerta quando o canal tem descadastro');
reset role;
update public.pessoas set optout_whatsapp = false where id = (select v::bigint from co where chave = 'pessoa');

-- usar a sugestão
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select teste.erro(format('select public.rpc_coach_usar(%s, %s)', (select v::jsonb->>'sugestao_id' from co where chave = 'caro'), (select v::jsonb->'sugestoes'->0->>'script_id' from co where chave = 'caro')),
  'P0002', 'só quem consultou usa a sugestão');
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
insert into co select 'uso', public.rpc_coach_usar((select (v::jsonb->>'sugestao_id')::bigint from co where chave = 'caro'), (select (v::jsonb->'sugestoes'->0->>'script_id')::bigint from co where chave = 'caro'))::text;
reset role;
select teste.ok((select g.script_escolhido is not null and g.uso_id = (u.v::jsonb->>'uso_id')::bigint and (u.v::jsonb->>'objecao_id') is not null and 'preco' = g.categorias[1]
                   and g.usuario_id = teste.id('comercial_a') and g.autor = 'equipe'
                   from public.coach_sugestoes g, co u where u.chave = 'uso' and g.id = (select (v::jsonb->>'sugestao_id')::bigint from co where chave = 'caro')),
  'uso registrado na biblioteca (objeção e taxa de superação) e ligado à sugestão');
select teste.ok((select bool_and(t <> 'achei' and t <> 'muito') from public.coach_sugestoes g, unnest(g.termos) t where g.oportunidade_id = (select v::bigint from co where chave = 'op')),
  'registro guarda só termos do léxico, não palavras soltas da mensagem');

-- limite por minuto
insert into co select 'antes_limite', coalesce(max(id), 0)::text from public.coach_sugestoes;
insert into public.coach_sugestoes(ies_id, oportunidade_id, usuario_id, canal) select 1, (select v::bigint from co where chave = 'op'), teste.id('comercial_a'), 'whatsapp' from generate_series(1, 60);
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
select teste.erro(format('select public.rpc_coach(%s, %L)', (select v from co where chave = 'op'), 'achei caro'), '54000', 'limite de 60 consultas por minuto');
reset role;
delete from public.coach_sugestoes where id > (select v::bigint from co where chave = 'antes_limite');
update public.coach_sugestoes set em = em - interval '2 minutes' where usuario_id = teste.id('comercial_a');

-- gestor: resumo, léxico próprio e versão 2
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
select teste.erro('select public.rpc_coach_resumo(1)', '42501', 'comercial não vê o resumo do coach');
select teste.erro($q$select public.rpc_coach_termo(1, 'distancia', 'busao', 5)$q$, '42501', 'comercial não altera o léxico');
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select teste.ok((select (r->>'consultas')::int >= 10 and (r->>'escolhidas')::int >= 1 and (r->>'sem_correspondencia')::int >= 1
                   and (r->'alertas'->>'desistencia')::int >= 1 and (r->'ia'->>'disponivel')::boolean = false and jsonb_array_length(r->'por_categoria') >= 3
                   from (select public.rpc_coach_resumo(1) r) x), 'resumo do gestor: consultas, uso, lacunas, alertas e IA indisponível');
select teste.ok(jsonb_array_length(public.rpc_coach((select v::bigint from co where chave = 'op'), 'O busão demora demais')->'sugestoes') = 0, 'antes do termo próprio: sem sugestão');
select public.rpc_coach_termo(1, 'distancia', 'Busão', 5);
select teste.ok(public.rpc_coach((select v::bigint from co where chave = 'op'), 'O busão demora demais')->'sugestoes'->0->>'categoria' = 'distancia', 'termo próprio da instituição passa a valer');
select public.rpc_coach_termo(1, 'preco', 'caro', 0);
select teste.ok(jsonb_array_length(public.rpc_coach((select v::bigint from co where chave = 'op'), 'caro')->'sugestoes') = 0, 'peso 0 desliga um termo padrão só nesta instituição');
select teste.ok((public.rpc_coach_termo(1, 'preco', 'caro', null)->>'removido')::boolean, 'remove o termo próprio');
select teste.ok(public.rpc_coach((select v::bigint from co where chave = 'op'), 'caro')->'sugestoes'->0->>'categoria' = 'preco', 'termo padrão volta a valer');
select teste.erro($q$select public.rpc_coach_termo(1, 'preco', '!!', 3)$q$, '22023', 'termo curto recusado');
select teste.ok(jsonb_array_length(public.rpc_coach_resumo(1)->'termos_proprios') = 1, 'resumo lista os termos próprios');
select teste.erro('select public.rpc_coach_ia(1, true)', '0A000', 'versão 2 (IA) não liga nesta versão');
select teste.ok((public.rpc_coach_ia(1, false)->>'ativo')::boolean = false, 'desligar a versão 2 é sempre possível');
select set_config('request.jwt.claim.sub', teste.id('gestor_b')::text, false);
select teste.erro('select public.rpc_coach_resumo(1)', 'P0002', 'gestor de outra IES não vê o resumo');
select set_config('request.jwt.claim.sub', teste.id('comercial_b')::text, false);
select teste.erro(format('select public.rpc_coach_usar(%s, %s)', (select v::jsonb->>'sugestao_id' from co where chave = 'caro'), (select v::jsonb->'sugestoes'->0->>'script_id' from co where chave = 'caro')),
  'P0002', 'outra IES não usa a sugestão');

-- agente comercial: só scripts aprovados, canal WhatsApp, registro como agente
reset role;
update public.scripts_venda set aprovado_em = now(), aprovado_por = teste.id('gestor_a') where ies_id = 1 and aprovado_em is null and codigo <> 'preco-caro';
update public.scripts_venda set aprovado_em = null, aprovado_por = null where ies_id = 1 and codigo = 'preco-caro';
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
insert into co select 'chave', public.rpc_criar_chave_integracao(1, 'Agente coach', array['agente'])->>'chave';
set role anon;
select set_config('request.jwt.claim.sub', '', false);
select teste.erro(format('select public.rpc_api_coach(%L, %s, %L)', (select v from co where chave = 'chave'), (select v from co where chave = 'op'), 'achei caro'),
  '57014', 'agente desligado: coach da API recusa');
reset role;
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select public.rpc_configurar_agente(1, '{"agente_ativo":true}');
set role anon;
select set_config('request.jwt.claim.sub', '', false);
insert into co select 'api', public.rpc_api_coach((select v from co where chave = 'chave'), (select v::bigint from co where chave = 'op'), 'Achei muito caro, não esperava esse valor')::text;
select teste.ok((select jsonb_array_length(r->'sugestoes') >= 1 and bool_and((s->>'aprovado')::boolean) and bool_and(s->>'codigo' <> 'preco-caro') and r->>'canal' = 'whatsapp'
                   from (select v::jsonb r from co where chave = 'api') x, jsonb_array_elements(r->'sugestoes') s group by r),
  'agente recebe só scripts aprovados');
select teste.erro(format('select public.rpc_api_coach(%L, %s, %L)', (select v from co where chave = 'chave'), '999999999', 'achei caro'), 'P0002', 'agente: oportunidade de fora não existe');
reset role;
select teste.ok((select autor = 'agente' and usuario_id is null from public.coach_sugestoes where id = (select (v::jsonb->>'sugestao_id')::bigint from co where chave = 'api')),
  'consulta do agente registrada como agente');
set role authenticated;
select set_config('request.jwt.claim.sub', teste.id('comercial_a')::text, false);
select teste.erro(format('select public.rpc_coach_usar(%s, 1)', (select v::jsonb->>'sugestao_id' from co where chave = 'api')), 'P0002', 'equipe não usa sugestão do agente');
select set_config('request.jwt.claim.sub', teste.id('gestor_a')::text, false);
select public.rpc_configurar_agente(1, '{"agente_ativo":false}');
reset role;
update public.scripts_venda set aprovado_em = now(), aprovado_por = teste.id('gestor_a') where ies_id = 1 and codigo = 'preco-caro';
