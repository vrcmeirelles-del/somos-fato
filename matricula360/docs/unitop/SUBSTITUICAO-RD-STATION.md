# Substituição do RD Station pelo Matrícula 360°

Migração 38. Decisão do responsável em 01/12/2026: substituir o RD Station (Marketing e CRM).

## 1. O que cada função do RD vira

| No RD Station | No Matrícula 360° | Onde fica |
|---|---|---|
| Landing pages | Páginas de captação por blocos, publicadas em `/p/<endereço>`, com formulário, consentimento e contagem de visitas por origem | Marketing e Captação → Páginas de captação |
| Formulários | Formulários de captação, já existentes, agora com origem (UTM, gclid, fbclid, página) | Formulários de captação |
| Rastreamento da origem | UTM e identificadores de clique gravados no lead. Quando a `utm_campaign` é igual ao código da campanha, o lead fica ligado à campanha e ao custo | Automático |
| Segmentação | Segmentos por curso, etapa, coorte, origem, campanha, faixa de pontuação, tempo sem interação e data de entrada, com prévia de quantos podem receber | Segmentos, disparos e fluxos |
| E-mail marketing | Disparos para um segmento: rascunho pela equipe, aprovação e agendamento pelo gestor | Mesma tela |
| Automação de marketing (fluxos) | Fluxos de nutrição em até 12 passos, com parada automática quando o candidato responde, avança de etapa, pede atendimento humano ou se descadastra | Mesma tela |
| Pontuação de leads | Pontuação do sistema ou do Playbook (§8) | Agente comercial e integrações |
| Descadastro | Link de descadastro em um clique em toda mensagem (`{{descadastro}}`), sem login | `/descadastro` |
| Relatórios | Visitas, leads, pré-matrículas e matrículas por página, origem e campanha, com custo por lead e por matrícula | Desempenho de marketing |
| Integração com anúncios (conversões) | Interface de conversões com gclid/fbclid e e-mail e telefone em SHA-256. Desligada por padrão; só cobre quem deu consentimento | Envios → Configuração |
| RD Station CRM (funil de vendas) | CRM, funis, propostas, matrícula e registro acadêmico (já existiam) | CRM Educacional e Conversão |
| RD Conversas (WhatsApp) | Não substituído: o envio sai pelo provedor autorizado (Talos ou API oficial do WhatsApp), via n8n | Integrador |

## 2. Como as mensagens saem

1. **Origem das mensagens.** A régua, os disparos e os fluxos colocam as mensagens numa **caixa de saída única**. Antes de enfileirar, o sistema confere:
   - consentimento e base legal;
   - descadastro;
   - contato válido.
2. **Modo simulação (padrão).** As mensagens ficam registradas e nada sai.
3. **Modo integrador.** O gestor liga em Envios. A partir daí:
   - o n8n retira as mensagens com a chave de escopo `envio`, só dentro da **janela de horário** configurada;
   - envia pelo canal autorizado;
   - devolve o resultado: enviada, falhou, devolvida, aberta, clicada ou descadastro.
4. **Contato devolvido** (e-mail inexistente ou número inválido) é marcado e não recebe mais mensagens.

**Canal de envio: decisão da instituição.** O sistema não contrata nada sozinho.

| Opção | Custo | Observação |
|---|---|---|
| E-mail institucional (Google Workspace ou Microsoft 365) pelo n8n | Já existente | [Não verificado] Há limites diários de envio por conta. Serve para volumes pequenos e mensagens individuais |
| Provedor de e-mail em massa (ex.: Amazon SES, Brevo, Resend) | Pago por volume [Não verificado] | Indicado para disparos grandes. Exige configurar SPF, DKIM e DMARC no domínio |
| WhatsApp pela API oficial (Meta) ou pelo Talos | Pago por conversa [Não verificado] | Mensagem ativa fora da janela de 24 h exige modelo aprovado pela Meta |

## 3. Plano de corte (sugerido)

| Semana | Ação | Responsável |
|---|---|---|
| 1 | Cadastrar as campanhas com código (Campanhas e custos) e criar as páginas de captação dos cursos | Marketing |
| 1 | Trocar os links dos anúncios para as novas páginas, com UTM e `utm_campaign` igual ao código da campanha | Marketing |
| 1 | Exportar a base do RD em planilha, com nome, e-mail, celular, curso, consentimento e descadastro, e importar em Envios → Importar base | Gestor |
| 2 | Recriar no Matrícula 360° os fluxos de nutrição ativos no RD, ainda em simulação, e conferir as mensagens geradas na caixa de saída | Marketing |
| 2 | Configurar o n8n com a chave de envio, testar com contatos internos e ligar o modo integrador | TI |
| 3 | Desligar os fluxos e os formulários do RD. Manter o RD só para consulta histórica até o fim do contrato | Marketing |
| 4 | Conferir o relatório de desempenho e o custo por matrícula. Cancelar o RD conforme o contrato [Não verificado: prazo de aviso e multa] | Direção |

**Cuidados na migração:**
- **Base legal.** Quem não tiver consentimento registrado no RD só entra se o gestor escolher **legítimo interesse** e registrar a justificativa. [Não verificado] Essa escolha exige avaliação jurídica (LGPD, art. 7º, IX, e art. 10).
- **Descadastros.** Os descadastros do RD precisam vir na planilha (coluna opt-out). Quem já estava descadastrado continua assim.
- **Duplicidade.** Ninguém é duplicado. A pessoa é reconhecida por e-mail ou telefone, e a oportunidade por curso e coorte.
- **Rastreamento.** Não há pixel de terceiros nas páginas. A medição de anúncios usa as conversões enviadas pelo servidor, por meio da interface de conversões.
- **Domínio próprio.** As páginas podem ficar em `matricula.unitop.edu.br/p/...` com um apontamento de DNS (CNAME) para o site.

## 4. O que fica fora (por decisão ou custo)

- **Editor visual com imagens:** as páginas usam blocos de texto, cores e ícones. Imagens exigem armazenamento de arquivos, que é pago no plano atual. É possível incluir depois.
- **Teste A/B automático de páginas e assuntos:** pode ser feito com duas páginas e dois links com UTM diferentes, comparando no relatório.
- **Pixel do Meta e do Google na página:** substituídos pelas conversões enviadas pelo servidor. [Não verificado] Confirmar com a agência de mídia se isso atende à otimização das campanhas.
- **Publicação em redes sociais:** fora do escopo do RD Marketing usado pela instituição. Continua nas ferramentas próprias.
