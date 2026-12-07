# Matrícula 360° — interface de integração (RD Station, n8n e agente comercial)

Migração 37. Público: quem configura a integração (TI da instituição ou fornecedor do agente).

## 1. Princípios

- **O Matrícula 360° é a fonte da verdade.** Isso vale para a oferta, o limite de desconto, a etapa do candidato, os documentos e o registro acadêmico. O agente de IA conversa, mas **não decide preço nem etapa por conta própria**: ele pede ao sistema, e o sistema aplica as regras.
- **Autonomia de desconto no servidor.** Acima do limite, a proposta vira pedido para a coordenação, e o agente recebe a orientação de não confirmar o valor (Playbook §41). Um limite escrito apenas no prompt não protege: o candidato insistente consegue contorná-lo.
- **O agente não vê documentos nem dados pessoais do cadastro.** Ele vê só o que foi enviado, o que falta e o motivo de uma recusa. O CPF, o RG e o endereço ficam com a secretaria, no dossiê, que é auditado.
- **Desligamento imediato.** A instituição desliga o agente em Governança → Agente comercial e integrações. Desligado, o agente recebe o erro 503 e deve transferir o atendimento. Os leads continuam entrando.
- **Nada sai do sistema por conta própria.** Quem envia mensagem é o canal da instituição (RD Conversas ou Talos), orquestrado pelo n8n.

## 2. Acesso

| Item | Valor |
|---|---|
| Endereço | `https://<projeto>.supabase.co/rest/v1/rpc/<função>` (homologação: `jbimijcvvekomovodfze`) |
| Método | `POST`, corpo em JSON |
| Cabeçalhos | `apikey: <chave publicável sb_publishable_…>` e `Content-Type: application/json` |
| Chave de integração | Criada pelo gestor na tela do agente. Formato `m360_` + 64 caracteres. É mostrada uma única vez. |

A chave de integração vai no parâmetro `p_chave`. Ela também pode ir no cabeçalho `x-m360-chave`, com `"p_chave": null` no corpo.

Escopos:
- `leads`: só para a entrada de leads.
- `agente`: para o agente comercial.
- `envio` e `conversoes`: caixa de saída e conversões para anúncios (seções 7 e 8).
- `indicadores`: só leitura de números agregados, para a Vértice (seção 10). Essa chave não aceita outro escopo.
- `whatsapp`: só para as funções do canal WhatsApp nativo (seção 13), que ficam no próprio Supabase da instituição.
- `vertice_alunos`: só para a Vértice ler os alunos matriculados e devolver o resultado da acolhida (seção 14). Contém dados pessoais; essa chave não aceita outro escopo.

Recomendo uma chave por sistema, por exemplo "RD Station" e "Agente Talos".

**Nunca coloque a chave no prompt do modelo de IA.** Ela fica guardada nas credenciais do n8n.

**Limites:**
- 300 chamadas por minuto por chave;
- 5 links de portal por candidato por dia.

**Erros:** o corpo segue o padrão `{ code, message }`.

| HTTP | `code` | Significado |
|---|---|---|
| 401 | `28000` | Chave ausente, inválida ou revogada |
| 403 | `42501` | Escopo errado |
| 404 | `P0002` | Não encontrado, ou de outra instituição |
| 429 | `54000` | Limite atingido |
| 503 | `57014` | Agente desligado |
| 400 | `22023` | Regra de negócio. A mensagem diz o motivo e pode ser repassada ao fluxo. |

## 3. Funções

### 3.1 `rpc_api_lead` (escopo `leads`): entrada do lead

Pode ser chamada pela automação do RD Station Marketing (webhook) ou pelo n8n.

```json
{
  "p_chave": "m360_…",
  "p_dados": {
    "nome": "Nome Completo", "email": "pessoa@exemplo.com", "telefone": "(63) 99999-0000",
    "curso_id": 12, "coorte": "2027.1", "forma_ingresso": "vestibular",
    "origem": { "canal": "meta_ads", "campanha": "Vestibular 2027", "anuncio": "Vet-carrossel-02",
                "utm_source": "facebook", "utm_medium": "cpc", "utm_campaign": "vest27", "id_externo": "<id do lead no RD>" },
    "consentimento": { "aceito": true, "versao": 3, "texto": "<texto exibido na landing page>", "em": "2026-12-01T22:31:00-03:00" }
  }
}
```

**Base legal:**
- Envie `consentimento.aceito = true`, com o texto e a versão exibidos na landing page.
- Ou envie `solicitou_contato = true`, quando a pessoa pediu o contato. Nesse caso a base é procedimentos preliminares de contrato.
- Sem nenhum dos dois, o lead é recusado.

[Não verificado] A escolha da base legal para cada formulário deve ser validada juridicamente.

**Duplicidade:** a mesma pessoa (e-mail ou telefone) no mesmo curso e coorte devolve `status: "duplicada"`, com o id existente.

**Resposta:**

```json
{ "status": "criada", "oportunidade_id": 123, "pessoa_nova": true, "etapa": "novo" }
```

Guarde o `oportunidade_id` no RD Station CRM, num campo personalizado.

### 3.2 `rpc_api_ofertas`: oferta oficial e ficha dos cursos

Devolve, para cada curso:
- nome, turno, modalidade, campus e mensalidade;
- `autonomia_desconto_pct`, o limite do agente;
- `ficha`: duração, requisitos, rotina, diferenciais, situação regulatória, custos adicionais, condição vigente, início e observações. A instituição preenche a ficha na tela do agente.

Também devolve as bolsas ativas.

Recomendo atualizar o cache do agente a cada hora.

### 3.3 `rpc_api_localizar`: quem está escrevendo

Parâmetros: `p_telefone` ou `p_email`.

Devolve:
- o primeiro nome;
- os canais permitidos (respeita o descadastro);
- as oportunidades, com a etapa comercial.

Se `encontrado` vier `false`, crie o lead pela 3.1 antes de seguir. A chave precisa ter os dois escopos, ou use a chave de leads.

### 3.4 `rpc_api_situacao`: estado completo de uma oportunidade

Parâmetro: `p_op`.

Devolve:
- curso, autonomia, etapa e `etapa_comercial` (01 a 13);
- `qualificacao` e `pontuacao` (quente, morno ou frio no modelo do Playbook);
- canais permitidos;
- a proposta vigente;
- a situação do cadastro (`vazio`, `incompleto` ou `completo`);
- documentos pendentes, com o motivo da recusa;
- a confirmação da pré-matrícula e o registro acadêmico;
- **`proxima_acao`**: o que fazer agora, calculado por regra (seção 5).

### 3.5 `rpc_api_proposta`: condição comercial

Parâmetros: `p_op`, `p_desconto` (0 a 100) e `p_validade_dias` (1 a 7, padrão 3).

Comportamento:
- **Dentro da autonomia:** status `aprovada`, e o agente pode apresentar a condição.
- **Acima da autonomia:** status `pendente_aprovacao`, e a `orientacao` manda não confirmar o valor. A coordenação decide em Propostas, e o resultado chega pelos eventos (3.8).
- Uma proposta nova substitui a anterior.
- Leva a oportunidade até a etapa "inscrito", e cada passo fica registrado.

### 3.6 `rpc_api_fechar`: o candidato aceitou

Parâmetro: `p_op`.

Pré-requisito: proposta aprovada e vigente.

O que faz:
- abre a pré-matrícula;
- devolve `caminho_portal` (`/portal#<link pessoal>`), que deve ser montado sobre o endereço público do portal;
- invalida o link anterior. Use a mesma função para reenviar o link.

**O link vai só para o próprio candidato, no canal em que ele está falando.**

### 3.7 `rpc_api_registrar`: conversa e decisões

Parâmetros: `p_op` e `p_dados`. Todos os itens de `p_dados` são opcionais e combináveis:

```json
{
  "direcao": "entrada | saida",
  "resumo": "resumo da troca (3 a 1000 caracteres), sem dados sensíveis",
  "qualificacao": { "ingresso_imediato": true, "requisitos_atendidos": true, "investimento_compativel": false,
                    "objetivo": "…", "rotina": "…", "previsao_ingresso": "…", "responsavel_decisao": "…", "cidade": "…" },
  "objecao": { "categoria": "preco | horario | distancia | documentacao | concorrencia | credibilidade | tempo | familia | outra", "descricao": "…" },
  "transferir": { "motivo": "por que a equipe precisa assumir" },
  "descadastro": true,
  "perdido": { "motivo": "…" },
  "acolhimento": true
}
```

Efeitos:
- **Primeira mensagem enviada:** a oportunidade passa a "contato" e a tarefa de primeiro contato é concluída. Isso alimenta o tempo de resposta.
- **`transferir`:** marca a oportunidade, tira o candidato da fila do agente e antecipa a tarefa do responsável humano para 1 hora.
- **`descadastro`:** bloqueia WhatsApp e e-mail na hora (Playbook §20).
- **`perdido`:** só vale antes da matrícula comercial.

### 3.8 `rpc_api_eventos`: o que mudou

Parâmetro: `p_desde`, dentro dos últimos 30 dias.

Eventos:
- `proposta_decidida`;
- `documento_revisado` (com o motivo da recusa);
- `pre_matricula_confirmada`;
- `registro_academico` (cada passo);
- `matricula_efetivada`;
- `etapa`.

Cada evento traz a `etapa_comercial` atual. Faça a leitura a cada 5 minutos, guardando o último `ate`. Use esses eventos para:
- retomar o acompanhamento do candidato;
- atualizar a etapa no RD Station CRM.

### 3.9 `rpc_api_fila`: trabalho do agente agora

Parâmetro: `p_limite` (até 500).

Devolve as oportunidades com ação devida, em ordem de prioridade:
1. `responder`;
2. `recuperar_matricula`;
3. `cobrar_documentos`;
4. `cadencia` e `encerrar`.

Ficam de fora os transferidos para a equipe, os descadastrados e as etapas encerradas. Recomendo a leitura a cada 15 minutos, em horário permitido.

## 4. Etapa comercial (01 a 13), para o RD Station CRM

| Código | Etapa | Regra no sistema |
|---|---|---|
| 01 | Novo lead | etapa `novo` |
| 02 | Atendimento iniciado | `contato`, sem qualificação |
| 03 | Lead qualificado | `contato` com qualificação, ou `inscrito` sem proposta |
| 04 | Negociação | `inscrito` com proposta aprovada ou pendente |
| 05 | Proposta aceita | `pre_matricula`, portal ainda não usado |
| 06 | Pré-matrícula iniciada | `pre_matricula` com cadastro incompleto |
| 07 | Documentação pendente | cadastro completo e documento obrigatório faltando |
| 08 | Documentação recebida | obrigatórios enviados, conferência pendente |
| 09 | Aguardando registro acadêmico | `matricula_comercial`, documentos aprovados |
| 10 | Contrato enviado | transição, registrada como evento |
| 11 | Aguardando assinatura | contrato enviado ou assinado, ainda não efetivada |
| 12 | Matrícula efetivada | `confirmado` |
| 13 | Acolhimento | acolhimento registrado pelo agente |
| 00 | Perdido ou cancelado | — |

## 5. Próxima ação (cadência do Playbook §20 e recuperação §49)

| Tipo | Quando | O que o agente faz |
|---|---|---|
| `responder` | Há mensagem do candidato sem resposta registrada | Responder |
| `cadencia` | D0, D1, D3, D5, D7, D10 ou D15, contados da 1ª mensagem enviada sem resposta | Seguir o `objetivo` do passo: contato imediato, retomada objetiva, conteúdo relevante, evidência ou depoimento autorizado, investigar a dúvida, condição real vigente |
| `aguardar` | Dentro do intervalo, ou em formalização | Nada |
| `encerrar` | Ciclo de 15 dias concluído sem resposta | Mensagem de encerramento; registrar perda ou nutrição |
| `recuperar_matricula` | Pré-matrícula sem avanço há 24 h | Ajudar no portal, sem pedir documento pela conversa |
| `cobrar_documentos` | Documento obrigatório faltando há 24 h | Lembrar dos documentos pelo portal |
| `humano` | Transferido para a equipe | Nada: a equipe atende |

A resposta do candidato reinicia o ciclo. O descadastro, a matrícula e a transferência encerram a cadência.

[Não verificado] No WhatsApp Business, a mensagem fora da janela de 24 horas desde a última mensagem do candidato exige modelo aprovado pela Meta. As mensagens de D1 em diante devem usar modelos aprovados. Confirme com o provedor (RD Conversas ou Talos).

## 6. Fluxo sugerido no n8n

1. **RD Station → n8n → `rpc_api_lead`.** Grave o `oportunidade_id` no RD CRM.
2. **Mensagem do WhatsApp chega:**
   1. `rpc_api_localizar` e `rpc_api_situacao`;
   2. o agente responde;
   3. `rpc_api_registrar` (entrada e saída, com qualificação e objeção quando houver).
3. **Proposta:** quando o agente decide propor, `rpc_api_proposta`, e apresenta a condição só se ela vier `aprovada`.
4. **Fechamento:** com aceite explícito do candidato, `rpc_api_fechar`, e o link é enviado.
5. **A cada 15 minutos:** `rpc_api_fila`, e o agente age conforme a `proxima_acao`.
6. **A cada 5 minutos:** `rpc_api_eventos`, para atualizar a etapa no RD CRM e avisar o candidato:
   - documento recusado, com o motivo;
   - registro feito;
   - contrato enviado;
   - matrícula efetivada.
7. **Equipe:** usa Conversão e Matrículas → Registro acadêmico para registrar no E-Orbit, enviar o contrato e efetivar.

## 7. Envio de mensagens (escopo `envio`, migração 38)

Usado pelo n8n para tirar as mensagens da caixa de saída. Só funciona quando:
- o gestor ligou o **modo integrador** em Envios;
- a chamada acontece dentro da **janela de envio** configurada (horário de Brasília).

### 7.1 `rpc_api_saida`: retirar um lote

Parâmetros: `p_canal` (`email` ou `whatsapp`, opcional) e `p_limite` (1 a 200).

Cada item traz:
- `id`, `canal` e `origem` (régua, disparo ou fluxo);
- `para`: e-mail, ou telefone no formato 55DDDNÚMERO;
- `nome`, `assunto` e `corpo`, já com nome e curso preenchidos;
- `caminho_descadastro` (`/descadastro#<código>`), que deve ser montado sobre o endereço público do site.

O link de descadastro já vem substituído no `{{descadastro}}` do texto.

Comportamento da fila:
- a mensagem retirada fica **reservada** e não sai de novo no próximo lote;
- se não houver resultado em 30 minutos, ela volta para a fila, até 3 tentativas;
- antes de cada lote, o sistema confere de novo descadastro e contato válido.

### 7.2 `rpc_api_saida_resultado`: devolver o resultado

`p_itens` é uma lista com até 500 itens:

```json
[{ "id": 101, "status": "enviada", "id_externo": "<id do provedor>" },
 { "id": 102, "status": "falhou", "erro": "timeout" },
 { "id": 103, "status": "devolvida", "erro": "e-mail inexistente" },
 { "id": 104, "evento": "aberta" }, { "id": 104, "evento": "clicada" }, { "id": 105, "evento": "descadastro" }]
```

Efeitos:
- **`falhou`:** volta para a fila até a 3ª tentativa.
- **`devolvida`:** marca o contato como inválido.
- **`descadastro`:** vale para o canal da mensagem.

## 8. Conversões para anúncios (escopo `conversoes`)

### `rpc_api_conversoes`

Parâmetro: `p_desde`, dentro dos últimos 90 dias.

Devolve os eventos `lead`, `pre_matricula` e `matricula`, cada um com:
- data e oportunidade;
- valor de referência (mensalidade);
- `gclid`, `fbclid`, `utm_source` e `utm_campaign`;
- `email_sha256` e `telefone_sha256` (55DDDNÚMERO).

Restrições:
- só funciona com o compartilhamento ligado pelo gestor;
- só inclui quem deu **consentimento**.

O n8n envia esses eventos à API de conversões do Meta e às conversões offline do Google Ads. [Não verificado] Os formatos exigidos por cada plataforma devem ser conferidos na documentação delas.

## 9. Scripts de objeção (escopo `agente`, migração 40)

### `rpc_api_scripts`

Parâmetro: `p_categoria`, opcional. Categorias:

`preco`, `vou_pensar`, `financiamento`, `horario`, `distancia`, `documentacao`, `concorrencia`, `credibilidade`, `ead_qualidade`, `empregabilidade`, `tempo`, `familia`, `outra`.

Devolve **só os scripts aprovados pelo gestor** e disponíveis no WhatsApp. Cada script traz:
- frases típicas do candidato;
- objetivo;
- acolhimento;
- perguntas de investigação;
- resposta;
- evidências a mostrar;
- pergunta de avanço;
- o que não dizer.

Uso pelo agente:
- completar os `[colchetes]` **apenas** com a ficha oficial do curso (`rpc_api_ofertas`);
- se faltar o dado, transferir para a equipe.

Para registrar o uso e medir a taxa de superação, envie o `script_id` em `rpc_api_registrar`:

```json
{ "objecao": { "categoria": "preco", "descricao": "Achou caro", "script_id": 12 } }
```

O resultado (superada ou não) vem do tratamento da objeção pela equipe.

## 10. Indicadores para a Vértice (escopo `indicadores`, migração 43)

### `rpc_api_indicadores`

Uso: o BI e a área do reitor da Vértice leem os números de captação da instituição. A Vértice chama a função a partir do servidor dela (função de borda), nunca do navegador; a chave fica nos segredos do servidor.

Parâmetros:
- `p_chave`: a chave de integração, criada pelo gestor com o escopo **Indicadores para a Vértice**;
- `p_coorte`: opcional, `AAAA.1` ou `AAAA.2`. Sem ela, vêm as 3 coortes mais recentes com dados ou meta.

Resposta (`contrato: "m360.indicadores.v1"`), por coorte:
- `totais`: leads, inscritos, matrículas, ingressantes, perdidos, cancelados, meta, conversão e NPS;
- `custos`: investimento, custo por lead e custo por matrícula, em centavos. São institucionais, sem rateio por curso, e vêm `null` sem custo lançado ou sem base;
- `cursos`: para cada curso com oportunidades ou meta, os mesmos números, mais o atingimento da meta;
- `metodos`: como cada número é calculado.

Exemplo com números fictícios:

```json
{ "contrato": "m360.indicadores.v1", "instituicao": "…", "gerado_em": "…",
  "coortes": [ { "coorte": "2027.1",
    "totais": { "leads": 140, "inscritos": 56, "matriculas": 56, "ingressantes": 53, "perdidos": 84, "cancelados": 3, "meta": 98,
                "conversao": 0.3786, "nps": { "respostas": 18, "nps": 44, "suprimido": false } },
    "custos": { "investimento_centavos": 2421000, "custo_por_lead_centavos": 40350, "custo_por_matricula_centavos": 134500 },
    "cursos": [ { "curso_id": 7, "curso": "…", "turno": "matutino", "modalidade": "presencial", "campus": "…",
                  "leads": 27, "inscritos": 8, "matriculas": 8, "ingressantes": 7, "perdidos": 19, "meta": 18,
                  "atingimento_meta": 0.3889, "conversao": 0.2593, "nps": { "respostas": 3, "nps": null, "suprimido": true } } ] } ] }
```

Privacidade:
- nenhum nome, e-mail, telefone, documento, identificador de pessoa ou de oportunidade, nem texto livre;
- o NPS fica `null` (`suprimido: true`) abaixo de 5 respostas no recorte, para não expor ninguém;
- cada leitura é registrada em `api_chamadas` e aparece no uso das últimas 24 h da tela do agente.

Para cortar o envio, o gestor revoga a chave. A leitura para de funcionar na hora.

[Não verificado] O compartilhamento de números agregados com a Vértice deve estar previsto no contrato entre a instituição e a Vértice.


## 11. Coach ao vivo (escopo `agente`, migração 44)

### `rpc_api_coach`

Uso: o agente envia a mensagem do candidato e recebe o script da biblioteca que responde à objeção, já preenchido com nome, curso e instituição. A análise é por regra fixa (léxico de termos e frases típicas dos scripts), sem IA e sem serviço externo.

Parâmetros:
- `p_chave`: chave com escopo `agente` (o agente precisa estar ligado);
- `p_op`: a oportunidade;
- `p_mensagem`: a mensagem do candidato, de 2 a 2000 caracteres.

Resposta:
- `sugestoes`: até 3 scripts, **só os aprovados pelo gestor** e do canal WhatsApp, cada um com `confianca` (alta, média ou baixa), `motivos`, os passos do script e `texto` pronto (acolhimento, resposta e avanço);
- `alertas`: `desistencia` (pare, confirme e registre o descadastro), `sinal_compra` (pare de argumentar e avance, com a próxima ação), `desconto` (com o limite de autonomia do agente e o percentual pedido) e `canal_descadastrado`;
- `sem_correspondencia` e `categorias_disponiveis`, quando nenhum script serve;
- `contexto`: etapa, curso, autonomia de desconto do agente, objeções abertas, documentos, próxima ação, bolsas vigentes e descadastros;
- `ia`: `{ "disponivel": false }`. A versão com IA fica para ativação futura.

Exemplo resumido, com dados fictícios:

```json
{ "sugestao_id": 381, "canal": "whatsapp", "versao": "v1-deterministica",
  "categorias": [ { "categoria": "preco", "pontos": 8, "termos": ["caro", "valor"] } ],
  "sugestoes": [ { "script_id": 12, "codigo": "preco-caro", "categoria": "preco", "titulo": "…", "aprovado": true,
                   "pontos": 16, "confianca": "alta", "motivos": ["2 frase(s) típica(s) do script na mensagem", "termos de preco"],
                   "texto": "…" } ],
  "alertas": [], "sem_correspondencia": false, "contexto": { "etapa": "contato", "desconto_max_pct": 10, "…": "…" },
  "ia": { "disponivel": false, "ativo": false, "motivo": "…" } }
```

Regras para o agente:
- diante de `desistencia`, não argumente;
- pedido acima da autonomia: transfira para a equipe (`rpc_api_registrar` com `transferir`);
- complete os `[colchetes]` só com a ficha oficial (`rpc_api_ofertas`);
- para medir a superação, envie o `script_id` usado em `rpc_api_registrar`, como na seção 9.

Privacidade: o texto da mensagem não é guardado. O registro do coach tem só categorias, termos do léxico, alertas e scripts sugeridos, e é apagado depois de 180 dias.

## 12. Vídeos para o candidato (escopo `agente`, migração 45)

O vídeo fica hospedado fora do sistema: YouTube não listado, Vimeo, Google Drive ou o site da instituição. O Matrícula 360° guarda o link, a mensagem que acompanha, a aprovação e a medição de abertura. O agente só vê e envia vídeos **aprovados pelo gestor**.

### `rpc_api_videos`

Parâmetros: `p_chave` e `p_op`.

Devolve os vídeos que servem à oportunidade, nesta ordem: institucionais primeiro, depois os do curso (coordenação, apresentação do curso, depoimento). Cada item traz:
- `id`, `tipo`, `titulo`, `descricao`, `duracao_seg` e `apresentador`;
- `enviado_em` e `aberto_em`, quando houver envio;
- `envios`.

Use para decidir o envio:
- o institucional vai para quem ainda não conhece a instituição;
- o do curso vai quando o candidato mostrar interesse no curso;
- um vídeo por vez.

### `rpc_api_enviar_video`

Parâmetros: `p_chave`, `p_op` e `p_video`.

Registra o envio que o próprio agente vai fazer pelo WhatsApp e devolve:
- `texto`: a mensagem pronta, com o nome do candidato e o link;
- `link`: o link rastreável (`/v#<código>`), ou o link direto do vídeo se a instituição desligou o rastreio;
- `link_relativo: true`: o link veio sem domínio, porque a instituição não configurou o endereço público. Monte-o sobre o endereço do site, como o `caminho_descadastro` da seção 7.

Recusas:
- `409`: vídeo não aprovado, candidato descadastrado do WhatsApp, ou o mesmo vídeo já enviado nos últimos 7 dias;
- `429`: o candidato já recebeu 3 vídeos em 24 horas.

### Link público `/v#<código>`

Ao abrir, o candidato é levado ao vídeo, e a abertura fica registrada no envio e, quando o envio saiu pela caixa de saída, também como evento `clicada` da mensagem. A página não mostra nenhum dado do candidato. O link para de funcionar quando o vídeo é desativado, ou 365 dias depois do envio.

## 13. Canal WhatsApp nativo (escopo `whatsapp`, migração 46)

Estas funções servem às três Edge Functions da etapa 2 (`whatsapp-webhook`, `whatsapp-enviar` e `whatsapp-despachar`), não a um agente de IA. O robô de primeiro atendimento roda **no banco**, com regras fixas: quem chama só traduz o evento da Meta para o formato abaixo e envia o que o banco devolver. Projeto e desenho completos em `ATENDIMENTO-WHATSAPP.md`.

Com o canal desligado em Atendimento WhatsApp → Configuração, todas as funções devolvem `503` (`57014`). O `phone_number_id` do evento precisa ser o configurado na instituição; outro número devolve `404`.

### `rpc_api_wa_receber`

Parâmetros: `p_chave` e `p_evento`. O evento, já normalizado pela Edge Function:

| Campo | Conteúdo |
|---|---|
| `phone_number_id` | Número da instituição na Meta (obrigatório) |
| `wa_id` | Telefone do candidato, com DDI |
| `nome` | Nome do perfil no WhatsApp |
| `id_externo` | Identificador da mensagem na Meta. Repetido, o evento é ignorado (`duplicada: true`) |
| `tipo` | `texto`, `resposta` (toque em botão ou lista) ou `midia` |
| `texto`, `opcao_id` | Texto digitado; ou o `id` da opção tocada |
| `midia` | `audio`, `imagem`, `documento`… O arquivo **não** é baixado nem guardado |

Devolve `conversa_id`, `duplicada` e `saida`: as respostas do robô já reservadas para envio, cada uma com `id`, `para`, `tipo` (`texto`, `botoes` ou `lista`), `texto` e `opcoes`. Botões: lista de `{id, titulo}`. Lista: `{botao, itens: [{id, titulo, descricao}]}`.

### `rpc_api_wa_saida`

Parâmetros: `p_chave` e `p_limite` (padrão 50, máximo 200). Reserva e devolve as mensagens pendentes (respostas da equipe, vídeos), no mesmo formato de `saida`. Uma reserva sem confirmação volta à fila em 2 minutos; depois de 3 tentativas, a mensagem fica como `falhou`. Mensagem cuja janela de 24 horas fechou não é reservada: fica `falhou`, porque fora da janela só sai mensagem-modelo aprovada pela Meta [Não verificado: regra vigente da Meta a confirmar na ativação].

### `rpc_api_wa_status`

Parâmetros: `p_chave` e `p_itens` (até 500). Dois usos:
- resultado do envio: `{id, status: "enviada", id_externo}` ou `{id, status: "falhou", erro}`. A falha volta para a fila até a terceira tentativa;
- status da Meta: `{id_externo, status: "entregue" | "lida" | "falhou", erro}`.

Devolve `registrados` e `ignorados`. Status fora de ordem (por exemplo, `lida` de mensagem ainda reservada) é ignorado.

### O que o banco garante, independentemente de quem chama

- O candidato que escreve "sair" ou "parar" é descadastrado do WhatsApp na hora, e o robô para de responder até ele pedir para voltar.
- Reclamação, assunto jurídico, menor de idade, colégio ou curso técnico, aproveitamento de estudos, áudio e pedido de atendente vão para a fila da equipe.
- O robô não informa valor que não esteja na ficha oficial do curso e só envia link do portal quando existe proposta aprovada e válida; caso contrário, transfere.
- Inteligência artificial: desligada. A configuração recusa ligá-la nesta fase.

## 14. Alunos matriculados para a Vértice (escopo `vertice_alunos`, migração 47)

A matrícula efetivada vira evento; a Vértice lê os eventos, faz a acolhida do aluno e o convite ao Fato & Ordem, e devolve o resultado. Com a ponte desligada em Conversão e Matrículas → Alunos na Vértice, as duas funções devolvem `503` (`57014`).

### `rpc_api_vertice_alunos`

Parâmetros: `p_chave`, `p_apos` (último `evento_id` já processado; padrão 0) e `p_limite` (padrão 100, máximo 200).

Devolve `itens`, `ultimo_id` e `ha_mais`. Guarde `ultimo_id` e passe-o como `p_apos` na próxima leitura; repetir uma leitura é seguro, porque os eventos não somem ao serem lidos. Cada item:

| Campo | Conteúdo |
|---|---|
| `evento_id` | Ordem do evento na instituição |
| `tipo` | `efetivada`, `atualizada`, `cancelada` ou `removida` |
| `campos` | Em `atualizada`: o que mudou (`nome`, `email`, `celular`, `contato`, `cpf`, `numero_matricula`, `curso`, `coorte`) |
| `aluno.id_m360` | Identificador estável do aluno no Matrícula 360° (use como chave do lado da Vértice) |
| `aluno.nome`, `cpf`, `email`, `celular` | Celular no formato `+55DDDNÚMERO` |
| `aluno.aceita_whatsapp`, `aceita_email` | Falso quando o aluno pediu descadastro ou o contato é inválido: **respeite** |
| `aluno.menor_de_idade` | Indicador; os dados do representante legal não são enviados |
| `aluno.curso` | `id_m360`, `nome`, `turno`, `modalidade`, `nivel`, `campus` e `codigo_vertice` (código do curso na Vértice, ou nulo se a instituição ainda não fez a correspondência) |
| `aluno.coorte`, `numero_matricula`, `efetivada_em`, `situacao` | `situacao`: `efetivada` ou `nao_efetivada` (no momento da leitura) |
| `cancelada_em` | Em `cancelada` |

Em `cancelada` e `removida`, `aluno` traz só `id_m360`: desative o acesso (cancelada) ou apague os dados do aluno (removida). Os dados são montados no momento da leitura: um evento antigo relido traz o cadastro atual.

### `rpc_api_vertice_alunos_resultado`

Parâmetros: `p_chave` e `p_itens` (até 500). Cada item identifica o evento por `evento_id` (ou o aluno por `id_m360`, que aponta a última efetivação) e traz pelo menos um destes:
- `resultado`: `acolhido`, `pendente_curso` (curso sem correspondência), `erro` ou `ignorado`, com `detalhe` opcional (até 300 caracteres, **sem dado pessoal**) e `vertice_ref` opcional;
- `convite_fato_ordem`: `enviado`, `confirmado` ou `recusado`.

Devolve `registrados` e `ignorados`. Item de evento ainda não lido, de outra instituição ou com valor inválido é ignorado. `acolhido` marca a etapa comercial 13 (Acolhimento) na ficha do aluno.

