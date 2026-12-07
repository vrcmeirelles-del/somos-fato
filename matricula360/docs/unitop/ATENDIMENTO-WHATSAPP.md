# Atendimento WhatsApp nativo do Matrícula 360°

**Situação:** conector nativo aprovado pelo responsável em 07/12/2026 (Bíblia §13.17). A **etapa 1 está implementada** (migração 46): banco, robô da fase 1a, tela de atendimento, simulador e conversas fictícias. Custo zero. As Edge Functions (etapa 2) ainda não existem; até lá, nenhuma mensagem sai para o WhatsApp.

**Diferenças entre a proposta e o que foi implementado:**
- a tabela de configuração chama-se `wa_config` (uma por instituição), e não `wa_numeros`;
- "Quero me inscrever" só gera o link do portal quando já existe **proposta aprovada e válida**; sem ela, a conversa vai para a fila com prioridade alta, para o consultor montar a proposta. O robô não cria proposta nem aplica desconto;
- a **fase 1b** (respostas automáticas autorizadas pelo gestor) **não** foi implementada: toda dúvida em texto livre vai para a fila, com as sugestões do coach;
- as funções da tela chamam-se `rpc_wa_painel` (fila e indicadores), `rpc_wa_conversa`, `rpc_wa_assumir`, `rpc_wa_responder`, `rpc_wa_enviar_video`, `rpc_wa_transferir`, `rpc_wa_devolver`, `rpc_wa_encerrar`, `rpc_wa_configurar` e `rpc_wa_simular`; as da Edge Function, `rpc_api_wa_receber`, `rpc_api_wa_saida` e `rpc_api_wa_status` (`API-INTEGRACAO.md` §13);
- os cursos ganharam o campo `nivel` (graduação ou pós), marcado pelo gestor na configuração do canal.


**Origem:** vídeo de referência "Seu WhatsApp atendendo sozinho" (agente de IA no WhatsApp em 8 passos), adaptado às regras do Matrícula 360° e ao Playbook Comercial UNITOP 2.0.

**Documentos relacionados:**
- `ESPECIFICACAO-AGENTE-COMERCIAL.md`: prompt, ferramentas e implantação em degraus do agente com IA;
- `API-INTEGRACAO.md`: funções `rpc_api_*`;
- Bíblia §13.7 (diretriz de automação e IA), §13.10 (agente externo), §13.15 (coach) e §13.16 (vídeos).

## 1. Decisão proposta: dentro do Matrícula 360°, não fora

O vídeo monta um sistema à parte: servidor próprio (VPS), memória própria, base do negócio própria e IA ligada desde o primeiro minuto. Para uma clínica, serve. Para uma IES, não, por três motivos:

1. **Duas fontes da verdade.** A oferta, o preço, a autonomia de desconto, a etapa e o histórico já estão no M360. Uma "memória" e uma "base do negócio" paralelas divergem na primeira mudança de preço.
2. **Dados pessoais fora do perímetro auditado.** Conversas com nome, telefone e curso ficariam num servidor sem RLS, sem auditoria e sem a política de retenção do sistema.
3. **IA no núcleo.** O vídeo põe o modelo para decidir tudo. A diretriz 13.7 manda o contrário: algoritmo no núcleo, IA só no ajuste fino.

Por isso a proposta é um **conector nativo**:
- o M360 continua sendo o cérebro e a memória;
- o canal WhatsApp passa a ser uma peça do próprio sistema;
- a IA é uma camada opcional, que nasce travada.

### Comparação

| Critério | Fora do M360 (modelo do vídeo) | Talos ou RD Conversas + n8n (Bíblia §13.10) | **Conector nativo (proposta)** |
|---|---|---|---|
| Fonte da verdade | Duplicada | M360, via API | M360, direto |
| Onde ficam as conversas | Servidor do fornecedor ou VPS | Plataforma do fornecedor | Banco do M360, com RLS, auditoria e retenção |
| Coach e vídeos (mig. 44 e 45) | Refazer | Integrar pelo n8n | Já disponíveis na tela de atendimento |
| Servidor a manter | VPS | n8n e a plataforma | Nenhum: Edge Functions do Supabase |
| Custo fixo | VPS + IA | Licença por atendente + n8n | [Não verificado] Só as mensagens da Meta; Edge Functions dentro da franquia do plano |
| IA | Obrigatória | Do fornecedor | Opcional, travada por padrão |
| Dependência de fornecedor | Alta (código próprio sem dono) | Alta (plataforma) | Baixa (API oficial da Meta) |

**Ponto que exige decisão:** isto altera a Bíblia §13.10, que previa o canal no Talos ou no RD Conversas. [Inferência] Um número de WhatsApp só fica ligado a uma integração da API oficial por vez. Se o UNITOP já contratou um dos dois para o número principal, o conector nativo exige:
- um número próprio para captação; ou
- a migração do número.

## 2. Os 8 passos do vídeo, traduzidos

| Passo do vídeo | No conector nativo |
|---|---|
| 1. Plano e arquitetura | Este documento |
| 2. App na Meta, credenciais e webhook | App da instituição na Meta; webhook numa Edge Function do Supabase com verificação de assinatura |
| 3. IA pelo OpenRouter | Fase 2 e opcional. Na fase 1, nenhum modelo de IA |
| 4. Memória | `wa_conversas` + `wa_mensagens` + histórico do CRM (já existe) |
| 5. Base do negócio | Ficha oficial dos cursos (`rpc_api_ofertas`), scripts aprovados (mig. 40 e 41), vídeos aprovados (mig. 45) |
| 6. Ferramentas ("o agente age") | Funções do M360: criar lead, enviar vídeo, gerar link do portal, transferir, descadastrar |
| 7. Testar até quebrar | Bateria de testes no banco + roteiro de ensaio da especificação do agente (§5) |
| 8. VPS | Desnecessária: as Edge Functions rodam no próprio projeto Supabase |

## 3. Arquitetura

```text
Candidato (WhatsApp)
   │
   ▼
Meta WhatsApp Cloud API ──webhook──▶ Edge Function  whatsapp-webhook
                                       │  1. confere a assinatura X-Hub-Signature-256
                                       │  2. descarta repetição (id da mensagem da Meta)
                                       │  3. chama rpc_wa_receber (chave de escopo "whatsapp")
                                       ▼
                                  Banco do M360
                                       │  privado.wa_robo(): máquina de estados determinística
                                       │  devolve as respostas a enviar
                                       ▼
                              Edge Function envia pela Graph API e registra o status
                                       │
Equipe ◀── tela "Atendimento WhatsApp" (fila, conversa, Coach, Vídeos, transferir, encerrar)
```

**Três Edge Functions:**
- `whatsapp-webhook`: recebe as mensagens e os status (enviada, entregue, lida, falhou).
- `whatsapp-enviar`: chamada pela tela quando o consultor responde. Só envia dentro da janela de 24 horas e com permissão `whatsapp.atender`.
- `whatsapp-despachar`: chamada pelo pg_cron a cada 5 minutos. Esvazia a caixa de saída do canal WhatsApp (cadência, régua e vídeos da automação) usando **modelos de mensagem aprovados pela Meta** quando a janela de 24 horas estiver fechada.

**Credenciais:**
- O token da Meta e o segredo do app ficam como segredos das Edge Functions, configurados no painel do Supabase. Nunca vão para o banco, para o chat ou para o repositório.
- A Edge Function fala com o banco por uma chave de integração `m360_` de escopo novo, `whatsapp`. Assim herda os mecanismos que já existem: limite por minuto, auditoria e desligamento imediato (503).

## 4. Fase 1: robô determinístico, sem IA

O robô faz o que uma regra resolve. Tudo o que exigir julgamento vai para a equipe, já com as sugestões do Coach.

### 4.1 Estados da conversa

| Estado | Quem responde |
|---|---|
| `robo` | Máquina de estados |
| `fila` | Ninguém ainda. Aparece na fila da equipe com prioridade e tempo de espera. |
| `humano` | Consultor atribuído. O robô fica mudo. |
| `encerrada` | Nova mensagem do candidato reabre em `robo` ou em `humano`, conforme a regra da IES. |

### 4.2 Roteiro do robô

1. **Primeira mensagem**
   - Identificação: "Aqui é o atendimento digital do UNITOP."
   - Link do aviso de privacidade.
   - Botões: Graduação | Pós-graduação | Falar com a equipe.
2. **Localiza ou cria o lead** pelo telefone, com origem `whatsapp` (mesma regra de `rpc_api_lead`).
3. **Vídeo institucional**, se houver um aprovado e ele ainda não tiver sido enviado (regras da migração 45: 7 dias sem repetir, no máximo 3 vídeos por dia).
4. **Escolha do curso** por lista interativa (modalidade → curso), montada a partir da ficha oficial.
5. **Ficha do curso**, com resposta fixa montada da ficha oficial:
   - valor oficial, duração, modalidade e turno;
   - vídeo do coordenador ou do curso;
   - botões: Quero me inscrever | Tenho uma dúvida | Falar com a equipe.
6. **"Quero me inscrever"**
   - Confirmação explícita: "Posso gerar seu link pessoal de inscrição?" [Sim] [Agora não].
   - Só com "Sim": `fechar` gera a pré-matrícula e o link do portal (mesma regra de `rpc_api_fechar`; limite de 5 links por dia).
7. **Texto livre** ("Tenho uma dúvida" ou qualquer frase)
   - O núcleo do Coach (mig. 44) classifica a mensagem.
   - **Fase 1a:** a conversa vai para a `fila`, com categoria, alertas e os 3 scripts sugeridos já visíveis para o consultor.
   - **Fase 1b (opcional):** responde sozinho só com scripts que o gestor marcar como "resposta automática autorizada", como horário de atendimento, endereço e documentos necessários. Nunca preço negociado, desconto, bolsa ou exceção.
8. **Palavras de saída** ("sair", "parar", "não quero mais"): descadastro do canal WhatsApp, confirmação e silêncio.
9. **Pedido de atendente, reclamação, menor de idade, Colégio ou técnico, aproveitamento, ameaça jurídica:** transfere na hora (mesma lista da especificação do agente, §3).
10. **Fora do horário de atendimento:** informa o horário e deixa na fila para o primeiro turno.
11. **Foto, PDF ou áudio recebidos:**
    - Não guarda o arquivo, só o tipo.
    - Responde que documentos entram só pelo portal.
    - Áudio vai para a fila.

### 4.3 Tela "Atendimento WhatsApp" (equipe)

- Fila (aguardando, minhas, todas), com tempo de espera e alerta de janela de 24 horas perto de fechar.
- Conversa completa, com a ficha do candidato ao lado.
- Painéis que já existem, reaproveitados:
  - **Coach ao vivo** com a última mensagem do candidato já preenchida;
  - **Vídeos para o candidato**, que passa a enviar direto pela conversa quando a janela estiver aberta.
- Ações: assumir, transferir, devolver ao robô, encerrar.
- Fora da janela de 24 horas, só modelos aprovados.
- Indicadores:
  - tempo de primeira resposta;
  - conversas resolvidas pelo robô × transferidas;
  - motivos de transferência;
  - links do portal gerados;
  - descadastros.

## 5. Fase 2: IA opcional, travada por padrão

Mesmo padrão do Coach v2 (mig. 44): a coluna `whatsapp_ia_ativo` nasce com restrição que impede ligar. Ligar exige migração nova e decisão do responsável, com fornecedor, contrato de tratamento de dados, custo e base legal (Bíblia §13.7).

Quando liberada, a IA entra **só no passo 7** (texto livre). O prompt e as ferramentas são os da `ESPECIFICACAO-AGENTE-COMERCIAL.md`, e a implantação segue os degraus do §5 daquele documento:

| Degrau | O que a IA faz |
|---|---|
| Ensaio | Responde a 30 conversas de teste, sem candidato real |
| Sugestivo | Redige a resposta na tela; o consultor revisa e envia |
| Atendimento | Responde sozinha até a proposta |
| Autônomo | Fecha dentro da autonomia (`rpc_api_proposta` decide; o modelo só pede) |

O vídeo usa o OpenRouter. [Não verificado] Para dados de candidatos, um intermediário a mais é mais um contrato de tratamento a validar. Preferir contrato direto com o provedor do modelo.

## 6. Dados (migração 46)

Texto original da proposta; os nomes finais estão na seção "Situação", no início.

| Tabela | Conteúdo | Observação |
|---|---|---|
| `wa_numeros` | IES, `phone_number_id` da Meta, nome exibido, horário de atendimento, `ativo` (nasce `false`) | Sem token |
| `wa_conversas` | IES, oportunidade, telefone, estado, consultor, `janela_ate` (última mensagem do candidato + 24 h), passo do robô | RLS por IES e curso, como o CRM |
| `wa_mensagens` | Conversa, direção, tipo, texto, id da Meta (único), status, autor (`robo`, `usuario`, `ia`), script ou vídeo usado | Retenção [Não verificado]: proposta de 180 dias para o texto, a validar com o encarregado de dados |

**Funções:**
- recepção: `rpc_wa_receber` (escopo `whatsapp`);
- motor: `privado.wa_robo`;
- tela: `rpc_wa_fila`, `rpc_wa_conversa`, `rpc_wa_responder`, `rpc_wa_assumir`, `rpc_wa_transferir`, `rpc_wa_encerrar`;
- configuração: `rpc_wa_configurar`.

**Permissões novas na matriz:** `whatsapp.ver`, `whatsapp.atender`, `whatsapp.configurar`.

**Testes:** bateria nova no padrão das anteriores, cobrindo:
- isolamento entre IES;
- janela de 24 horas;
- descadastro;
- repetição de webhook;
- confirmação obrigatória antes do link;
- transferências obrigatórias;
- limites;
- política de 2FA.

**Demonstração:** conversas sintéticas, sem número real.

## 7. Regras da Meta que o vídeo não mostra

Todas [Não verificado]: conferir na documentação oficial e na conta da instituição antes de implantar.

- **Verificação da empresa** no Gerenciador de Negócios e aprovação do nome exibido.
- **Janela de 24 horas.** Depois da última mensagem do candidato, a empresa só pode iniciar conversa com **modelo aprovado**. A cadência D1 a D15 precisa de modelos aprovados.
- **Cobrança.** A Meta cobra por mensagem de modelo, conforme a categoria (marketing, utilidade, autenticação). Respostas dentro da janela aberta pelo candidato tendem a não ser cobradas. Confirmar a tabela vigente para o Brasil.
- **Consentimento (opt-in)** antes de mensagens ativas. O formulário de captação precisa dizer isso.
- **Número.** Definir se é número novo ou o atual, e se o atual pode conviver com o aplicativo WhatsApp Business.
- **Limites de interface.** A lista interativa e os botões têm teto de itens, o que define o desenho do menu de cursos.
- **Ambiente de teste.** A Meta oferece número de teste para desenvolvimento. A homologação usa esse número e celulares da própria equipe, sem candidatos reais.

## 8. Plano de implantação

| Etapa | Entrega | Custo |
|---|---|---|
| 1 | Migração 46 + testes + tela de atendimento com conversas sintéticas (**concluída em 07/12/2026**) | Zero |
| 2 | Edge Functions + app de teste da Meta + número de teste | [Não verificado] Zero no ambiente de teste |
| 3 | Ensaio com a equipe (roteiro da especificação, §5) | Zero |
| 4 | Número real, verificação da empresa, modelos aprovados | Mensagens de modelo da Meta: **exige autorização** |
| 5 | Fase 1b: respostas automáticas autorizadas pelo gestor | Igual à etapa 4 |
| 6 | Fase 2: IA, se e quando liberada | Fornecedor de IA: **exige nova decisão** |

## 9. Decisões do responsável

1. ~~Conector nativo ou o canal previsto na Bíblia §13.10.~~ **Decidido em 07/12/2026: conector nativo.**
2. Número: novo, dedicado à captação, ou o atual.
3. Quem responde a fila, em que horário e com que meta de tempo de primeira resposta.
4. Quais respostas automáticas o robô pode dar sozinho na fase 1b.
5. Prazo de retenção do texto das conversas (com o encarregado de dados).
6. Autorização de custo para a etapa 4 (mensagens de modelo da Meta).
