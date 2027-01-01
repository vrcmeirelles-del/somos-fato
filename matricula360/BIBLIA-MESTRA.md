# Matrícula 360° — Bíblia-Mestra cumulativa v0.2

# Incremento v0.2 — Redesign e evolução funcional
Data: 25/11/2026. Estado: especificação de desenvolvimento, não homologação.
A seção histórica v0.1 abaixo permanece integralmente preservada. Os estados de implementação daquela versão são históricos; os estados atuais devem ser verificados no repositório e ambiente de homologação.

## 1. Evidências da homologação
Fonte: oito capturas fornecidas pelo responsável do produto, ambiente https://matricula360-homologacao.onrender.com/ies/1/dashboard.
- Dashboard: coorte 2027.1, 24 oportunidades, 6 matrículas comerciais, 2 ingressantes, conversão 8,3%, meta 16, atingimento 12,5%, zero cancelamentos e projeção de 169 oportunidades. Fila MAIM com 24 tarefas abertas, zero atrasadas; apenas dez exibidas.
- CRM: Kanban com oito estados visíveis, importação deduplicada e cadastro de oportunidade; nomes repetidos requerem investigação, não provam duplicidade.
- Matrículas: validações documental, financeira e acadêmica separadas; controles de confirmação e cancelamento.
- Propostas: aprovação de descontos acima do limite, segregação declarada; exemplos repetidos exigem conferência de versões.
- Campanhas e Academia: explicitamente fora do piloto; páginas informativas, não módulos operacionais.
- Configurações: SLA, frequência de follow-up, capacidade, metas e auditoria em JSON.
- Master: duas IES fictícias, provisionamento, acessos e suspensão.
- Faixa informa dados sintéticos, IA e envio externo desativados; não comprova configuração efetiva do servidor.
Não foram inspecionados código remoto, RLS, persistência, logs ou execução autenticada. Não afirmar segurança ou funcionamento ponta a ponta com base em imagens.

## 2. Arquitetura funcional vinculante
| ID | Ambiente | Escopo mínimo | Prioridade |
|---|---|---|---|
| E01 | Central de Inteligência | Dashboard, BI por curso, metas, alertas, intervenções | P0 |
| E02 | Planejamento Estratégico | Diagnóstico comercial, objetivos, orçamento, metas semestrais, 5W2H, concorrência | P1 |
| E03 | Marketing e Captação | Campanhas, canais, landing pages, atribuição, custos; conectores desligados | P1 |
| E04 | CRM Educacional | Kanban, ficha, timeline, tarefas, agenda, distribuição, importação, busca | P0 |
| E05 | Funis Comerciais | Construtor versionado, etapas, scripts, cadências, metas por ingresso | P1 |
| E06 | Conversão e Matrículas | Propostas, bolsas, validações, ingresso, cancelamento e qualidade | P0 |
| E07 | Recuperação e Aceleração | Sales Farming, perdas, reingresso, protocolos, sprints | P2 |
| E08 | Academia de Captação | Onboarding, trilhas, rubricas, roleplay, PDI, reavaliação | P2 |
| E09 | Relacionamento Estudantil | Indicações, embaixadores, permanência, rematrícula | P3 |
| E10 | Governança Institucional | Master, escopos, configurações, auditoria, planos e integrações | P0 |

O portal comercial público permanece requisito M01; apresentar apenas capacidades comprovadas e identificar demonstrações. Não reescrever a aplicação: inventariar e evoluir o repositório existente.

## 3. Design system e experiência
- Menu lateral hierárquico, recolhível; cabeçalho institucional; breadcrumbs; filtros globais persistentes por IES, campus, curso, turno, modalidade, campanha e coorte; busca e navegação responsiva.
- Identidade própria: azul-marinho, azul tecnológico, branco e cinza-claro; contraste acessível, tipografia legível, componentes consistentes, foco visível e navegação por teclado.
- Remover selo técnico REACT; preservar indicação inequívoca de homologação e dados sintéticos.
- Cards com definição, período e origem da métrica; gráficos proporcionais aos dados, tooltips com valores reais, estados de carregamento, indisponibilidade, vazio, erro e sucesso.
- Ações destrutivas com confirmação, justificativa e autorização; feedback de sucesso somente após confirmação do servidor. Não criar botões decorativos.
- Dashboard: evolução temporal realizado versus meta, funil, origem, desempenho por curso e atendente, custos, qualidade da matrícula e fila de decisões. Filtros e detalhamento respeitam escopo.

## 4. CRM, conversão e operação
Candidato e oportunidade são entidades distintas. Uma pessoa pode ter múltiplas oportunidades legítimas; não unir apenas por nome. Normalizar identificadores autorizados, detectar conflitos e exigir revisão humana em correspondências ambíguas. Importação com prévia, relatório por linha, idempotência e trilha.
Cartão: curso, turno, coorte, ingresso, origem, responsável, última interação, próxima tarefa, SLA, proposta e score explicável. Ficha: timeline, documentos protegidos, objeções, propostas versionadas, tarefas, consentimentos e histórico de mudanças.
Pipeline configurável por modalidade; validar transições no servidor, inclusive drag-and-drop. Preservar estados existentes via mapeamento explícito. Histórico de etapa não deve ser sobrescrito. Propostas com validade, versão, moeda, memória de cálculo, limite e aprovação por pessoa diferente do criador. Não aprovar proposta expirada.
Matrícula comercial não equivale a ingresso efetivo. Secretaria valida documental e acadêmica; financeiro valida condição financeira, inclusive isenção formal; comercial não valida essas dimensões. Confirmar somente após três validações válidas; alterações posteriores requerem revalidação conforme regra institucional. Cancelamento justificado, auditado e refletido no BI.

## 5. MAIM 360° — catálogo de componentes
| Componente | Regra / saída | Prioridade |
|---|---|---|
| Score | Pontuação configurável por sinais objetivos de interesse e completude; razões explícitas | P1 |
| Distribution | Distribuição por escopo, capacidade, disponibilidade e desempate estável | P0 |
| Follow-up | SLA, estágio, elegibilidade, limite e próxima tarefa | P0 |
| Recovery | Oportunidades perdidas elegíveis, motivo e protocolo | P2 |
| Forecast | Meta restante, conversão observada, projeção e incerteza | P0 |
| Performance | Gargalos e indicadores por etapa/equipe, com denominadores | P1 |
| Learning | Lacunas em rubricas e recomendação de treinamento | P2 |
| Pricing | Limite, validade, custo e aprovação de ofertas | P0 |
| Quality | Pendências e divergências de validação e ingresso | P0 |
| Retention | Alertas de permanência e rematrícula com dados autorizados | P3 |
| Strategy | Propostas 5W2H vinculadas aos indicadores | P1 |
Fluxo: snapshot autorizado → regra pura versionada → proposta com justificativa → fila → aprovação quando necessária → revalidação → execução autorizada → auditoria e medição.
Chave idempotente por IES, oportunidade, regra, versão e evento/revisão; restrição única e transação para evitar duplicidade concorrente. Configurar timezone, limites, pausas, prioridade, orçamento e escopo. Inventariar scheduler e jobs existentes antes de criar novos. Execução programada somente após homologação e autorização de infraestrutura. Nenhuma API generativa, nenhuma mensagem externa; ação de simulação identificada como tal. Opt-out, elegibilidade, dados desatualizados e estados finais suprimem tarefas incompatíveis. Score não decide acesso à educação nem decisões laborais.

## 6. Dicionário mínimo de BI
| Indicador | Definição / regra |
|---|---|
| Oportunidades | IDs únicos no escopo e coorte; explicitar regra de inclusão |
| Matrículas comerciais | Fechamentos conforme evento e política de cancelamento explicitada |
| Ingressantes efetivos | Pessoas distintas com confirmação válida, reconciliadas com sistema acadêmico quando disponível |
| Conversão | Ingressantes efetivos / oportunidades da mesma coorte |
| Atingimento | Ingressantes efetivos / meta válida do mesmo escopo |
| Meta restante | max(meta - ingressantes, 0) |
| Oportunidades adicionais projetadas | ceil(meta restante / conversão observada não arredondada), se conversão positiva e amostra adequada |
| CPL | custo atribuído / leads elegíveis |
| Custo por matrícula | custo atribuído / matrículas, explicitando qual conceito |
| Receita potencial | soma das mensalidades ofertadas válidas, com período e natureza de projeção |
| Permanência 30/90 | ingressantes elegíveis com vínculo ativo na data de referência / coorte elegível |
Sem denominador ou fonte incompleta: N/D, nunca zero. Se meta cumprida: necessidade adicional zero; se meta não cumprida e conversão zero: projeção indisponível. Exibir cobertura, atualização, tamanho da amostra e regra de cancelamento. Paginação/aggregação completa no servidor; não limitar silenciosamente a 5.000 linhas. Comparar coortes e períodos equivalentes. Na captura, 14/(2/24)=168 sob a fórmula proposta; o valor 169 pode decorrer de arredondamento intermediário ou outra regra, a investigar. Não alterar sem reproduzir.

## 7. Planejamento, campanhas e aceleração
Planejamento com objetivos, metas por curso, orçamento, responsáveis, prazos, 5W2H, indicadores e revisão periódica. Campanhas com canal, coorte, vigência, orçamento, atribuição de origem, custo e resultados; distinguir atribuição desconhecida. Integrações Meta, Google, TikTok e WhatsApp opt-in, desligadas por padrão.
Protocolos próprios adaptados às referências: oferta educacional, networking/convênios, prospecção autorizada, webinar, evento, recuperação de base, embaixadores e indicações. Cada protocolo: elegibilidade, responsável, prazo, checklist, meta, custo e resultado. Sprints com entregas, impedimentos e reavaliação. Concorrência baseada em fontes verificáveis, datas e revisão humana; sem inventar ofertas.

## 8. Academia e relacionamento
Trilhas SDR, Closer, Farmer, liderança, produtos, ética e LGPD. Playbooks editáveis por funil, incluindo preparação, acolhimento, diagnóstico, apresentação, condições e próximos passos. Roleplay com cenários sintéticos, avaliação humana por rubricas versionadas, evidências, PDI, formação e reavaliação longitudinal. Competências: comunicação, escuta, domínio técnico, negociação ética, objeções, registro e disciplina operacional. Nenhuma nota automática definitiva por texto ou IA.
Relacionamento: indicações rastreáveis, embaixadores com regras transparentes, onboarding de ingressantes, acompanhamento 30/90 dias e rematrícula; integrações acadêmicas opcionais. Não presumir ausência de aluno a partir de dados incompletos.

## 9. Governança, segurança e infraestrutura
Manter GitHub, banco, autenticação e Render independentes de Vértice e Fato & Ordem. Reutilizar infraestrutura atual do próprio produto se confirmada. Master provisiona e concede escopos sem acesso automático a candidatos. RBAC granular por operação, IES, campus, curso; escopo nulo não significa curinga. Autorização em servidor e RLS, não apenas filtros UI. Testar acesso direto a APIs, alteração de IDs, revogação, escalonamento e exportação. Segredos somente no servidor. Auditoria legível com detalhe técnico restrito, sem PII desnecessária. Minimização, retenção, opt-out e base legal; documentos privados. Não contratar serviços, aplicar migração remota ou publicar produção sem autorização específica.

## 10. Backlog de investigação e aceite
| ID | Evidência / hipótese | Teste obrigatório |
|---|---|---|
| R01 | Nomes repetidos no CRM | Duas pessoas homônimas, mesma pessoa em dois funis, importação repetida |
| R02 | Propostas aparentemente repetidas | Reenvio idempotente, versões legítimas, aprovação por terceiro, expiração |
| R03 | Projeção 169 | Reproduzir coorte, fórmula, arredondamento final, taxa zero, meta cumprida |
| R04 | 24 tarefas de primeiro contato | Elegibilidade por etapa, estado final, opt-out, reexecução e concorrência |
| R05 | Campos de metas vazios apesar de valores no BI | Carregamento, edição, persistência, isolamento, erro de rede |
| R06 | Agrupamento por curso inclui turno/modalidade | Conferir chave de agrupamento, filtro e totais |
| R07 | Botão Disparar em modo desativado | Simulação clara, nenhuma entrega externa, registro de tentativa |
| R08 | Auditoria JSON bruto | Visualização legível sem perder evento original; acesso restrito |
| R09 | **homologado e publicado** | Banco: estrutura, painel, permissões e agenda de outra IES → 404; listas sem cursos da outra IES; coordenação sem outros cursos nem por tabela. Navegador: /ies/2/crm e ?ies=2 não exibem dados da Beta |
| R10 | Campanhas e Academia informativas | CRUD, persistência, autorização, integração e testes antes de marcar concluído |
Além destes: testes de regressão v0.1, responsividade, teclado, contraste, loading/error/empty, paginação, limites de volume, cálculos, auditoria, transações e rollback. Usar dados sintéticos. Cada entrega exige PR, SHA, testes com saída, evidências de navegador, revisão de segurança e lista de pendências.

## 11. Ondas de entrega e reversão
P0: inventário do código e rotas; design system; dashboard; CRM; conversão; governança; R01–R09. P1: planejamento, campanhas, funis, MAIM ampliado. P2: recuperação, academia, competências. P3: relacionamento, permanência, rematrícula, integrações.
Cada onda deve ser incremental, com migrações compatíveis, feature flags desativadas por padrão para novas automações, backup e procedimento de reversão testado. Reverter UI por versão; pausar regras e scheduler; preservar eventos e registros históricos; não apagar matrículas para desfazer release.
Não marcar módulo como concluído por página estática, mock ou teste isolado. Estados: especificado, implementado, testado localmente, homologado, publicado; exigir evidência para cada avanço.

## 12. Referências e registro cumulativo
Referências conceituais: Scan_20261125_110622.pdf (13 páginas, operação e funis); Scan_20261125_112105.pdf (22 páginas, aceleração, formação e relacionamento); Scan_20261125_113230(1).pdf (36 páginas, processo de vendas e competências); Scan_20261125_114015.pdf (1 página, composição de ofertas). Total 72 páginas. Preservar autoria e desenvolver conteúdo próprio; não assumir eficácia ou valores comerciais anunciados. Oito capturas de homologação de 25/11/2026 (image(1).png a image(8).png).
| Versão | Entrega | Evidência | Pendência |
|---|---|---|---|
| v0.1 | Base local | Documento histórico e testes locais relatados | Infraestrutura e segurança |
| v0.2 | Atualização cumulativa de requisitos | Oito capturas e quatro materiais, análise visual | Inventário remoto, implementação e homologação |
Esta atualização é exclusivamente documental. Nenhum código remoto, banco, publicação ou configuração foi alterado. Nenhum teste de execução foi realizado nesta atualização.

## 13. Registro de conformidade do repositório (atualizado em 26/11/2026, verificável)
Estados conforme a seção 11: especificado → implementado → testado localmente → homologado → publicado. Cada estado tem evidência no PR #1 (`vrcmeirelles-del/somos-fato`, branch `ccr-c2153ae4-iykoe6`), em `docs/HOMOLOGACAO-PILOTO.md` e em `docs/DIAGNOSTICO-FASE2.md`.

**Decisão do responsável do produto (25/11/2026):** os quatro materiais de referência são **guia conceitual**. A plataforma desenvolve conteúdo próprio, adaptado ao ensino superior; não reproduz textos, nomes de métodos, valores ou estruturas proprietárias.

**Leitura dos materiais nesta sessão:** os originais de 1 página (`114015`) e de 13 páginas (`110622`) foram lidos diretamente, por OCR e inspeção visual, e são consistentes com esta Bíblia. Os de 22 e 36 páginas foram recebidos; seu conteúdo está consolidado nesta v0.2 e pode ser conferido por página sob demanda.

### 13.1 Ambientes
| ID | Estado | Evidência / pendência |
|---|---|---|
| E01 Central de Inteligência | **publicado (homologação), conforme §6 após a migração 9** | `rpc_central` (migração 8). Dashboard com filtros globais, funil por alcance, evolução semanal, origem, curso, turno, modalidade, atendente, receita, alertas e fila de intervenções. Navegador 83/83 no site publicado. **Divergência D1 em 13.4** |
| E02 Planejamento Estratégico | **publicado e homologado (migração 12)** | Plano por coorte (diagnóstico, orçamento, revisão periódica), aprovação com segregação (quem cria não aprova), objetivos com realizado calculado dos dados (N/D sem base), orçamento previsto × alocado × gasto, ações 5W2H travadas após aprovação (só status muda), concorrência com fonte http(s), data de coleta e revisão por outra pessoa. **Pendente:** metas semestrais por curso integradas ao plano (hoje em Configurações) |
| E03 Marketing e Captação | **publicado e homologado (migração 12)** | Campanhas com canal, vigência, orçamento e código de atribuição; atribuição no cadastro e na importação (código inexistente recusado); atribuição desconhecida explícita; custos idempotentes com estorno motivado; CPL e custo por ingressante com método e N/D; filtro global de campanha na Central. Integrações Meta/Google/TikTok/WhatsApp desligadas. **Pendente:** landing pages |
| E04 CRM Educacional | **publicado e homologado (migração 10)** | Kanban com arrastar validado no servidor (transição inválida recusada, cartão permanece; perda exige motivo), busca (nome; e-mail/telefone só para perfil pleno), filtros combinados (coorte, curso, forma, somente meus, SLA vencido), cartão com score/SLA/último contato, ficha com linha do tempo única (auditoria legível + interações + objeções), objeções com tratamento, agenda comercial, reatribuição pelo gestor com motivo e transferência de tarefas, alerta de possível duplicidade sem mesclagem. Banco 213/213; navegador no site publicado 90/90. **Pendentes:** funis configuráveis (E05, P1), mesclagem assistida de duplicidades |
| E05 Funis Comerciais | **publicado e homologado (migração 13)** | Funil padrão por IES com mapeamento 1:1 das etapas oficiais (legado preservado; IES nova nasce com funil padrão); funis por modalidade e/ou forma de ingresso; versões rascunho → publicada (imutável) → arquivada; oportunidade presa à versão de origem; subetapas mapeadas às etapas oficiais (transição oficial segue validada no servidor); roteiro e SLA por etapa; cadência como guia sem envio; metas de conversão por forma com desempenho. **Pendente:** geração automática de tarefas pela cadência (depende do MAIM Follow-up configurável) |
| E06 Conversão e Matrículas | **publicado** | Validações por papel, confirmação atômica, cancelamento auditado, proposta ativa única (migração 7), segregação. Pendente: memória de cálculo e moeda explícitas na proposta |
| E07 Recuperação e Aceleração | **publicado e homologado (migração 15)** | Base perdida com elegibilidade recovery-v1 (carência, até 2 anos, base legal consentimento/legítimo interesse, não anonimizado, canal sem opt-out, sem oportunidade aberta no curso; revalidada na reativação); protocolos próprios (tipo, responsável, prazo, checklist, meta, custo, resultado obrigatório para concluir); reativação sem sobrescrever histórico (mesma coorte: perdido → contato auditado; outra coorte: nova oportunidade vinculada); resultados e custo por reativação; sprints com entregas, impedimentos e reavaliação obrigatória |
| E08 Academia de Captação | **publicado e homologado (migração 16)** | Trilhas próprias e editáveis (SDR, Closer, Farmer, liderança, ética e LGPD) com progresso; rubrica versionada nas 7 competências; roleplay só com cenários sintéticos; avaliação humana com evidência, avaliador ≠ avaliado, finalizada imutável, transparente ao avaliado, sem nota automática; PDI com reavaliação; histórico longitudinal. **Pendente:** playbooks por funil integrados aos roteiros (hoje os roteiros ficam nas etapas do funil) |
| E09 Relacionamento Estudantil | **publicado e homologado (migração 17)** | Vínculo nos marcos 30/90/rematrícula (150 dias) por secretaria/gestão, com fonte obrigatória fora de "ativo" e correção auditada; sem registro = desconhecido (nunca evasão presumida); permanência §6 com cobertura e N/D quando incompleta, mínimo observado rotulado; onboarding com modelo editável; indicações rastreáveis por código no cadastro e importação; embaixadores ingressantes com regras publicadas, aceite datado e sinalização de novo aceite quando as regras mudam; sem cálculo de pagamento. **Pendente (P3):** integração acadêmica opcional para alimentar o vínculo |
| E10 Governança Institucional | **publicado e homologado (migração 11)** | Abrangência explícita do escopo (instituição, campus ou curso; nulo não é curinga), escopo por campus, matriz de permissões por operação conferida por teste contra as RPCs, página Perfis e permissões, exportação CSV com contato só para gestor e auditoria sem PII, visibilidade por atribuição (atendente vê só as suas; gestor vê a equipe — decisão de 26/11/2026), Master com abrangência. **Pendente:** planos comerciais e integrações |

### 13.2 Backlog de investigação (seção 10)
| ID | Estado | Resultado |
|---|---|---|
| R01 | reproduzido | Homônimos com e-mails distintos criados pelo roteiro E2E; deduplicação por identificador correta. Pendente: alerta de correspondência ambígua com revisão humana |
| R02 | **homologado** | Até 4 propostas ativas por oportunidade → regra de proposta ativa única com substituição auditada; 5 → 0 no banco real |
| R03 | **homologado e publicado (migração 9)** | 169 = artefato de precisão numérica (14 ÷ (2/24) truncado = 168,000…0067 → ceil 169). Pela fórmula desta Bíblia, com aritmética exata, o valor é 168 |
| R04 | **homologado** | 18/20 tarefas de primeiro contato inelegíveis → encerramento e bloqueio por etapa (gatilhos); 22 → 0 no banco real |
| R05 | **homologado** | `rpc_metas`; a tela carrega as metas cadastradas (E2E: Direito = 10) |
| R06 | reproduzido | Somas íntegras. A chave de curso concatena o turno, e "EAD" está cadastrado como turno. Pendente: separar curso, turno e modalidade na apresentação e revisar o domínio de turnos |
| R07 | **homologado** | Botão "Disparar" removido; "Envio externo desativado" explícito; RPC registra a tentativa |
| R08 | **homologado** | Auditoria em linguagem institucional, com registro técnico preservado |
| R09 | testado localmente | Rotas antigas redirecionadas; IDOR por URL e por API com 404 no banco real. Pendente: bateria específica /ies/N × ?ies=N |
| R10 | especificado | Campanhas e Academia não marcadas como concluídas (apenas P1/P2 no menu) |

### 13.3 MAIM
| Componente | Estado |
|---|---|
| Distribution | publicado (escopo, capacidade e desempate estável por carga e ID). Pendente: disponibilidade |
| Follow-up | publicado (SLA, limite, supressão, elegibilidade por etapa). Pendente: estágios configuráveis e próxima tarefa |
| Forecast | publicado, **com divergência D1** |
| Pricing | publicado (limite, validade, aprovação por terceiro, proposta ativa única). Pendente: custo e memória de cálculo |
| Quality | parcial (alertas de pendência de validação) |
| Score | publicado: regra determinística `score-v1` (0–100) com razões ponto a ponto; nunca usada para decidir ingresso; visível só a comercial/gestor |
| Strategy | publicado (parcial): ações 5W2H vinculadas a objetivos com indicador e realizado calculado |
| Performance | **publicado e homologado (migração 14)**: conversão, perdas, permanência e parados por etapa com denominador; gargalo só com amostra ≥ 10; indicadores por atendente (gestão vê a equipe; atendente, a própria linha); recomendações `performance-v1` com justificativa, sem execução; aviso de não uso isolado para decisões laborais |
| Recovery | **publicado e homologado (migração 15)**: elegibilidade recovery-v1 com motivo explícito, seleção, atribuição e reativação auditada |
| Learning | **publicado e homologado (migração 16)**: learning-v1 — lacuna = nível ≤ 2 na avaliação humana finalizada mais recente; histórico e módulos recomendados |
| Retention | **publicado e homologado (migração 17)**: retention-v1 — alertas de registro pendente, risco declarado e rematrícula próxima; sem envio |

### 13.4 Divergências — decididas em 25/11/2026; migração 9 aplicada, homologada e publicada (local 184/184; navegador no site publicado 83/83)
- **D1:** indicador oficial pela §6 com aritmética exata (cenário R03 = 168). O método por pipeline aparece como "cenário complementar", identificado. Amostra mínima **configurável por IES, padrão 30**: abaixo dela, N/D com motivo.
- **D2:** receita potencial = soma das mensalidades ofertadas válidas.
- **D3:** conversão de destaque = ingressantes ÷ oportunidades da coorte.

Texto original das divergências, antes da decisão:
- **D1 — Forecast.** A migração 7 substituiu a fórmula da seção 6 por uma taxa sobre oportunidades decididas, descontando o pipeline esperado (hoje: 7 a 8), em vez de `ceil(meta restante ÷ conversão observada)` (hoje: 168).
  - A seção 6 é vinculante: a implementação deve voltar a ela, com aritmética exata, N/D com conversão zero, zero com meta cumprida, e com tamanho da amostra e cobertura exibidos.
  - O método por pipeline só permanece como **cenário complementar identificado**, se o responsável aprovar.
  - O critério de "amostra adequada" não está definido nesta Bíblia: requer decisão.
- **D2 — Receita potencial.** Hoje = mensalidade da proposta aceita ou mensalidade cheia, mais pipeline ponderado. A seção 6 define "soma das mensalidades ofertadas válidas, com período e natureza de projeção": alinhar.
- **D3 — Conversão no card principal.** Hoje o destaque é a taxa sobre decididas. A seção 6 define conversão = ingressantes ÷ oportunidades da coorte: inverter o destaque.

### 13.5 Fase P4 — ponta a ponta digital (análise de concorrência de 26/11/2026; migrações 18–21)
Detalhe e fontes em `docs/ANALISE-CONCORRENCIA.md`. Decisão do responsável (26/11/2026): construir tudo o que falta para o "360°", seguindo pela captação pública.

| Lacuna | Estado | Implementação |
|---|---|---|
| L1 Formulário público de captação | **publicado (migração 18)** | `/f/:endereço` sem login; consentimento LGPD versionado com hash do termo; campanha; campo-isca, tempo mínimo e limites por origem (hash diário do IP), formulário e e-mail; resposta neutra |
| L2 Portal do candidato | **publicado (migração 18)** | Link secreto de 244 bits (só o hash no banco; 90 dias; no fragmento da URL); sem e-mail; link só para cadastro novo ou gerado pela equipe; opt-out e solicitações do titular (acesso, correção, eliminação) tratadas pelo gestor |
| L3 Documentos protegidos | **publicado (migração 19)** | Checklist por forma de ingresso; PDF/JPG/PNG conferidos pelo conteúdo, até 3 MB, SHA-256; versões preservadas; download auditado; revisão com motivo; exigência antes da validação documental ligável por IES. Arquivos no banco (trade-off: 500 MB no plano Free; migrar para Storage quando houver função de servidor autorizada) |
| L4 Processo seletivo online | **publicado (migração 20)** | Prova agendada (vagas), ENEM conferido por pessoa, redação só no horário (envio único) corrigida por pessoa com parecer; sistema só sugere; decisão humana justificada; resultado visível após divulgação; divulgado não muda |
| L5 Matrícula online | **publicado (migração 21) e reforçado (migração 22, aplicada em 26/11/2026)** | Aceite pelo portal com proposta aprovada e vigente e contrato versionado. A migração 22 acrescenta: CPF com dígito verificador; data de nascimento e representante legal para menores de 18 anos; código de 6 dígitos (em simulação enquanto o envio estiver desligado); três declarações separadas; evidência única com SHA-256 (contrato, condições, identificação, declarações, confirmação, origem e data); comprovante HTML para o candidato e para a equipe (consulta da equipe auditada); arrependimento em 7 dias pelo portal; cláusulas em destaque com `**`. **[Não verificado] enquadramento jurídico: a validar pelo jurídico.** Cobrança: integração desligada |
| L6 Comunicação omnicanal | **publicado em modo simulação (migração 21)** | Modelos por gatilho; régua sob comando sem duplicar; bloqueio por opt-out, anonimização e base legal; texto para envio manual; abertura/clique N/D. Envio real exige provedor e autorização |
| L7 Eventos e visitas | **publicado (migração 20)** | Vagas, inscrição pelo formulário ou equipe, check-in, conversão de presentes |
| L8 Integração acadêmica | **parcial (migração 21)** | Importação de vínculos por planilha (idempotente, com relatório). Conexão direta: desligada |
| L9 Mídia e marketplaces | **parcial (migração 21)** | Importação de custos por planilha (idempotente); leads por importação do CRM com código de campanha. Conexões diretas: desligadas |
| L10 Atendimento conversacional | travado (IA) | IA só para ajuste fino, depois da operação fechada (§13.7) |
| L11 Alerta precoce acadêmico | especificado | Depende da L8 |

### 13.6 Ciclo de vida completo — segunda rodada da concorrência (L12 a L22; migrações 23 a 30)
Detalhe e fontes em `docs/ANALISE-CONCORRENCIA.md` §4. Decisão do responsável (26/11/2026): "Siga pela onda A sem esquecer da B e C". Na onda C só entram as partes sem custo externo.

| Lacuna | Onda | Estado | Implementação |
|---|---|---|---|
| L12 Bolsas e financiamento | A | migração 23 | ProUni (50/100%), FIES, financiamento privado e próprio, convênio e bolsa institucional; vagas, cumulatividade e cursos; pedido pela equipe ou pelo portal (com declaração de veracidade); decisão humana segregada (quem pede não decide) e justificada; etapa externa informada (sem consulta a MEC ou bancos) |
| L14 Rematrícula ativa | A | migração 24 | Campanha por período com termo versionado, foto dos elegíveis (sem evadidos nem transferidos), bloqueio por categoria e motivo, aceite pelo portal com o CPF da matrícula e o representante do menor, recusa com motivo, taxa sobre elegíveis. Não grava vínculo acadêmico |
| L15 Sucesso do aluno | A | migração 25 | Trilhas por motivo (padrão editável), roteamento para o papel da trilha com menos casos, prazo pela prioridade, passos, notas, agendamento, encaminhamento e resolução; caso automático quando o aluno recusa a rematrícula no portal; aviso de não registrar dado sensível |
| L22 2FA e acessibilidade | A | migração 26 e interface | TOTP do Supabase Auth (gratuito); exigência por IES; checagem em todas as RPCs e política restritiva em todas as tabelas. Auditoria axe-core (WCAG 2.1 AA) em 54 telas: a única violação (tabelas roláveis sem acesso por teclado) foi corrigida |
| L17 Captação em campo | B | migração 27 | Escolas, visitas, palestras e feiras; QR code de inscrição pelo celular do aluno; modo feira sem internet (fila no aparelho, service worker, sincronização idempotente com consentimento por cadastro); painel por visita e por escola |
| L16 Pesquisas | B | migração 28 | NPS, escala, opção e texto; públicos: candidato, ingressante, aluno e perdido; resposta pelo portal; resultados agregados e sem identificação, N/D abaixo do mínimo |
| L19 Banca e aproveitamento | B | migração 29 | Rubrica com pesos, avaliadores mínimos, avaliação às cegas e terceiro avaliador quando a divergência passa do limite; decisão só com a banca completa. Aproveitamento de estudos com equivalências, carga, parecer e semestre sugerido, mostrado no portal |
| L21 Conversas | C (parte interna) | migração 30 | Mensagem recebida colada pela equipe, fila aguardando resposta com o prazo de atendimento (SLA). **WhatsApp e SMS reais: desligados, dependem de fornecedor e custo** |
| L13 Financeiro | C (parte interna) | migração 30 | Pendências por planilha (idempotente), inadimplência, negociação e bloqueio da rematrícula em lote sob comando. **Cobrança real: desligada** |
| L18 Polos e parceiros | C (parte interna) | migração 30 | Sede, polo próprio e polo parceiro; meta; funil e receita mensal por unidade; acesso do parceiro pelo escopo de campus. **Repasse: só a regra em texto, sem cálculo de pagamento** |
| L20 Egressos | C (parte interna) | migração 30 | Conclusão com consentimento e interesses; oferta de pós-graduação ou segunda graduação que cria oportunidade sem duplicar |

**Aplicação:** migrações 23 a 30 aplicadas pelo responsável em 26/11/2026, um arquivo por migração. Depois disso: 140/140 na homologação ponta a ponta e 66 telas sem violação de acessibilidade nem erro.

Integrações registradas (todas desligadas, com pedido de ativação auditado): e-mail, SMS, WhatsApp, cobrança, assinatura certificada, Meta Ads, Google Ads, TikTok Ads, sistema acadêmico e marketplaces de bolsas.

### 13.8 BI da alta gestão (migração 32)
Para gestor e reitoria com abrangência da instituição. Mostra o consolidado de todas as IES em que a pessoa atua (visão da mantenedora) e cada IES em separado, sempre por coorte e comparado com a coorte anterior.
- **Captação:** os mesmos cálculos da Central.
- **Receita e eficiência:** receita mensal dos ingressos, ticket médio, desconto médio ponderado e renúncia estimada com bolsas; payback do custo de aquisição.
- **Retenção:** permanência em 30 e 90 dias e rematrícula.
- **Gestão do aluno:** inadimplência, casos do aluno e NPS.
- **Alertas executivos por regra fixa:** atingimento abaixo de 60% (crítico) ou de 80%; coorte sem meta; inadimplência acima de 10%; casos vencidos; rematrícula abaixo da meta; desconto médio acima de 25%; payback acima de 6 mensalidades; NPS negativo.
- **Regras de cálculo:** só números agregados, sem dado pessoal. Taxas consolidadas são recalculadas sobre as somas, nunca como média de percentuais. Sem base de cálculo, o indicador aparece como N/D com o motivo.
- **Saídas:** exportação em CSV e impressão (ou PDF).
- **Gráficos (migração 34):**
  - ingressos por coorte contra a meta (últimas 4 coortes);
  - evolução semanal de matrículas e ingressos;
  - leads por coorte e funil da coorte;
  - leads por origem;
  - ingressos por curso contra a meta;
  - motivos de perda;
  - inadimplência por faixa de atraso;
  - casos do aluno por motivo;
  - renúncia por programa de bolsa.
- **Regras dos gráficos:**
  - SVG próprio, sem biblioteca externa, desenhado na largura real da tela;
  - cores validadas para daltonismo, uma escala por gráfico;
  - legenda, valores escritos, leitura ao passar o mouse e tabela para leitores de tela;
  - no consolidado, os dados das IES são somados.

### 13.9 Implantação de novos clientes e ambiente de demonstração (migrações 35 e 36)
**Implantação** (Governança → Implantação; o Master também atua pelo Painel Master):
- **Convites por link.** O Master gera para qualquer IES; o gestor, para a própria. Cada convite define perfil e abrangência e vale de 1 a 30 dias. Só o hash do código fica no banco, e o sistema não envia e-mail.
- **Entrada da pessoa.** Ela cria a conta (ou entra com a que já tem) e aceita o convite. O e-mail precisa ser o do convite. Tudo é auditado.
- **Cadastro do gestor:** campus e cursos.
- **Checklist de 14 itens**, calculado a partir do que já está configurado.

**Demonstração e treinamento:**
- **Criação:** o Master cria uma IES fictícia com 5 cursos e carga sintética de 4 coortes, que alimenta todas as telas e o BI.
- **Convite coletivo:** só existe na demonstração e serve para uma turma inteira.
- **Restauração:** apaga o movimento e recria a carga; mantém configuração, equipe, convites e auditoria. Os leads em aberto são distribuídos entre os atendentes que já entraram.
- **Aviso fixo** em todas as telas da IES de demonstração.
- **Fora do BI consolidado** de quem atua em IES reais.

**Pendente: decisão do responsável sobre o e-mail de confirmação de conta.** [Confirmado na documentação do Supabase] Sem SMTP próprio, o Supabase só envia e-mail para os membros da equipe do projeto. Caminhos:
- desligar a confirmação de e-mail em Authentication → Providers → Email (sem custo; o convite secreto passa a ser a prova);
- ou configurar um SMTP próprio, por exemplo Resend, SES ou Brevo (exige conta e credenciais).

### 13.7 Diretriz de automação e IA (decisão do responsável, 26/11/2026)
> "Tudo que for feito pode ser feito por algoritmo, automações, você faz. Deixar a IA só para ajuste fino. É por isso que eu travei a IA na Bíblia."

1. **Automação determinística sem custo: ativada.** Toda rotina que um algoritmo resolve com regra explícita roda sozinha, pelo agendador do banco (pg_cron, de hora em hora). Cada regra pode ser ligada ou desligada por IES, tem parâmetros, histórico de execuções e auditoria. Ver a migração 31 e a tela Governança → Automações.
2. **Limites que a automação não cruza:**
   - não envia nada para fora (a régua roda em simulação até haver fornecedor autorizado);
   - não decide o que é reservado a pessoas (admissão, resultado do seletivo, bolsa, desconto acima do limite);
   - regra que afeta direito do aluno nasce desligada (bloqueio de rematrícula por inadimplência).
3. **IA: travada.** Entra depois que a operação estiver fechada, só para ajuste fino (por exemplo, calibrar a cadência e os parâmetros das regras, redigir textos para revisão humana, resumir históricos). Ativar exige nova decisão do responsável, com fornecedor, custo, base legal e avaliação de impacto.

| Regra | Padrão | O que faz |
|---|---|---|
| Cadência comercial (MAIM) | ligada | Follow-ups de leads parados (respeita opt-out e o limite de tentativas), pendências de validação, redistribuição de tarefas sem dono |
| Régua de comunicação | ligada | Gera as mensagens dos modelos ativos, em simulação |
| Expirar propostas | ligada | Propostas vencidas passam a expiradas |
| Rematrícula | ligada | Inclui novos elegíveis e encerra campanhas vencidas |
| Escalonar casos | ligada | Roteia casos sem dono e eleva a prioridade dos vencidos |
| Casos financeiros | ligada | Abre caso de apoio para pendência vencida (padrão: 30 dias) |
| Bloqueio por inadimplência | **desligada** | Bloqueia a rematrícula de inadimplente (padrão: 60 dias). Recomenda-se validação jurídica antes de ligar |
| Limpeza técnica | ligada | Apaga códigos de confirmação expirados |

### 13.10 Agente comercial externo e pré-matrícula sem integração acadêmica (migração 37, 01/12/2026)
Decisão do responsável para o UNITOP: começar a campanha sem integrar o E-Orbit. A venda, a negociação, a coleta de dados e documentos e o acompanhamento ficam automatizados; a equipe faz o registro acadêmico manual e a formalização do contrato. O Playbook Comercial UNITOP 2.0 e a proposta "UNITOP Sales AI 1.0" passam a alimentar o Matrícula 360°.

1. **Ajuste da diretriz 13.7.** A IA conversacional entra **fora** do núcleo, no canal de atendimento da instituição (Talos ou RD Conversas, orquestrado pelo n8n), e só age pela interface de integração com chave própria. O núcleo continua determinístico:
   - preço, autonomia de desconto, etapa, pontuação, cadência e fila são calculados por regra no banco;
   - acima da autonomia, a proposta vira decisão humana;
   - o agente não vê documentos nem dados de cadastro;
   - o agente pode ser desligado na hora pela instituição.
   Ativar o agente em produção ainda depende de: fornecedor e contrato de tratamento de dados, avaliação jurídica, ensaio e implantação em degraus (docs/unitop/ESPECIFICACAO-AGENTE-COMERCIAL.md §5).
2. **Formalização por instituição:** `contrato_online` (o aceite no portal é o contrato) ou `pre_matricula`. Na pré-matrícula, o aceite confirma o interesse com termo próprio, e a efetivação exige número de matrícula do sistema acadêmico, contrato assinado e as três validações.
3. **Telas novas:**
   - Governança → Agente comercial e integrações: chaves, autonomia, formalização, modelo de pontuação e ficha oficial dos cursos;
   - Conversão e Matrículas → Registro acadêmico: fila e dossiê auditado;
   - portal: cadastro completo com CEP.
4. **Pontuação do Playbook (§8)** como modelo opcional, por instituição. Continua proibido usar pontuação para decidir ingresso.
5. **Fora da fase 1:** Colégio e cursos técnicos (dados de menores e outra estrutura de produto) e integração com o E-Orbit (fase 2).

### 13.11 Marketing próprio: substituição do RD Station (migração 38, 01/12/2026)
Decisão do responsável: substituir o RD Station.

1. **Entram no sistema:**
   - páginas de captação por blocos (`/p/<endereço>`);
   - atribuição por UTM, gclid e fbclid, com ligação automática à campanha pelo código;
   - segmentos;
   - disparos aprovados pelo gestor;
   - fluxos de nutrição com parada automática;
   - caixa de saída única para régua, disparos e fluxos;
   - descadastro por link;
   - importação da base do RD com base legal explícita;
   - relatório de desempenho com custo por lead e por matrícula.
2. **A diretriz de envio externo continua valendo.** O padrão é simulação. O envio real só acontece com o modo integrador ligado pelo gestor e a chave de envio usada pelo n8n, dentro da janela de horário e pelo canal que a instituição autorizar e contratar.
3. **Conversões para anúncios** (e-mail e telefone em SHA-256, com gclid e fbclid): desligadas por padrão e só para quem deu consentimento. Não há pixel de terceiros nas páginas.
4. **Plano de corte e riscos:** docs/unitop/SUBSTITUICAO-RD-STATION.md. Interfaces: docs/unitop/API-INTEGRACAO.md, §7 e §8.

### 13.12 Scripts de objeção (migração 40, 02/12/2026)
1. **Biblioteca de scripts.** São 26 scripts originais, com base no Playbook (§9, §11, §12 e §41), em 13 categorias de objeção. Quatro categorias são novas: "vou pensar", financiamento, qualidade do EaD e empregabilidade.
2. **Estrutura fixa de cada script:** acolher → investigar (uma pergunta por vez) → responder → mostrar evidências → avançar, mais o que não dizer. Os dados de curso e condição ficam entre [colchetes] e são completados só com a ficha oficial.
3. **Governança.**
   - A equipe consulta e usa todos os scripts.
   - Gestor e coordenação editam. Toda edição gera nova versão e volta a exigir aprovação.
   - O agente de IA só recebe scripts aprovados pelo gestor.
4. **Medição.** O uso fica ligado à objeção. Quando a objeção é marcada como superada ou não, o resultado entra na taxa de superação de cada script, que serve para revisar os roteiros com dados.

### 13.13 Scripts de situação e reputação online (migração 41, 02/12/2026)
1. **Quatro scripts de situação** entram na biblioteca de cada instituição (30 no total): visualizou e não respondeu; quem decide não responde; ameaça de avaliação negativa em troca de desconto; resposta a reclamação pública. Regra fixa: desconto nunca é trocado por avaliação, e a resposta pública não expõe dados do titular.
2. **Convite para avaliar no Google.** Toda resposta de pesquisa de aluno ou ingressante gera o convite, qualquer que seja a nota. Não há filtro por satisfação (review gating) [Não verificado: conferir a política vigente do Google]. O convite sai pela caixa de saída (simulado até o envio real ser ligado), com descadastro obrigatório, base legal e no máximo um por pessoa a cada 180 dias. Sem link configurado, ninguém é convidado.
3. **Nota baixa vira atendimento.** Nota até o limite (padrão 6) abre caso de prioridade alta para aluno (ou anota no caso já aberto) e tarefa de contato para candidato em negociação. É um fluxo paralelo: não bloqueia nem substitui o convite.
4. **Governança.** Gestor configura link, canal, texto e nota de alerta (auditado). Equipe comercial e coordenação veem o resumo de 90 dias e as notas baixas em aberto. A regra "Reputação online" roda nas automações horárias e pode ser desligada.
5. **Demonstração (migração 42).** Link de avaliação fictício (exemplo.invalid), pesquisas de ingressantes e de alunos com respostas fictícias das últimas semanas, convites só simulados, notas baixas convertidas em casos e tarefas (um caso resolvido e um em atendimento). A migração 42 também corrige o "Restaurar demonstração", que falhava depois da primeira rodada da regra de reputação, e os telefones fictícios repetidos que faziam "Criar demonstração" falhar em algumas instituições.

### 13.14 Integração com a Vértice: indicadores agregados (migração 43, 03/12/2026)
Decisão do responsável (03/12/2026): a Vértice fica integrada ao Matrícula 360° pela API, só com números. Os bancos, a autenticação e o Render continuam separados.
1. **Escopo "indicadores".** O gestor cria uma chave só com esse escopo (o banco recusa misturar com outro). A chave vive nos segredos da função de servidor da Vértice, nunca no navegador.
2. **O que sai.** `rpc_api_indicadores`, por coorte e por curso: leads, inscritos, matrículas, ingressantes, perdidos, meta, atingimento, conversão, NPS e custos institucionais (investimento, custo por lead e por matrícula, sem rateio por curso). Nenhum dado pessoal, identificador de pessoa ou de oportunidade, nem texto livre.
3. **Supressão.** NPS N/D abaixo de 5 respostas no recorte.
4. **Controle.** Cada leitura fica em `api_chamadas`, com o limite de 300 por minuto. Revogar a chave corta a leitura na hora.
5. **Pendente [Não verificado].** O compartilhamento de números agregados com a Vértice deve constar do contrato entre a instituição e a Vértice.
6. **Alterada pela 13.18 (07/12/2026):** os alunos matriculados também passam à Vértice, com dados pessoais mínimos e chave própria.

### 13.15 Coach ao vivo (migração 44, 06/12/2026)
Pedido do responsável (06/12/2026): implantar a versão 1 e deixar a versão 2 para ativação futura.
1. **Versão 1, determinística.** O atendente cola a mensagem do candidato na ficha e recebe até 3 scripts da biblioteca (13.12), já preenchidos com nome, curso e instituição.
   - A objeção é identificada por um léxico de cerca de 200 termos em 16 categorias (as 13 de objeção mais sinal de compra, desistência e desconto) e pelas frases típicas de cada script.
   - Cada sugestão vem com confiança (alta, média, baixa) e o motivo.
   - Filtro por canal e por produto (graduação presencial, EaD, semipresencial, pós).
   - Sem script correspondente, o atendente escolhe a categoria.
2. **Alertas.**
   - Desistência ou pedido para parar: não sugere argumento.
   - Sinal de compra: manda parar de argumentar e mostra a próxima ação.
   - Desconto: mostra o limite do curso (do agente, na API) e marca crítico quando o pedido passa dele.
   - Canal com descadastro.
   - Contexto: objeções abertas, documentos, bolsas vigentes.
3. **Governança.**
   - Comercial, coordenação e gestor usam.
   - O agente comercial (`rpc_api_coach`) recebe só scripts aprovados, no WhatsApp.
   - Gestor e coordenação veem o resumo de 30 dias: uso, mensagens sem script (lacuna da biblioteca), alertas.
   - Gestor e coordenação ajustam o léxico da instituição, com peso 0 para desligar um termo padrão. Toda alteração é auditada.
   - Limite de 60 consultas por minuto por atendente.
4. **Privacidade.** O texto da mensagem não é guardado. Ficam só categorias, termos do léxico, alertas, scripts sugeridos e o escolhido, por 180 dias [Não verificado: prazo e base legal a validar com o DPO].
5. **Versão 2 (IA): preparada e travada.**
   - `ies.coach_ia_ativo` tem uma restrição no banco que impede ligar, e `rpc_coach_ia` recusa a ativação.
   - Ligar exige nova migração, autorização formal, provedor contratado e contrato de tratamento de dados.
   - Desenho previsto:
     - a IA só classifica a mensagem e ajusta o tom de scripts aprovados;
     - não cria condição, valor ou promessa;
     - recebe a mensagem sem identificação do candidato;
     - tem limites no servidor e registro de cada chamada;
     - o núcleo determinístico continua como reserva.
6. **Limites conhecidos da v1.** Não entende negação ("não está caro") nem ironia. Mensagens longas com várias objeções trazem a dominante primeiro. O léxico precisa de ajuste regional, que é feito pelo gestor.

### 13.16 Vídeos para o candidato (migração 45, 07/12/2026)
Pedido do responsável (07/12/2026): enviar vídeo institucional ao candidato e, escolhido o curso, o vídeo da coordenação ou do curso.
1. **Biblioteca.**
   - Tipos sem curso: institucional e "como ingressar".
   - Tipos do curso: coordenação e apresentação do curso.
   - Tipos com ou sem curso: depoimento e infraestrutura.
   - O vídeo fica hospedado fora (YouTube não listado, Vimeo, Drive ou site próprio). O sistema guarda só o link: nenhum armazenamento nem serviço pago.
2. **Governança.**
   - O gestor cadastra os institucionais. Gestor e coordenação cadastram os do curso; a coordenação, só os do próprio curso.
   - Só o gestor aprova. Só vídeo aprovado é enviado. Editar gera nova versão e exige nova aprovação.
   - Vídeo com pessoa (coordenação, depoimento) só é aprovado com a autorização de uso de imagem e voz registrada, incluindo onde está arquivada [Não verificado: modelo do termo a validar com o jurídico].
3. **Envio pela ficha.**
   - Três opções: WhatsApp e e-mail pela caixa de saída (respeitam descadastro, base legal e o modo simulação), ou "Copiar mensagem" para o atendente colar na conversa.
   - A mensagem padrão muda por tipo e pode ser trocada; usa {{nome}}, {{curso}}, {{instituicao}} e {{video}}.
   - O coach ao vivo (13.15) sugere o vídeo institucional diante de credibilidade ou concorrência, e o do curso diante de empregabilidade ou EaD.
4. **Medição.**
   - O link rastreável (/v#código) registra a abertura; a ficha mostra enviado e aberto, e a biblioteca mostra envios e a taxa de abertura.
   - Troca de prévia: a prévia do WhatsApp mostra o site, não a capa do vídeo. O gestor pode trocar pelo link direto (com capa, sem medir abertura).
   - Sem o endereço público do site configurado, o envio pela caixa de saída é bloqueado, para não sair link quebrado.
5. **Limites.** Um mesmo vídeo não é reenviado ao mesmo candidato em 7 dias, e cada candidato recebe no máximo 3 vídeos em 24 horas.
6. **Automação "Vídeos de boas-vindas" (desligada por padrão).**
   - Vale só para leads que chegam depois de a regra ser ligada (nada de disparo em massa para a base antiga), até 7 dias.
   - O lead recebe o institucional e, passado o intervalo (padrão 24 h), o vídeo do curso, com a coordenação primeiro.
   - Usa a caixa de saída: WhatsApp, ou e-mail quando o WhatsApp está bloqueado.
7. **Agente comercial.** `rpc_api_videos` e `rpc_api_enviar_video`: só vídeos aprovados, envio registrado como agente.
8. **Demonstração.**
   - Vídeos fictícios (exemplo.invalid), aprovados com autorização fictícia, além de envios e aberturas fictícios.
   - A página do link avisa que o vídeo é fictício.
   - Restaurar a demonstração mantém a biblioteca, para o apresentador poder trocar por links reais, e recria os envios.
9. **Próximo passo, fora do escopo.** Enviar o arquivo de vídeo como mídia nativa do WhatsApp exige hospedagem própria e o provedor de WhatsApp contratado; depende de autorização.

### 13.17 Atendimento WhatsApp nativo (migração 46, 07/12/2026)
Decisão do responsável (07/12/2026): o atendimento pelo WhatsApp fica **dentro** do Matrícula 360°, por conector próprio com a API oficial da Meta, e não em plataforma externa. **Altera a 13.10, item 1:** Talos ou RD Conversas com n8n deixam de ser o canal previsto; continuam possíveis como alternativa. Desenho completo em docs/unitop/ATENDIMENTO-WHATSAPP.md.
1. **Robô determinístico, sem IA.**
   - Identifica-se como atendimento automático, envia o aviso de privacidade e o vídeo institucional aprovado, pergunta graduação ou pós e lista os cursos.
   - Apresenta a ficha oficial do curso (valor, duração, turno, modalidade) e o vídeo do curso; nunca informa valor fora da ficha.
   - Cria ou reconhece o lead pelo telefone, com origem WhatsApp e base legal de procedimentos preliminares.
   - Link do portal só com proposta aprovada e válida; sem ela, transfere. O robô não negocia, não dá desconto e não decide ingresso.
   - A inteligência artificial fica desligada: a configuração recusa ligá-la nesta fase.
2. **Transferência obrigatória à equipe:** reclamação e assunto jurídico (urgente), menor de idade, colégio ou curso técnico, aproveitamento de estudos, áudio, pedido de atendente, dúvida em texto livre e duas mensagens não entendidas. A dúvida chega à fila já classificada pelo coach (13.15), com a prioridade alta para preço, financiamento e "vou pensar".
3. **Descadastro.** "Sair" ou "parar" descadastra do WhatsApp na hora, com auditoria; o robô fica em silêncio até o titular pedir para voltar, o que também é auditado.
4. **Tela Atendimento WhatsApp (CRM).**
   - Fila por prioridade e chegada, conversas em atendimento, minhas, com o robô e encerradas, e os indicadores de 7 dias.
   - A equipe assume, responde, envia vídeo aprovado, transfere, devolve ao robô e encerra; tudo auditado.
   - O coach ao vivo aparece ao lado da conversa.
   - Fora da janela de 24 horas da Meta, a resposta livre é bloqueada.
5. **Acesso.** Gestor e coordenação veem as conversas do curso; o comercial vê a fila, as que atende e as dos próprios candidatos; conversa ainda sem curso, a equipe da instituição. O telefone aparece mascarado na tela. Secretaria, reitoria, financeiro e master sem papel não acessam.
6. **Dados.** Mídia recebida não é baixada nem guardada; documentos entram só pelo portal. Texto das conversas apagado após 180 dias [Não verificado: prazo a validar com o encarregado de dados].
7. **Canal desligado por padrão.** Desligado, nada sai: o gestor testa no simulador, com telefones e nomes fictícios. Ligar exige o número na Meta, a chave de integração com o escopo `whatsapp` e as Edge Functions da etapa 2. Ambiente de demonstração não liga.
8. **Pendente (etapas 2 a 6):** Edge Functions, número de teste da Meta, ensaio com a equipe, número real, verificação da empresa e mensagens-modelo. O custo de mensagens-modelo da Meta exige autorização [Não verificado: tabela vigente].

### 13.18 Alunos matriculados para a Vértice: acolhida na efetivação (migração 47, 07/12/2026)
Decisão do responsável (07/12/2026): a matrícula efetivada no Matrícula 360° leva o aluno à Vértice, que faz a acolhida (boas-vindas e primeiro acesso) e o convite ao Fato & Ordem. A acolhida acontece na efetivação, sem esperar o prazo de arrependimento. **Altera a 13.14:** além dos números agregados, passam dados pessoais mínimos do aluno matriculado.
1. **O que vai para a Vértice:**
   - nome, CPF, e-mail, celular e preferência de contato (quem pediu para não receber WhatsApp continua sem receber);
   - curso (com o código do curso na Vértice), coorte, número de matrícula, data da efetivação e o indicador de menor de idade.
   - **Não vão:** documentos, RG, endereço e dados do representante legal. Ficam com a secretaria.
2. **Como vai.**
   - O Matrícula 360° não envia nada sozinho: registra eventos (efetivada, atualizada, cancelada, removida), e a Vértice os lê pela interface de integração, com chave de escopo exclusivo `vertice_alunos`.
   - O evento guarda só o código da oportunidade; os dados são montados no momento da leitura.
   - Alteração de nome, contato, CPF, número de matrícula, curso ou coorte gera um evento de atualização.
   - Cancelamento, inclusive por arrependimento, gera "cancelada" para a Vértice desativar o acesso. Eliminação de dados do titular gera "removida", sem nenhum dado.
3. **Retorno da Vértice.** A Vértice informa o resultado da acolhida (acolhido, curso sem correspondência, erro) e a situação do convite ao Fato & Ordem (enviado, confirmado, recusado). O aluno acolhido aparece na etapa comercial 13 (Acolhimento), e a acolhida fica na auditoria da ficha.
4. **Fato & Ordem.** O vínculo depende da confirmação do próprio aluno, do lado da Vértice. Nenhum sistema vincula sozinho.
5. **Governança.**
   - Nasce desligada. Para ligar, o gestor declara que o contrato com a Vértice cobre o compartilhamento; o banco registra quem declarou e quando [Não verificado: cláusula de tratamento de dados a validar com o jurídico e o encarregado de dados].
   - Ao ligar, o gestor pode incluir as matrículas efetivadas nos últimos 180 dias.
   - Tela Conversão e Matrículas → Alunos na Vértice: gestor e secretaria acompanham; só o gestor corresponde cursos, liga, desliga e reenvia. A tela mostra o nome, nunca o CPF.
   - Cada leitura da Vértice é auditada, sem dado pessoal na auditoria.
6. **Pendente.**
   - Do lado da Vértice: função de servidor que lê os eventos, cria o aluno no curso certo, envia as boas-vindas, convida para o Fato & Ordem e devolve o resultado. A sincronização de turma atual da Vértice vincula todos os alunos ao primeiro curso da instituição e precisa ser corrigida antes de ser reaproveitada.
   - **Canal decidido (07/12/2026): WhatsApp da Vértice com número próprio.** O número do atendimento comercial (13.17) continua só para candidatos; o aluno matriculado conversa com a Vértice. Contratar o número e o provedor exige autorização (serviço pago), e o envio real nasce desligado.

### 13.19 Vendedor externo: link pessoal e comissão de valor fixo (migração 48, 07/12/2026)
Decisão do responsável (07/12/2026): o vendedor externo recebe um link pessoal de matrícula. O candidato se inscreve por ele, ou o vendedor faz o cadastro, e o candidato fica vinculado a esse vendedor. Efetivada a matrícula (documentação validada), a comissão entra no extrato do vendedor.
1. **Valores.** Valor fixo por matrícula efetivada, não percentual:
   - pós-graduação R$ 150;
   - graduação presencial R$ 150;
   - EAD R$ 75 (semipresencial conta como EAD).
   A tabela é versionada por data de vigência. O valor fica congelado na efetivação: mudar a tabela não altera lançamentos já feitos. Exceção por curso fica para depois.
2. **Ciclo da comissão.**
   - **Carência:** 7 dias após a efetivação (ou até o fim do prazo de arrependimento registrado no aceite, o que for maior).
   - **A pagar:** passada a carência com a matrícula ainda efetivada.
   - **Paga:** o financeiro registra data e referência da NF/RPA. O pagamento acontece fora do sistema, um vendedor por vez.
   - **Cancelada:** matrícula desfeita na carência, ou cancelamento manual do gestor com motivo.
   - **Estorno:** matrícula já paga e desfeita em até 30 dias da efetivação gera lançamento negativo, descontado no próximo pagamento. O sistema recusa pagamento com total negativo.
3. **Disputa.** Candidato que já estava em atendimento entra como disputa, sem comissão até a decisão do gestor (com motivo). Isso vale para:
   - oportunidade ativa nos últimos 90 dias;
   - mesma pessoa, curso e período.
   Candidato já vinculado a um vendedor não muda de vendedor.
4. **Acesso.**
   - Papel novo `vendedor_externo`, por convite do gestor, sempre com abrangência da instituição.
   - O vendedor não enxerga o CRM nem as telas da equipe. Tem área própria ("Minhas matrículas e comissões") com:
     - o link;
     - o cadastro de candidato;
     - os próprios candidatos (nome, curso, etapa, documentos entregues ou pendentes);
     - o extrato.
   - Sem CPF, e-mail, telefone, conteúdo de documento, desconto ou validação.
   - Gestor, financeiro e reitoria veem Conversão e Matrículas → Vendedores e comissões. Só o gestor configura, decide disputas e cancela lançamentos. Gestor e financeiro registram pagamentos. A lista exporta CSV.
5. **Consentimento.** Pelo link, o próprio candidato aceita o termo do formulário de base. No cadastro feito pelo vendedor:
   - a base legal é procedimentos preliminares de contrato;
   - o vendedor declara que o candidato autorizou;
   - o candidato recebe o link do portal para conferir os dados e seguir sozinho.
   O sistema não simula consentimento.
6. **Governança.**
   - Nasce desligado. Ligar exige:
     - o formulário de base (cursos, período e termo);
     - os três valores da tabela;
     - a declaração do gestor de que a relação com os vendedores está formalizada em contrato.
   - O link usa as mesmas proteções do formulário público: campo-isca, tempo mínimo e limites por origem, e-mail e vendedor.
   - Tudo é auditado. Vendedor suspenso perde o link e o cadastro, mas continua vendo o próprio extrato.
   - Corrige falha antiga: a regra de papéis da tabela de escopos, removida na migração 11, volta a valer.
7. **Jurídico** [Não verificado]:
   - enquadramento como representação comercial (Lei 4.886/1965) ou prestação de serviço;
   - emissão de NF/RPA;
   - risco de vínculo de emprego.
   A validar com o jurídico. Playbook §28: comissão não pode estimular matrícula inadequada. A carência, o estorno e a disputa existem para isso. Termo de validação, Anexo V atualizado.

### 13.20 Prazo de atendimento da captação para a Vértice (migração 49, 01/01/2027)
Decisão do responsável (01/01/2027): o Matrícula 360° é o CRM da Vértice, e o prazo de primeiro atendimento é de 2 dias úteis. A Automação 360° da Vértice lê os números e gera os alertas de lead sem atendimento e de atendimento fora do prazo.
1. **Política.** `ies.sla_captacao_dias_uteis` (padrão 2; de 1 a 10). Dias úteis = segunda a sexta, fuso America/Sao_Paulo. A versão vai na resposta (`captacao-sla-v1-2du`) e muda quando o prazo muda.
2. **O que conta como atendimento.** Contato de saída registrado pela equipe (ligação, WhatsApp, e-mail, visita, reunião) ou tarefa de primeiro contato concluída. Não contam: anotação interna, mensagem recebida do candidato e resposta automática do agente.
3. **O que sai, por curso** (no bloco `atendimento` de `rpc_api_indicadores`; o contrato continua `m360.indicadores.v1`, acréscimo compatível):
   - `sem_atendimento`: oportunidades ainda em "novo", sem atendimento e com o prazo vencido (estoque atual);
   - `prazos_vencidos`, `no_prazo`, `fora_do_prazo` e `sem_registro`: oportunidades cujo prazo venceu nos últimos 30 dias (fluxo). `sem_registro` é a que avançou de etapa sem contato registrado: não entra como violação nem como atendimento.
   Vão também o código de curso da Vértice e os totais. Nenhum dado pessoal, identificador de pessoa ou de oportunidade, nem texto livre.
4. **Limites.** Feriados não são descontados (a resposta declara isso). Só leitura: nada é enviado, atribuído ou alterado.
5. **Testes.** `supabase/teste-local/131_testes_atendimento_captacao.sql`: 20 verificações (dias úteis, cada caso de atendimento, isolamento entre instituições e permissões). Aplicar: `supabase/APLICAR-049-NO-SQL-EDITOR.sql`.

---

# Anexo histórico — v0.1 integral

# Matrícula 360° — Bíblia-Mestra v0.1
25/11/2026 — produto independente, inicialmente ensino superior privado. Nome provisório. Não depende da Vértice ou Fato & Ordem; integrações futuras opcionais. IA e envios externos desativados. Nenhuma infraestrutura paga autorizada.

## Requisitos cumulativos
Preservar docs/REFERENCIA-COMERCIAL360.md como histórico conceitual. Os quatro documentos discutidos (13+22+36+1 páginas) são referências, não material proprietário a reproduzir; conferir originais antes de atribuições específicas. Sem promessas de resultado comercial. Adaptar SDR/Closer/Farmer, funis, protocolos de recuperação, playbooks, rubricas, academia, propostas, margens e fidelização.

| Código | Requisito | Estado |
|---|---|---|
| M01 | Página comercial responsiva | HTML local |
| M02 | Master e provisionamento de IES; autenticação, convites, perfis e permissões por operação/campus/curso | Pendente |
| M03 | Cadastro IES, unidades, cursos, turnos, modalidades, campanhas e metas | Modelo SQL parcial |
| M04 | CRM, importação deduplicada, histórico, formas de ingresso, pipeline versionado | Demo em memória; motor testado |
| M05 | MAIM: SLA, distribuição, cadências, supressão, aprovação e revalidação | Follow-up interno inicial; restante pendente |
| M06 | Bolsas, propostas, limites, validade, custos, margens e aprovação | Função de cálculo inicial |
| M07 | Matrícula comercial, documental, financeira e acadêmica separadas; ingresso efetivo e cancelamentos | Regra inicial de confirmação |
| M08 | Recuperação, indicação e reingresso | Backlog |
| M09 | BI por coorte, período, IES, curso, turno e atendente; indisponível distinto de zero | Métrica e simulador iniciais |
| M10 | Academia, scripts, rubricas, PDI, reavaliação e treinamento | Backlog |
| M11 | Permanência em 30/90 dias, rematrícula, concorrência e planejamento | Backlog |
| M12 | Integrações opcionais: WhatsApp, Meta, Google, TikTok, sistemas acadêmicos, Vértice, Fato & Ordem | Backlog; desligadas |

## Segurança e governança
Somente dados sintéticos nesta versão. Master não tem acesso irrestrito ao conteúdo de candidatos por padrão. Reitoria e gestores recebem escopos explícitos. Coordenador apenas cursos autorizados. Secretaria valida documentação/academia; financeiro valida condição financeira (incluindo isenção formal); comercial não valida as três dimensões. Perfis são modelos de permissões, não autorização via cliente. Auditoria imutável para usuários comuns, segregação de funções, idempotência, versionamento, proteção contra concorrência e revogação. LGPD: finalidade, base legal, minimização, retenção, exclusão, acesso, opt-out por canal; não importar listas sem origem e elegibilidade. Sem uso de pontuação para negar ingresso.

## Funis
Vestibular, ENEM, transferência, segunda graduação, portador de diploma (evitar duplicidade de categoria quando equivalentes), reingresso, indicação, convênios, visitas escolares, eventos, pós-graduação. Configurar por IES. Não contar uma mesma pessoa como múltiplos ingressantes no BI consolidado; reconciliar IDs com sistema acadêmico.

## Critérios de aceite
Testar duas IES e dois cursos por IES, usuário revogado, IDs adulterados, alteração direta de campos, conflito de versão, repetição de evento, zero vs indisponível, denominador por coorte, cancelamento, confirmação incompleta, opt-out, falta de base legal, desconto excessivo, ausência de envio externo. Homologar no navegador móvel e desktop; registrar evidências e riscos. Não publicar antes de autorização e validação.

## Estado da entrega
16 testes unitários locais. SQL é proposta não executada; não há login, API real, escrita remota, integração ou persistência. Demo apenas em memória. React/TypeScript/Tailwind, Supabase Auth, RLS, Render e GitHub são destino arquitetural, não componentes já implantados. Próxima entrega: projeto novo, migrações geradas via CLI, RPCs com autorização e auditoria transacional, UI autenticada e testes de isolamento reais. Preservar histórico e atualizar Bíblia a cada PR.


---

# Anexo — registro de implementação anterior (repositório, 25/11/2026)
Preservado integralmente em `docs/original/REGISTRO-IMPLEMENTACAO-2026-11-25.md`.
