-- Matrícula 360° — migração 40: biblioteca de scripts de objeção.
--   * Scripts por categoria de objeção, produto (graduação presencial, EaD, semipresencial, pós) e canal, com estrutura fixa:
--     frases típicas do candidato, objetivo, acolhimento, perguntas de investigação, resposta, evidências a mostrar,
--     pergunta de avanço e o que não dizer (Playbook UNITOP 2.0, §9, §11, §12 e §41).
--   * 26 scripts originais vêm prontos em cada instituição; a equipe vê todos, o agente de IA só usa os aprovados pelo gestor.
--   * Uso registrado por oportunidade e ligado à objeção; quando a objeção é marcada como superada ou não, o resultado entra
--     no uso e o sistema calcula a taxa de superação de cada script.
--   * Quatro categorias novas de objeção: "vou pensar", financiamento, qualidade do EaD e empregabilidade.
-- Os textos usam {{nome}}, {{curso}}, {{instituicao}} e marcações [entre colchetes] para dados que vêm da ficha oficial do curso.
-- Idempotente.

do $$ begin
  alter table public.objecoes drop constraint if exists objecoes_categoria_check;
  alter table public.objecoes add constraint objecoes_categoria_check check (categoria in ('preco','horario','distancia','documentacao','concorrencia','credibilidade',
    'tempo','familia','outra','vou_pensar','financiamento','ead_qualidade','empregabilidade'));
end $$;

insert into public.matriz_permissoes(operacao, modulo, descricao, papeis, abrangencia_minima, rpc) values
  ('scripts.ver',  'CRM Educacional', 'Consultar e usar os scripts de objeção', array['gestor','reitoria','coordenador','comercial','secretaria'], 'curso', 'rpc_scripts'),
  ('scripts.gerir','CRM Educacional', 'Criar, editar e aprovar scripts de objeção', array['gestor','coordenador'], 'ies', 'rpc_salvar_script')
on conflict (operacao) do update set modulo = excluded.modulo, descricao = excluded.descricao, papeis = excluded.papeis,
  abrangencia_minima = excluded.abrangencia_minima, rpc = excluded.rpc;

create table if not exists public.scripts_venda (
  id bigint generated always as identity primary key,
  ies_id bigint not null references public.ies(id),
  codigo text not null check (codigo ~ '^[a-z0-9][a-z0-9_-]{2,60}$'),
  categoria text not null check (categoria in ('preco','horario','distancia','documentacao','concorrencia','credibilidade','tempo','familia','outra',
    'vou_pensar','financiamento','ead_qualidade','empregabilidade')),
  titulo text not null check (length(titulo) between 3 and 120),
  gatilhos text[] not null default '{}',
  produtos text[] not null default array['todos'] check (produtos <@ array['todos','graduacao_presencial','graduacao_ead','semipresencial','pos']),
  canais text[] not null default array['whatsapp','telefone','presencial'] check (canais <@ array['whatsapp','telefone','presencial']),
  objetivo text check (length(objetivo) <= 300),
  acolhimento text check (length(acolhimento) <= 600),
  perguntas text[] not null default '{}',
  resposta text not null check (length(resposta) between 20 and 3000),
  evidencias text check (length(evidencias) <= 800),
  avanco text check (length(avanco) <= 400),
  evitar text check (length(evitar) <= 800),
  referencia text check (length(referencia) <= 120),
  padrao boolean not null default false,
  ativo boolean not null default true,
  versao int not null default 1,
  aprovado_por uuid references public.usuarios(id),
  aprovado_em timestamptz,
  criado_por uuid references public.usuarios(id),
  atualizado_por uuid references public.usuarios(id),
  atualizado_em timestamptz not null default now(),
  unique (ies_id, codigo)
);
create table if not exists public.scripts_usos (
  id bigint generated always as identity primary key,
  ies_id bigint not null references public.ies(id),
  script_id bigint not null references public.scripts_venda(id),
  oportunidade_id bigint not null references public.oportunidades(id),
  objecao_id bigint references public.objecoes(id),
  usuario_id uuid references public.usuarios(id),
  autor text not null default 'equipe' check (autor in ('equipe','agente')),
  resultado text not null default 'pendente' check (resultado in ('pendente','superada','nao_superada')),
  em timestamptz not null default now()
);
create index if not exists scripts_ies on public.scripts_venda(ies_id, categoria) where ativo;
create index if not exists scripts_aprov on public.scripts_venda(aprovado_por);
create index if not exists scripts_criado on public.scripts_venda(criado_por);
create index if not exists scripts_atual on public.scripts_venda(atualizado_por);
create index if not exists scripts_usos_script on public.scripts_usos(script_id);
create index if not exists scripts_usos_op on public.scripts_usos(oportunidade_id);
create index if not exists scripts_usos_obj on public.scripts_usos(objecao_id);
create index if not exists scripts_usos_ies on public.scripts_usos(ies_id);
create index if not exists scripts_usos_usuario on public.scripts_usos(usuario_id);
do $$ declare t text; begin
  foreach t in array array['scripts_venda','scripts_usos'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'privado' and p.proname = 'mfa_ok') then
      execute format('drop policy if exists mfa_obrigatorio on public.%I; create policy mfa_obrigatorio on public.%I as restrictive for all to authenticated using ((select privado.mfa_ok()))', t, t);
    end if;
  end loop;
end $$;

-- ---------------------------------------------------------------- scripts padrão (textos originais, base no Playbook)
create or replace function privado.scripts_padrao(p_ies bigint) returns int
language plpgsql security definer set search_path = '' as $$
declare s jsonb; n int := 0;
  lista constant jsonb := $json$[
  {"codigo":"preco-caro","categoria":"preco","titulo":"\"Está caro\"","gatilhos":["está caro","achei caro","muito puxado","não esperava esse valor"],
   "objetivo":"Entender se o problema é o valor mensal, o valor de entrada ou a comparação com outra oferta, antes de falar em desconto.",
   "acolhimento":"Entendo, {{nome}}. Investir na graduação é uma decisão importante e faz sentido olhar o valor com cuidado.",
   "perguntas":["O que pesa mais para você hoje: o valor da mensalidade ou o valor para começar?","Você está comparando com alguma outra opção ou é o valor em si que ficou acima do que planejou?","Qual valor mensal caberia no seu orçamento com tranquilidade?"],
   "resposta":"Obrigado por me dizer, {{nome}}. Deixa eu mostrar o que está incluído na mensalidade de {{curso}}: [o que a ficha inclui: material, atividades práticas, plataforma, sem taxa de matrícula]. A condição que posso oferecer hoje é [condição vigente com validade]. Também temos [bolsas e financiamentos disponíveis]. Se fizer sentido, vejo com você qual dessas alternativas encaixa melhor no seu orçamento.",
   "evidencias":"Ficha oficial do curso (custos incluídos e adicionais), condição vigente com validade, programas de bolsa e financiamento.",
   "avanco":"Com essa condição, você quer que eu já deixe sua vaga reservada e te acompanhe na pré-matrícula?",
   "evitar":"Oferecer desconto antes de entender a objeção; criar prazo falso; prometer condição fora da sua autonomia; desvalorizar a outra instituição.",
   "referencia":"Playbook §11 e §41"},
  {"codigo":"preco-concorrente-barato","categoria":"preco","titulo":"\"Em outra faculdade é mais barato\"","gatilhos":["na outra é mais barato","vi mais barato","a concorrente cobra menos"],
   "objetivo":"Trazer a comparação para critérios além do preço, sem atacar a outra instituição.",
   "acolhimento":"Faz todo sentido comparar, {{nome}}. É assim que se faz uma boa escolha.",
   "perguntas":["Além do valor, o que é mais importante para você no curso?","A outra oferta é na mesma modalidade e turno?","Você chegou a ver o que está incluído no valor de lá?"],
   "resposta":"Para a comparação ficar justa, vale olhar o mesmo formato: modalidade, carga de atividades práticas, rotina e o que está incluído. No {{curso}} da {{instituicao}} você tem [diferenciais comprovados da ficha]. Se o valor ainda for o ponto principal, posso ver [bolsas ou condição vigente] para chegarmos num valor que funcione para você.",
   "evidencias":"Diferenciais comprovados da ficha, situação regulatória do curso, condição vigente.",
   "avanco":"Quer que eu te mande um resumo comparando o que está incluído, para você decidir com calma?",
   "evitar":"Falar mal da concorrente; afirmar fatos sobre a outra instituição que você não pode comprovar; cobrir o preço sem aprovação.",
   "referencia":"Playbook §11"},
  {"codigo":"preco-orcamento-agora","categoria":"preco","titulo":"\"Não cabe no meu orçamento agora\"","gatilhos":["agora não dá","estou sem dinheiro","apertado este mês","desempregado"],
   "objetivo":"Verificar se há caminho real (bolsa, financiamento, outro formato) ou registrar interesse futuro com data combinada.",
   "acolhimento":"Obrigado pela sinceridade, {{nome}}. Nosso objetivo é encontrar um caminho possível, sem apertar seu orçamento.",
   "perguntas":["O impedimento é para começar agora ou para manter a mensalidade ao longo do curso?","Você já viu se tem perfil para ProUni, FIES ou alguma bolsa da instituição?","Um formato com mensalidade menor, como o EaD ou semipresencial, atenderia ao seu objetivo?"],
   "resposta":"Vou te mostrar as opções reais que temos: [bolsas institucionais], [ProUni/FIES conforme edital] e, se fizer sentido para a sua rotina, [modalidade com valor menor]. Se nada disso couber agora, eu anoto para voltarmos a conversar em [data que o candidato indicar], sem compromisso.",
   "evidencias":"Programas de bolsa ativos, regras do ProUni/FIES conforme edital, mensalidades por modalidade.",
   "avanco":"Quer que eu verifique se você se encaixa em alguma dessas bolsas?",
   "evitar":"Insistir depois de uma negativa clara; prometer aprovação em bolsa ou financiamento; oferecer condição não aprovada.",
   "referencia":"Playbook §11 e §21"},
  {"codigo":"fin-depende-fies","categoria":"financiamento","titulo":"\"Só consigo se for pelo FIES ou ProUni\"","gatilhos":["só com fies","só com prouni","preciso de financiamento","tem bolsa?"],
   "objetivo":"Orientar sobre os programas sem prometer resultado e manter a matrícula possível se houver alternativa.",
   "acolhimento":"Ótimo que você já pensou nisso, {{nome}}. Os programas do governo ajudam muita gente.",
   "perguntas":["Você já fez o ENEM? Em que ano e qual foi a nota aproximada?","Já se inscreveu no ProUni ou FIES nesta edição?","Se a bolsa não sair, existe alguma outra forma de você começar?"],
   "resposta":"O ProUni e o FIES seguem as regras e o calendário do governo, e a aprovação não depende da instituição. O que eu posso fazer é te orientar sobre as datas e os documentos, e em paralelo te mostrar as nossas bolsas institucionais [programas ativos], que não dependem do calendário do governo.",
   "evidencias":"Calendário oficial do programa, bolsas institucionais ativas, documentação exigida.",
   "avanco":"Quer que eu te acompanhe nas datas do programa e já deixe sua pré-matrícula aberta, caso a bolsa saia?",
   "evitar":"Garantir aprovação no ProUni ou FIES; informar nota de corte sem fonte oficial; condicionar a matrícula a algo que a instituição não controla.",
   "referencia":"Playbook §4 (contrato) e §11"},
  {"codigo":"fin-medo-desemprego","categoria":"financiamento","titulo":"\"E se eu perder o emprego no meio do curso?\"","gatilhos":["e se eu perder o emprego","medo de não conseguir pagar","e se apertar"],
   "objetivo":"Reduzir a insegurança mostrando as regras reais (trancamento, negociação), sem prometer o que não existe.",
   "acolhimento":"É uma preocupação muito responsável, {{nome}}.",
   "perguntas":["Hoje sua renda é estável ou varia de mês a mês?","Quem mais participa dessa decisão financeira com você?"],
   "resposta":"Se algo mudar no caminho, você não fica sozinho: existem regras claras de [trancamento e negociação conforme o contrato], e a equipe financeira atende pelo portal. O importante é começar com um valor que caiba hoje, e por isso posso ver [condição ou bolsa] para você.",
   "evidencias":"Cláusulas de trancamento e negociação do contrato, canal do financeiro no portal.",
   "avanco":"Com essa segurança, faz sentido seguirmos com a pré-matrícula?",
   "evitar":"Prometer perdão de dívida, carência ou trancamento fora das regras do contrato.",
   "referencia":"Playbook §11; contrato educacional"},
  {"codigo":"horario-trabalho","categoria":"horario","titulo":"\"Trabalho e não sei se consigo conciliar\"","gatilhos":["trabalho o dia todo","não tenho tempo","saio tarde do trabalho","trabalho em escala"],
   "objetivo":"Verificar a compatibilidade real da rotina com a oferta oficial e apresentar alternativas existentes.",
   "acolhimento":"Muita gente estuda e trabalha, {{nome}}, e é justamente por isso que quero entender sua rotina.",
   "perguntas":["Qual é o seu horário de trabalho, inclusive o deslocamento?","Você trabalha em escala ou aos fins de semana?","Quantas horas por semana você conseguiria reservar para estudar?"],
   "resposta":"Pelo que você me disse, o {{curso}} no turno [turno] tem aulas [rotina da ficha]. Se o horário apertar, temos [outra modalidade ou turno com vaga] em que você estuda [rotina dessa opção]. Prefiro te indicar o formato que realmente cabe na sua semana do que você começar e se sobrecarregar.",
   "evidencias":"Rotina oficial da ficha de cada turno e modalidade, exigências presenciais do EaD e do semipresencial.",
   "avanco":"Com essa rotina, qual formato você sente que funciona melhor para você?",
   "evitar":"Prometer flexibilização de horário ou de presença que a oferta não tem; dizer que o EaD não exige nenhuma atividade presencial sem confirmar na ficha.",
   "referencia":"Playbook §7, §15 e §16"},
  {"codigo":"horario-plantao","categoria":"horario","titulo":"\"Trabalho em plantão ou escala\"","gatilhos":["trabalho de plantão","escala 12x36","turno alternado"],
   "objetivo":"Comparar o calendário oficial com a escala e não prometer exceções.",
   "acolhimento":"Entendi, {{nome}}. Escala exige planejamento e vamos olhar isso com cuidado.",
   "perguntas":["Sua escala é fixa ou muda todo mês?","Em quais dias da semana você costuma estar de folga?"],
   "resposta":"Vou comparar sua escala com o calendário oficial de {{curso}}: [dias e horários das atividades presenciais]. Se houver conflito em atividades obrigatórias, te mostro uma alternativa [turno, modalidade ou turma futura] em vez de prometer algo que o curso não permite.",
   "evidencias":"Calendário oficial e frequência mínima exigida.",
   "avanco":"Quer que eu te envie o calendário para você conferir com a sua escala?",
   "evitar":"Garantir abono de faltas ou reposição que o regimento não prevê.",
   "referencia":"Playbook §61 e §11"},
  {"codigo":"distancia-longe","categoria":"distancia","titulo":"\"É longe da minha casa\"","gatilhos":["é longe","não tenho como ir","moro em outra cidade","transporte"],
   "objetivo":"Entender o deslocamento real e apresentar polo, modalidade ou rotina compatível.",
   "acolhimento":"Deslocamento pesa muito na rotina, {{nome}}, obrigado por falar disso.",
   "perguntas":["De onde você sairia e como pretende se deslocar?","Quantas vezes por semana você conseguiria ir até a unidade?"],
   "resposta":"Temos três caminhos: [unidade ou polo mais próximo], o formato semipresencial com presença [frequência da ficha], ou o EaD, com encontros [exigências presenciais da ficha]. Vamos ver qual combina com seu deslocamento.",
   "evidencias":"Endereços de unidades e polos, frequência presencial de cada modalidade.",
   "avanco":"Qual dessas opções você quer que eu detalhe?",
   "evitar":"Minimizar a exigência presencial; indicar polo sem vaga confirmada.",
   "referencia":"Playbook §16"},
  {"codigo":"vou-pensar","categoria":"vou_pensar","titulo":"\"Vou pensar\"","gatilhos":["vou pensar","depois eu vejo","vou analisar","te dou um retorno"],
   "objetivo":"Descobrir o que falta para a decisão e combinar um retorno com data, sem pressionar.",
   "acolhimento":"Claro, {{nome}}, é uma decisão importante e você deve tomá-la com tranquilidade.",
   "perguntas":["Para eu te ajudar melhor: qual ponto ainda precisa avaliar, o valor, a rotina ou o curso em si?","Tem alguma informação que eu possa te mandar para facilitar?","Quando seria um bom momento para conversarmos de novo?"],
   "resposta":"Vou te mandar um resumo com o curso, a rotina, o investimento e a condição vigente [com validade real], assim você analisa com calma. Se surgir qualquer dúvida, é só me chamar aqui.",
   "evidencias":"Resumo da proposta com validade real, ficha do curso.",
   "avanco":"Posso te chamar em [dia combinado] para saber o que você decidiu?",
   "evitar":"Criar falsa urgência ('última vaga', 'só hoje') sem que seja verdade; insistir depois do 'vou pensar'.",
   "referencia":"Playbook §11 e §20"},
  {"codigo":"tempo-proximo-semestre","categoria":"tempo","titulo":"\"Vou deixar para o próximo semestre\"","gatilhos":["próximo semestre","ano que vem","mais para frente","agora não é o momento"],
   "objetivo":"Entender o motivo do adiamento; se for real, registrar ingresso futuro com data.",
   "acolhimento":"Entendo, {{nome}}. Às vezes o momento realmente não é agora.",
   "perguntas":["O que te faz preferir esperar: rotina, financeiro ou outra questão?","Se esse ponto fosse resolvido, começar agora faria diferença para os seus planos?"],
   "resposta":"Se for algo que conseguimos resolver juntos, como [valor, horário ou documento], vale olhar agora, porque começar neste semestre [benefício concreto do candidato, ex.: formar antes]. Se for melhor mesmo esperar, eu registro seu interesse e te procuro na abertura das inscrições de [semestre].",
   "evidencias":"Calendário de ingresso, condição vigente.",
   "avanco":"Prefere que eu veja uma solução para começar agora ou que eu anote o retorno para o próximo semestre?",
   "evitar":"Dizer que a condição acaba se a validade não for real; tratar a decisão do candidato como erro.",
   "referencia":"Playbook §20 e §21"},
  {"codigo":"familia-consultar","categoria":"familia","titulo":"\"Preciso conversar com minha família\"","gatilhos":["vou falar com meus pais","preciso ver com minha esposa","meu marido decide","minha mãe vai pagar"],
   "objetivo":"Envolver quem decide, com informação clara, sem ultrapassar o candidato.",
   "acolhimento":"Faz todo sentido decidir junto com a família, {{nome}}.",
   "perguntas":["Quem participa dessa decisão com você?","Que dúvidas você acha que eles vão ter?","Ajudaria se eu enviasse um resumo para vocês olharem juntos?"],
   "resposta":"Vou te mandar um resumo simples com o curso, a duração, a rotina, o investimento e a condição vigente [com validade], para vocês conversarem com calma. Se quiserem, posso agendar uma conversa com todos, por telefone ou na unidade.",
   "evidencias":"Resumo da proposta, ficha do curso, opção de visita.",
   "avanco":"Quando vocês pretendem conversar? Posso te chamar depois para tirar as dúvidas que surgirem?",
   "evitar":"Pressionar para decidir antes da conversa; tratar dados de menor de idade sem o responsável legal.",
   "referencia":"Playbook §11 e §17"},
  {"codigo":"familia-responsavel-financeiro","categoria":"familia","titulo":"\"Quem vai pagar é outra pessoa\"","gatilhos":["meu pai vai pagar","a empresa vai pagar","quem paga é minha mãe"],
   "objetivo":"Esclarecer como fica a formalização quando o pagador não é o aluno.",
   "acolhimento":"Ótimo, {{nome}}, é bom contar com esse apoio.",
   "perguntas":["Essa pessoa já conhece o curso e o valor?","O pagamento será por convênio da empresa ou por um familiar?"],
   "resposta":"Na pré-matrícula, quem confirma é você, e as condições ficam registradas. Se outra pessoa for responsável pelo pagamento, a equipe orienta como formalizar isso no contrato. Posso te mandar o resumo da proposta para compartilhar com ela.",
   "evidencias":"Resumo da proposta; regras de convênio, se houver.",
   "avanco":"Quer que eu envie o resumo agora para você encaminhar?",
   "evitar":"Coletar dados da outra pessoa pela conversa; prometer formato de contrato sem confirmar com a secretaria.",
   "referencia":"Playbook §13"},
  {"codigo":"concorrencia-mais-conhecida","categoria":"concorrencia","titulo":"\"A outra instituição é mais conhecida\"","gatilhos":["a outra é mais famosa","todo mundo estuda lá","nome mais forte"],
   "objetivo":"Levar a decisão para critérios objetivos do curso, com evidências.",
   "acolhimento":"Reputação conta, {{nome}}, e é bom você olhar isso.",
   "perguntas":["O que você mais valoriza em uma instituição?","Você conhece alguém que estudou aqui ou lá?"],
   "resposta":"Além do nome, vale olhar o que o curso entrega no dia a dia: [diferenciais comprovados], [situação regulatória], [resultados que a instituição pode comprovar, ex.: avaliação oficial do curso]. Se quiser, posso te convidar para conhecer a unidade ou uma aula experimental.",
   "evidencias":"Situação regulatória, indicadores oficiais do curso, depoimentos autorizados, visita.",
   "avanco":"Gostaria de agendar uma visita ou uma aula experimental para comparar de perto?",
   "evitar":"Falar mal da concorrente; citar indicador sem fonte oficial.",
   "referencia":"Playbook §9 e §11"},
  {"codigo":"concorrencia-ja-inscrito","categoria":"concorrencia","titulo":"\"Já me inscrevi em outra\"","gatilhos":["já me inscrevi em outra","já fiz matrícula em outra","já estou vendo com outra"],
   "objetivo":"Respeitar a escolha e oferecer uma comparação honesta, sem insistência.",
   "acolhimento":"Que bom que você já está se movimentando, {{nome}}!",
   "perguntas":["O que te fez escolher essa outra opção?","Ficou alguma dúvida ou algo que não atendeu totalmente?"],
   "resposta":"Respeito sua escolha. Se ainda estiver comparando, posso te mostrar o que o {{curso}} oferece em [diferenciais] e a nossa condição vigente [com validade]. Se você já decidiu, tudo bem também: fico à disposição caso mude de ideia.",
   "evidencias":"Diferenciais comprovados, condição vigente.",
   "avanco":"Quer que eu te mande um resumo para comparar, ou prefere que eu não te procure mais por enquanto?",
   "evitar":"Insistir; sugerir desistência da outra matrícula para obter vantagem.",
   "referencia":"Playbook §11 e §20"},
  {"codigo":"credibilidade-reconhecido","categoria":"credibilidade","titulo":"\"O curso é reconhecido pelo MEC?\"","gatilhos":["é reconhecido?","tem MEC?","o diploma vale?","é autorizado?"],
   "objetivo":"Informar a situação regulatória exata, com fonte, sem extrapolar.",
   "acolhimento":"Ótima pergunta, {{nome}}. Todo candidato deveria fazer.",
   "perguntas":["Você quer saber sobre a instituição, o curso ou o diploma?"],
   "resposta":"A situação do {{curso}} é: [situação regulatória da ficha, com o ato oficial]. Você pode conferir no cadastro oficial do MEC [orientar a consulta pública]. O diploma é emitido conforme a legislação, depois da conclusão de todas as exigências do curso.",
   "evidencias":"Situação regulatória da ficha, ato oficial e consulta pública no MEC.",
   "avanco":"Ficou alguma outra dúvida sobre o curso?",
   "evitar":"Afirmar reconhecimento que não consta na ficha; confundir autorização com reconhecimento; prometer prazo de diploma.",
   "referencia":"Playbook §9, §11 e §62"},
  {"codigo":"credibilidade-nao-conheco","categoria":"credibilidade","titulo":"\"Nunca ouvi falar da instituição\"","gatilhos":["nunca ouvi falar","não conheço","é confiável?"],
   "objetivo":"Apresentar a instituição com fatos verificáveis e convidar para conhecer.",
   "acolhimento":"Faz sentido querer conhecer melhor antes de decidir, {{nome}}.",
   "perguntas":["O que te daria mais segurança: conhecer a estrutura, conversar com alunos ou ver os resultados do curso?"],
   "resposta":"A {{instituicao}} [história e dados comprováveis]. O curso tem [situação regulatória] e [diferenciais comprovados]. O melhor jeito de conferir é ver de perto: posso agendar uma visita ou uma aula experimental.",
   "evidencias":"Dados institucionais comprováveis, depoimentos autorizados, visita.",
   "avanco":"Qual dia fica melhor para você conhecer a unidade?",
   "evitar":"Usar números sem fonte; depoimentos sem autorização.",
   "referencia":"Playbook §9"},
  {"codigo":"ead-qualidade","categoria":"ead_qualidade","titulo":"\"EaD não tem a mesma qualidade\"","gatilhos":["EaD é fraco","prefiro presencial mas","diploma EaD vale menos"],
   "objetivo":"Esclarecer como funciona o EaD da instituição, com demonstração, sem prometer o que não existe.",
   "acolhimento":"Muita gente tem essa dúvida, {{nome}}, e é bom conversar sobre ela.",
   "perguntas":["O que te preocupa mais no EaD: o conteúdo, o suporte ou o diploma?","Você já estudou a distância antes?"],
   "resposta":"No EaD do {{curso}} você tem [plataforma, tutoria, avaliações e encontros presenciais da ficha]. O diploma segue a legislação e não traz a modalidade como desvantagem [conferir regra vigente na ficha]. Posso te mostrar a plataforma por dentro para você ver como é a rotina de estudos.",
   "evidencias":"Demonstração da plataforma (sem dados de alunos), ficha do EaD, exigências presenciais.",
   "avanco":"Quer agendar uma demonstração rápida da plataforma?",
   "evitar":"Dizer que EaD não exige dedicação; prometer curso 100% remoto sem confirmar; afirmar regra do diploma sem a ficha.",
   "referencia":"Playbook §15"},
  {"codigo":"ead-disciplina","categoria":"ead_qualidade","titulo":"\"Não sei se tenho disciplina para estudar sozinho\"","gatilhos":["não tenho disciplina","vou me perder","preciso de alguém cobrando"],
   "objetivo":"Mostrar o apoio existente e, se for o caso, indicar formato com mais presença.",
   "acolhimento":"Que bom que você já se conhece bem, {{nome}}. Isso ajuda a escolher o formato certo.",
   "perguntas":["Você prefere ter dias fixos de aula ou flexibilidade?","Que tipo de apoio faria diferença para você?"],
   "resposta":"No EaD você tem [tutoria, cronograma, lembretes e suporte da ficha]. Se você sentir que precisa de mais ritmo, o semipresencial ou o presencial em [turno] podem ser melhores. Prefiro te indicar o formato em que você vai até o fim.",
   "evidencias":"Recursos de apoio do EaD, rotina do semipresencial e do presencial.",
   "avanco":"Pensando na sua rotina, qual formato te deixa mais confiante?",
   "evitar":"Empurrar o EaD só porque é mais barato quando o perfil pede presencial.",
   "referencia":"Playbook §15 e §16"},
  {"codigo":"empregabilidade","categoria":"empregabilidade","titulo":"\"Vou conseguir emprego com esse curso?\"","gatilhos":["vou conseguir emprego?","tem mercado?","dá dinheiro?","quanto ganha?"],
   "objetivo":"Falar de possibilidades e do que o curso oferece para a carreira, sem garantia.",
   "acolhimento":"Pensar na carreira desde agora é ótimo, {{nome}}.",
   "perguntas":["Em que área você gostaria de atuar?","Você já trabalha na área ou quer mudar de profissão?"],
   "resposta":"Ninguém pode garantir emprego, mas posso te mostrar o que o {{curso}} oferece para a sua carreira: [estágios, práticas, parcerias e projetos comprovados da ficha]. Também te mostro as áreas de atuação do formado, para você avaliar se combinam com o que você quer.",
   "evidencias":"Programa de estágio, parcerias e práticas da ficha.",
   "avanco":"Essa área de atuação combina com o que você busca?",
   "evitar":"Garantir emprego, salário ou aprovação em concurso; citar dados de mercado sem fonte.",
   "referencia":"Playbook §9, §11 e §19"},
  {"codigo":"doc-sem-certificado","categoria":"documentacao","titulo":"\"Ainda não tenho o certificado do ensino médio\"","gatilhos":["não peguei o certificado","ainda estou terminando o médio","perdi meu histórico"],
   "objetivo":"Orientar o caminho regular e encaminhar à secretaria quando houver dúvida.",
   "acolhimento":"Isso é bem comum, {{nome}}, e tem solução.",
   "perguntas":["Você já concluiu o ensino médio ou ainda está cursando?","O documento está para sair na sua escola?"],
   "resposta":"Para a matrícula é exigido [documento de conclusão conforme a ficha]. Se ele ainda está para sair, você pode [declaração provisória, se a instituição aceitar, conforme secretaria] e completar depois, dentro do prazo. Vou confirmar com a secretaria e já te digo o que vale no seu caso.",
   "evidencias":"Lista oficial de documentos e prazos.",
   "avanco":"Enquanto isso, quer adiantar o cadastro e os outros documentos pelo portal?",
   "evitar":"Aceitar documento ou prazo sem confirmação da secretaria; prometer matrícula sem conclusão do ensino médio.",
   "referencia":"Playbook §13 e §19"},
  {"codigo":"doc-dificuldade-envio","categoria":"documentacao","titulo":"\"Não sei enviar os documentos\"","gatilhos":["não consigo anexar","não sei mandar","pode ser pelo WhatsApp?"],
   "objetivo":"Ajudar no envio pelo portal, nunca pela conversa.",
   "acolhimento":"Te ajudo agora, {{nome}}, é rapidinho.",
   "perguntas":["Você está pelo celular ou pelo computador?","Em qual documento travou?"],
   "resposta":"Pelo seu link pessoal do portal, toque em 'Enviar' ao lado de cada documento. No celular dá para tirar a foto na hora, e o sistema ajusta o tamanho sozinho. Por segurança, não envie documentos por aqui pela conversa, só pelo portal.",
   "evidencias":"Link pessoal do portal; orientação de foto.",
   "avanco":"Quer tentar agora enquanto estou com você?",
   "evitar":"Receber documentos por WhatsApp ou e-mail; pedir senha.",
   "referencia":"Playbook §13 e §49"},
  {"codigo":"pos-vale-a-pena","categoria":"empregabilidade","titulo":"\"Especialização vale a pena para mim?\"","produtos":["pos"],"gatilhos":["vale a pena fazer pós?","vai me ajudar na carreira?","é reconhecida?"],
   "objetivo":"Relacionar a especialização ao objetivo profissional, sem prometer promoção ou salário.",
   "acolhimento":"Boa reflexão, {{nome}}. A pós precisa fazer sentido para o seu momento profissional.",
   "perguntas":["Qual é a sua formação e onde você atua hoje?","Que competência você quer desenvolver?","Você tem algum objetivo específico, como mudar de área ou assumir uma função?"],
   "resposta":"A especialização em {{curso}} aprofunda [competências da ficha], com [carga horária, duração e formato]. Ela é um aprofundamento profissional, não equivale a mestrado ou doutorado. O certificado segue [requisitos de certificação da ficha].",
   "evidencias":"Ficha da pós: público, carga horária, calendário, certificação.",
   "avanco":"Pelo que você me contou, faz sentido para o seu objetivo? Quer que eu veja a próxima turma?",
   "evitar":"Prometer promoção, aumento salarial ou habilitação profissional; confundir especialização com mestrado.",
   "referencia":"Playbook §40, §61 e §62"},
  {"codigo":"medo-nao-acompanhar","categoria":"outra","titulo":"\"Tenho medo de não acompanhar o curso\"","gatilhos":["faz tempo que parei de estudar","sou fraco em matemática","tenho medo de reprovar"],
   "objetivo":"Acolher a insegurança e mostrar o apoio pedagógico real.",
   "acolhimento":"É muito normal sentir isso, {{nome}}, principalmente depois de um tempo sem estudar.",
   "perguntas":["Há quanto tempo você está longe dos estudos?","Que matérias te preocupam mais?"],
   "resposta":"No {{curso}} você conta com [nivelamento, monitoria, tutoria ou apoio pedagógico da ficha]. Muitos alunos voltam a estudar depois de anos e se adaptam com esse apoio. O importante é começar no ritmo certo.",
   "evidencias":"Programas de apoio pedagógico e nivelamento existentes.",
   "avanco":"Com esse apoio, você se sente mais seguro para começar?",
   "evitar":"Prometer aprovação nas disciplinas; dizer que o curso é fácil.",
   "referencia":"Playbook §9 e §11"},
  {"codigo":"aproveitamento","categoria":"outra","titulo":"\"Quero aproveitar disciplinas de outro curso\"","gatilhos":["já fiz faculdade","quero transferir","aproveitar matérias"],
   "objetivo":"Encaminhar à análise acadêmica, sem prometer dispensa.",
   "acolhimento":"Ótimo que você já tem uma base, {{nome}}.",
   "perguntas":["Em que curso e instituição você estudou?","Você tem o histórico e os planos de ensino?"],
   "resposta":"O aproveitamento é analisado pelo setor acadêmico, com o seu histórico e os planos de ensino. Posso abrir essa análise para você agora; a resposta vem da coordenação. Enquanto isso, seguimos com as outras etapas.",
   "evidencias":"Procedimento de aproveitamento no portal.",
   "avanco":"Quer que eu abra a análise de aproveitamento agora?",
   "evitar":"Prometer dispensa de disciplinas ou redução de prazo; avaliar equivalência por conta própria (agente: transferir para a equipe).",
   "referencia":"Playbook §11 e §12"},
  {"codigo":"desconto-maior","categoria":"preco","titulo":"\"Consegue um desconto maior?\"","gatilhos":["tem como melhorar?","consegue mais desconto?","faz por menos?"],
   "objetivo":"Respeitar a autonomia aprovada; acima dela, abrir pedido formal sem prometer.",
   "acolhimento":"Entendo, {{nome}}. Vou ver o que é possível de forma transparente.",
   "perguntas":["Qual valor ficaria confortável para você?","Se chegarmos nesse valor, você garante a vaga hoje?"],
   "resposta":"A condição que posso oferecer é [condição dentro da autonomia]. Para algo além disso, preciso encaminhar o pedido à coordenação, que analisa e responde [prazo de decisão]. Não consigo confirmar o valor antes dessa resposta, mas te aviso assim que sair.",
   "evidencias":"Matriz de descontos aprovada; pedido registrado no sistema.",
   "avanco":"Quer que eu encaminhe o pedido agora?",
   "evitar":"Prometer o valor antes da aprovação; acumular benefícios não cumulativos; exceção verbal.",
   "referencia":"Playbook §12 e §41"},
  {"codigo":"sem-resposta-retomada","categoria":"tempo","titulo":"Retomada de quem parou de responder","canais":["whatsapp"],"gatilhos":["(candidato não responde há alguns dias)"],
   "objetivo":"Retomar com uma pergunta simples e útil, respeitando a cadência e o descadastro.",
   "acolhimento":"Oi, {{nome}}, tudo bem?",
   "perguntas":["Ficou alguma dúvida sobre o {{curso}} que eu possa resolver?"],
   "resposta":"Passando só para saber se ficou alguma dúvida sobre horário, valores ou documentos do {{curso}}. Se preferir que eu volte a falar com você mais para frente, é só me dizer a data.",
   "evidencias":"Histórico da conversa; cadência do Playbook.",
   "avanco":"Quer que eu te mande o resumo do curso de novo?",
   "evitar":"Mensagens repetidas fora da cadência; contato fora do horário permitido; insistir depois de pedido de descadastro.",
   "referencia":"Playbook §20"}
  ]$json$::jsonb;
begin
  for s in select * from jsonb_array_elements(lista) loop
    insert into public.scripts_venda(ies_id, codigo, categoria, titulo, gatilhos, produtos, canais, objetivo, acolhimento, perguntas, resposta, evidencias, avanco, evitar, referencia, padrao)
    values (p_ies, s->>'codigo', s->>'categoria', s->>'titulo',
      array(select jsonb_array_elements_text(coalesce(s->'gatilhos', '[]'))), coalesce(nullif(array(select jsonb_array_elements_text(s->'produtos')), '{}'), array['todos']),
      coalesce(nullif(array(select jsonb_array_elements_text(s->'canais')), '{}'), array['whatsapp','telefone','presencial']),
      s->>'objetivo', s->>'acolhimento', array(select jsonb_array_elements_text(coalesce(s->'perguntas', '[]'))), s->>'resposta', s->>'evidencias', s->>'avanco', s->>'evitar', s->>'referencia', true)
    on conflict (ies_id, codigo) do nothing;
    if found then n := n + 1; end if;
  end loop;
  return n;
end $$;
select privado.scripts_padrao(id) from public.ies;
update public.scripts_venda set produtos = array['todos'] where produtos = '{}';
update public.scripts_venda set canais = array['whatsapp','telefone','presencial'] where canais = '{}';
create or replace function privado.ies_scripts_padrao() returns trigger
language plpgsql security definer set search_path = '' as $$ begin perform privado.scripts_padrao(new.id); return new; end $$;
drop trigger if exists ies_scripts_padrao on public.ies;
create trigger ies_scripts_padrao after insert on public.ies for each row execute function privado.ies_scripts_padrao();

-- ---------------------------------------------------------------- consulta, edição, aprovação e uso
create or replace function privado.script_json(s public.scripts_venda) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', s.id, 'codigo', s.codigo, 'categoria', s.categoria, 'titulo', s.titulo, 'gatilhos', to_jsonb(s.gatilhos), 'produtos', to_jsonb(s.produtos),
    'canais', to_jsonb(s.canais), 'objetivo', s.objetivo, 'acolhimento', s.acolhimento, 'perguntas', to_jsonb(s.perguntas), 'resposta', s.resposta,
    'evidencias', s.evidencias, 'avanco', s.avanco, 'evitar', s.evitar, 'referencia', s.referencia, 'padrao', s.padrao, 'ativo', s.ativo, 'versao', s.versao,
    'aprovado', s.aprovado_em is not null, 'aprovado_por', privado.nome_usuario(s.aprovado_por), 'aprovado_em', s.aprovado_em, 'atualizado_em', s.atualizado_em,
    'usos', (select count(*) from public.scripts_usos u where u.script_id = s.id),
    'superadas', (select count(*) from public.scripts_usos u where u.script_id = s.id and u.resultado = 'superada'),
    'nao_superadas', (select count(*) from public.scripts_usos u where u.script_id = s.id and u.resultado = 'nao_superada'))
$$;

create or replace function public.rpc_scripts(p_ies bigint, p_categoria text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform privado.autorizar(p_ies, 'scripts.ver');
  return jsonb_build_object('pode_gerir', privado.eh_master() or privado.tem_acesso_ies(p_ies, array['gestor','coordenador']),
    'scripts', (select coalesce(jsonb_agg(privado.script_json(s) order by s.categoria, s.titulo), '[]'::jsonb) from public.scripts_venda s
                 where s.ies_id = p_ies and (p_categoria is null or s.categoria = p_categoria)));
end $$;

create or replace function public.rpc_salvar_script(p_ies bigint, p_dados jsonb, p_id bigint default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_id bigint; v_cod text := lower(coalesce(nullif(trim(p_dados->>'codigo'), ''), 'script-' || to_char(clock_timestamp(), 'YYYYMMDDHH24MISSMS')));
begin
  perform privado.autorizar(p_ies, 'scripts.gerir');
  if p_id is null then
    insert into public.scripts_venda(ies_id, codigo, categoria, titulo, gatilhos, produtos, canais, objetivo, acolhimento, perguntas, resposta, evidencias, avanco, evitar, referencia, criado_por, atualizado_por)
    values (p_ies, v_cod, p_dados->>'categoria', trim(p_dados->>'titulo'),
      array(select left(trim(x), 120) from jsonb_array_elements_text(coalesce(p_dados->'gatilhos', '[]')) x where trim(x) <> '' limit 12),
      coalesce(nullif(array(select jsonb_array_elements_text(p_dados->'produtos')), '{}'), array['todos']),
      coalesce(nullif(array(select jsonb_array_elements_text(p_dados->'canais')), '{}'), array['whatsapp','telefone','presencial']),
      nullif(trim(p_dados->>'objetivo'), ''), nullif(trim(p_dados->>'acolhimento'), ''),
      array(select left(trim(x), 300) from jsonb_array_elements_text(coalesce(p_dados->'perguntas', '[]')) x where trim(x) <> '' limit 8),
      trim(p_dados->>'resposta'), nullif(trim(p_dados->>'evidencias'), ''), nullif(trim(p_dados->>'avanco'), ''), nullif(trim(p_dados->>'evitar'), ''),
      nullif(trim(p_dados->>'referencia'), ''), (select auth.uid()), (select auth.uid()))
    returning id into v_id;
  else
    -- editar volta o script para "não aprovado": o agente só usa a versão aprovada
    update public.scripts_venda set categoria = p_dados->>'categoria', titulo = trim(p_dados->>'titulo'),
      gatilhos = array(select left(trim(x), 120) from jsonb_array_elements_text(coalesce(p_dados->'gatilhos', '[]')) x where trim(x) <> '' limit 12),
      produtos = coalesce(nullif(array(select jsonb_array_elements_text(p_dados->'produtos')), '{}'), array['todos']),
      canais = coalesce(nullif(array(select jsonb_array_elements_text(p_dados->'canais')), '{}'), array['whatsapp','telefone','presencial']),
      objetivo = nullif(trim(p_dados->>'objetivo'), ''), acolhimento = nullif(trim(p_dados->>'acolhimento'), ''),
      perguntas = array(select left(trim(x), 300) from jsonb_array_elements_text(coalesce(p_dados->'perguntas', '[]')) x where trim(x) <> '' limit 8),
      resposta = trim(p_dados->>'resposta'), evidencias = nullif(trim(p_dados->>'evidencias'), ''), avanco = nullif(trim(p_dados->>'avanco'), ''),
      evitar = nullif(trim(p_dados->>'evitar'), ''), referencia = nullif(trim(p_dados->>'referencia'), ''),
      ativo = coalesce((p_dados->>'ativo')::boolean, ativo), versao = versao + 1, aprovado_por = null, aprovado_em = null,
      atualizado_por = (select auth.uid()), atualizado_em = now()
     where id = p_id and ies_id = p_ies returning id into v_id;
    if v_id is null then perform privado.erro_http(404, 'P0002', 'Script não encontrado'); end if;
  end if;
  perform privado.auditar(p_ies, 'script.salvar', 'ies', p_ies::text, jsonb_build_object('script_id', v_id));
  return jsonb_build_object('id', v_id);
exception when check_violation then raise exception 'Confira categoria, título (3 a 120) e resposta (20 a 3000 caracteres)' using errcode = '22023';
end $$;

-- Aprovação pelo gestor (o agente só usa scripts aprovados). p_ids nulo = aprovar todos os ativos ainda não aprovados.
create or replace function public.rpc_aprovar_scripts(p_ies bigint, p_ids bigint[] default null, p_aprovar boolean default true)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  perform privado.autorizar(p_ies, 'scripts.gerir');
  if not (privado.eh_master() or privado.tem_acesso_ies(p_ies, array['gestor'])) then perform privado.erro_http(403, '42501', 'Só o gestor aprova scripts'); end if;
  update public.scripts_venda set aprovado_por = case when p_aprovar then (select auth.uid()) end, aprovado_em = case when p_aprovar then now() end
   where ies_id = p_ies and ativo and (p_ids is null or id = any (p_ids)) and (not p_aprovar or aprovado_em is null);
  get diagnostics n = row_count;
  perform privado.auditar(p_ies, 'script.aprovar', 'ies', p_ies::text, jsonb_build_object('quantidade', n, 'aprovar', p_aprovar));
  return jsonb_build_object('atualizados', n);
end $$;

-- Uso de um script com um candidato: registra, liga à objeção aberta da mesma categoria (ou cria) e devolve o texto pronto.
create or replace function public.rpc_usar_script(p_op bigint, p_script bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.oportunidades; s public.scripts_venda; v_obj bigint; v_uso bigint;
begin
  o := privado.carregar_op(p_op, array['comercial','gestor','coordenador']);
  select * into s from public.scripts_venda where id = p_script and ies_id = o.ies_id and ativo;
  if not found then perform privado.erro_http(404, 'P0002', 'Script não encontrado'); end if;
  select id into v_obj from public.objecoes where oportunidade_id = p_op and categoria = s.categoria and status = 'aberta' order by id desc limit 1;
  if v_obj is null then
    insert into public.objecoes(ies_id, oportunidade_id, categoria, descricao, registrado_por) values (o.ies_id, p_op, s.categoria, left('Script usado: ' || s.titulo, 500), (select auth.uid()))
    returning id into v_obj;
  end if;
  insert into public.scripts_usos(ies_id, script_id, oportunidade_id, objecao_id, usuario_id) values (o.ies_id, s.id, p_op, v_obj, (select auth.uid())) returning id into v_uso;
  perform privado.auditar(o.ies_id, 'script.usar', 'oportunidade', p_op::text, jsonb_build_object('script_id', s.id, 'objecao_id', v_obj));
  return jsonb_build_object('uso_id', v_uso, 'objecao_id', v_obj,
    'texto', privado.render(concat_ws(chr(10) || chr(10), s.acolhimento, s.resposta, s.avanco), p_op));
end $$;

-- O resultado da objeção (superada ou não) vai para os usos ligados a ela.
create or replace function privado.objecao_resultado_script() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.status is distinct from old.status and new.status in ('superada','nao_superada','aberta') then
    update public.scripts_usos set resultado = case new.status when 'aberta' then 'pendente' else new.status end where objecao_id = new.id;
  end if;
  return new;
end $$;
drop trigger if exists objecao_resultado_script on public.objecoes;
create trigger objecao_resultado_script after update of status on public.objecoes for each row execute function privado.objecao_resultado_script();

-- Registro de objeção pela equipe com as categorias novas.
create or replace function public.rpc_registrar_objecao(p_op bigint, p_categoria text, p_descricao text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.oportunidades; v_id bigint;
begin
  o := privado.carregar_op(p_op, array['comercial','gestor']);
  if p_categoria not in ('preco','horario','distancia','documentacao','concorrencia','credibilidade','tempo','familia','outra','vou_pensar','financiamento','ead_qualidade','empregabilidade') then
    raise exception 'Categoria de objeção inválida' using errcode = '22023'; end if;
  if length(coalesce(trim(p_descricao), '')) not between 3 and 500 then raise exception 'Descrição da objeção obrigatória' using errcode = '22023'; end if;
  insert into public.objecoes(ies_id, oportunidade_id, categoria, descricao, registrado_por) values (o.ies_id, p_op, p_categoria, trim(p_descricao), (select auth.uid())) returning id into v_id;
  perform privado.auditar(o.ies_id, 'objecao.registrar', 'oportunidade', p_op::text, jsonb_build_object('objecao_id', v_id, 'categoria', p_categoria));
  return jsonb_build_object('id', v_id);
end $$;

-- API do agente: scripts aprovados (por categoria), para responder objeções dentro do roteiro aprovado.
create or replace function public.rpc_api_scripts(p_chave text, p_categoria text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ies bigint := privado.api_ies(p_chave, 'agente', 'scripts');
begin
  return jsonb_build_object('regra', 'Use somente estes roteiros e a ficha oficial do curso. Complete os [colchetes] apenas com dados da ficha; se faltar o dado, diga que vai verificar e transfira.',
    'scripts', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'categoria', s.categoria, 'titulo', s.titulo, 'gatilhos', to_jsonb(s.gatilhos),
        'produtos', to_jsonb(s.produtos), 'objetivo', s.objetivo, 'acolhimento', s.acolhimento, 'perguntas', to_jsonb(s.perguntas), 'resposta', s.resposta,
        'evidencias', s.evidencias, 'avanco', s.avanco, 'evitar', s.evitar) order by s.categoria, s.id), '[]'::jsonb)
      from public.scripts_venda s where s.ies_id = v_ies and s.ativo and s.aprovado_em is not null and 'whatsapp' = any (s.canais)
        and (p_categoria is null or s.categoria = p_categoria)));
end $$;

-- Registro do agente: categorias novas e script usado (campo objecao.script_id).
create or replace function public.rpc_api_registrar(p_chave text, p_op bigint, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ies bigint := privado.api_ies(p_chave, 'agente', 'registrar'); o public.oportunidades; v_dir text := coalesce(p_dados->>'direcao', 'saida');
  v_res text := trim(coalesce(p_dados->>'resumo', '')); v_q jsonb; v_cat text; v_tipo text; v_obj bigint; feito text[] := '{}';
begin
  o := privado.api_op(v_ies, p_op);
  if v_dir not in ('entrada','saida') then raise exception 'Direção: entrada ou saida' using errcode = '22023'; end if;
  if length(v_res) > 0 then
    if length(v_res) not between 3 and 1000 then raise exception 'Resumo com 3 a 1000 caracteres' using errcode = '22023'; end if;
    insert into public.interacoes(ies_id, oportunidade_id, tipo, resumo, usuario_id, direcao, autor) values (v_ies, o.id, 'agente_ia', v_res, null, v_dir, 'agente');
    update public.oportunidades set ultima_interacao_em = now() where id = o.id;
    if v_dir = 'saida' then
      update public.tarefas set status = 'concluida', encerrada_em = now(), resultado = 'primeiro contato pelo agente comercial'
       where oportunidade_id = o.id and status = 'aberta' and tipo = 'primeiro_contato';
    end if;
    if o.etapa = 'novo' then
      update public.oportunidades set etapa = 'contato', versao = versao + 1 where id = o.id;
      perform privado.auditar(v_ies, 'oportunidade.etapa', 'oportunidade', o.id::text, jsonb_build_object('de', 'novo', 'para', 'contato', 'por', 'agente'));
    end if;
    feito := feito || 'conversa'::text;
  end if;
  if p_dados ? 'qualificacao' then v_q := privado.aplicar_qualificacao(o.id, p_dados->'qualificacao'); feito := feito || 'qualificacao'::text; end if;
  if p_dados ? 'objecao' then
    v_cat := coalesce(p_dados#>>'{objecao,categoria}', 'outra');
    if v_cat not in ('preco','horario','distancia','documentacao','concorrencia','credibilidade','tempo','familia','outra','vou_pensar','financiamento','ead_qualidade','empregabilidade') then v_cat := 'outra'; end if;
    insert into public.objecoes(ies_id, oportunidade_id, categoria, descricao, registrado_por)
    values (v_ies, o.id, v_cat, left(coalesce(nullif(trim(p_dados#>>'{objecao,descricao}'), ''), 'registrada pelo agente'), 500), null)
    returning id into v_obj;
    -- script usado pelo agente (aprovado e da mesma instituição): entra na taxa de superação
    if (p_dados#>>'{objecao,script_id}') ~ '^\d+$' and exists (select 1 from public.scripts_venda s where s.id = (p_dados#>>'{objecao,script_id}')::bigint
                                                                and s.ies_id = v_ies and s.aprovado_em is not null) then
      insert into public.scripts_usos(ies_id, script_id, oportunidade_id, objecao_id, autor) values (v_ies, (p_dados#>>'{objecao,script_id}')::bigint, o.id, v_obj, 'agente');
      feito := feito || 'script'::text;
    end if;
    feito := feito || 'objecao'::text;
  end if;
  if p_dados ? 'transferir' then
    if length(coalesce(trim(p_dados#>>'{transferir,motivo}'), '')) < 3 then raise exception 'Motivo da transferência obrigatório' using errcode = '22023'; end if;
    update public.oportunidades set humano_solicitado_em = now() where id = o.id;
    -- tarefa compatível com a etapa; se já houver uma aberta do mesmo tipo, só antecipa o prazo
    v_tipo := case o.etapa when 'novo' then 'primeiro_contato' when 'matricula_comercial' then 'agendamento' else 'follow_up' end;
    update public.tarefas set vence_em = least(vence_em, now() + interval '1 hour')
     where oportunidade_id = o.id and status = 'aberta' and tipo = v_tipo;
    if not found and o.etapa in ('novo','contato','inscrito','pre_matricula','matricula_comercial') then
    insert into public.tarefas(ies_id, oportunidade_id, tipo, canal, responsavel_id, vence_em)
    select v_ies, o.id, v_tipo, case when not p.optout_whatsapp and p.telefone is not null then 'whatsapp' when not p.optout_email and p.email is not null then 'email' else 'telefone' end,
           coalesce(o.responsavel_id, privado.distribuir(v_ies, o.curso_id)), now() + interval '1 hour'
      from public.pessoas p where p.id = o.pessoa_id;
    end if;
    perform privado.auditar(v_ies, 'agente.transferir', 'oportunidade', o.id::text, jsonb_build_object('motivo', left(p_dados#>>'{transferir,motivo}', 300)));
    feito := feito || 'transferencia'::text;
  end if;
  if coalesce((p_dados->>'descadastro')::boolean, false) then
    update public.pessoas set optout_whatsapp = true, optout_email = true where id = o.pessoa_id;
    perform privado.auditar(v_ies, 'titular.optout', 'oportunidade', o.id::text, jsonb_build_object('canais', jsonb_build_array('whatsapp','email'), 'por', 'agente'));
    feito := feito || 'descadastro'::text;
  end if;
  if p_dados ? 'perdido' then
    if o.etapa not in ('novo','contato','inscrito','pre_matricula') then raise exception 'Perda pelo agente só antes da matrícula comercial' using errcode = '22023'; end if;
    if length(coalesce(trim(p_dados#>>'{perdido,motivo}'), '')) < 3 then raise exception 'Motivo da perda obrigatório' using errcode = '22023'; end if;
    update public.oportunidades set etapa = 'perdido', motivo_perda = left(trim(p_dados#>>'{perdido,motivo}'), 300), versao = versao + 1 where id = o.id;
    update public.tarefas set status = 'cancelada', encerrada_em = now(), resultado = 'oportunidade perdida' where oportunidade_id = o.id and status = 'aberta';
    perform privado.auditar(v_ies, 'oportunidade.etapa', 'oportunidade', o.id::text, jsonb_build_object('de', o.etapa, 'para', 'perdido', 'motivo', p_dados#>>'{perdido,motivo}', 'por', 'agente'));
    feito := feito || 'perdido'::text;
  end if;
  if coalesce((p_dados->>'acolhimento')::boolean, false) then
    update public.registros_academicos set acolhido_em = coalesce(acolhido_em, now()) where oportunidade_id = o.id and o.etapa = 'confirmado';
    feito := feito || 'acolhimento'::text;
  end if;
  if cardinality(feito) = 0 then raise exception 'Nada a registrar' using errcode = '22023'; end if;
  perform privado.auditar(v_ies, 'agente.registrar', 'oportunidade', o.id::text, jsonb_build_object('itens', feito, 'direcao', v_dir));
  return jsonb_build_object('oportunidade_id', o.id, 'registrado', feito, 'etapa_comercial', privado.etapa_comercial(o.id), 'proxima_acao', privado.proxima_acao(o.id));
end $$;

revoke execute on function privado.scripts_padrao(bigint), privado.ies_scripts_padrao(), privado.script_json(public.scripts_venda), privado.objecao_resultado_script()
  from public, anon, authenticated;
revoke execute on all functions in schema public from public, anon;
grant execute on function public.rpc_scripts(bigint, text), public.rpc_salvar_script(bigint, jsonb, bigint), public.rpc_aprovar_scripts(bigint, bigint[], boolean),
  public.rpc_usar_script(bigint, bigint), public.rpc_registrar_objecao(bigint, text, text) to authenticated;
select privado.conceder_publico();
