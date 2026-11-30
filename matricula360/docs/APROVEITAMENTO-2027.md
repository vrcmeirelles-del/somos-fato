# Triagem e aproveitamento de estudos — implementação de 30/11/2026

Estado: implementado em branch de trabalho, testes locais concluídos. Migração remota, publicação e homologação de operação não executadas. Base: branch `ccr-c2153ae4-iykoe6` do próprio Matrícula 360°, serviço `matricula360-homologacao`, diretório `matricula360/web`.

## Comportamento

A seção de aproveitamento da ficha do CRM passa a acompanhar protocolo documental, pendências por item (motivo, responsável, solicitação, recebimento e conferência), instituição/curso de origem, evidências da data de ingresso, períodos declarado e provisório, matriz de destino, equivalências e parecer. Os arquivos continuam na seção Documentos existente; o protocolo referencia suas versões e páginas conferidas.

Somente a coordenação do curso confirma o parecer e o período. Aproveitamentos exigem conclusão comprovada e nota numérica da origem; cada componente decidido possui unidade de carga horária, evidência e justificativa. A Secretaria prepara e confere, sem concluir o parecer. O enquadramento financeiro é registrado separadamente por financeiro/gestão; o fluxo não cria propostas, reajustes, cobranças ou preços.

O prazo não é calculado. Uma data limite manual exige referência ao ato e à contagem institucional validada. A classificação tempestivo/intempestivo é humana e fundamentada, depois da decisão curricular. Não há indeferimento automático por atraso.

Para intempestivos, a Secretaria só pode registrar o lançamento depois de autorização expressa, vinculada à versão do parecer, por autoridade com designação formal registrada, acesso ativo e escopo. A gestão cadastra a pessoa e o ato da Pró-Reitoria de Administração e Finanças ou de Graduação e Ensino. Ter perfil de gestor ou reitoria não basta para autorizar. O lançamento registra um comprovante de uma operação realizada no sistema acadêmico; não aciona integração externa.

A comunicação é texto para revisão e atendimento manual. Registra texto e comprovante do contato já realizado, sem enviar mensagem. O portal existente mostra situação, pendências, prazo manual informado, enquadramento e resultado confirmado; parecer em revisão fica oculto até nova decisão.

Reabertura para retificação é exclusiva da coordenação, exige justificativa, preserva snapshots e invalida a autorização anterior. Cada alteração possui versão esperada, lock da oportunidade e histórico transacional. A API legada não pode alterar processos que passaram ao protocolo governado. Análises legadas já concluídas ficam preservadas e consultáveis, sem migração automática ou reabertura por este incremento.

## Regra documentada e decisão institucional

O procedimento elaborado para Direito UNITOP 2027/1 distingue o texto conferido da Portaria nº 02/2025, as propostas operacionais e os pontos de validação institucional. Esta implementação não transforma a portaria em política global do produto.

Permanecem fora da automação: confirmação da publicação e aplicabilidade a 2027/1; marco e contagem dos 30 dias; interpretação de cinco disciplinas de 68 horas para outras cargas horárias e componentes; edital e condições financeiras; efeitos das readequações; competência e designação formal de autoridades. A implantação técnica não equivale à homologação institucional dessas regras.

## Banco, acesso e compatibilidade

- Migração `supabase/migrations/20261130000037_fluxo_aproveitamento.sql`, transacional, para aplicação única após verificar o histórico do projeto próprio do Matrícula 360°.
- Tabelas `aproveitamento_fluxos`, `aproveitamento_revisoes` e `aproveitamento_autoridades`, com RLS, política restritiva de MFA e sem escrita direta por `anon`/`authenticated`.
- RPCs autenticadas: `rpc_fluxo_aproveitamento`, `rpc_movimentar_aproveitamento` e `rpc_designar_autoridade_aproveitamento`. A identidade e o escopo vêm da sessão.
- API antiga de salvar é preservada para registros sem protocolo e exige coordenação para concluir. A função base fica em schema privado, sem execução pelos papéis de cliente.
- Nenhuma alteração em infraestrutura paga, SDK de IA, envio externo, propostas comerciais ou outros produtos.

## Validação executada

| Verificação | Resultado local |
|---|---|
| `npm test` em `matricula360` | 42/42 testes do piloto aprovados (regressão; não substitui testes do novo banco) |
| `npm --prefix web test` | 32/32 testes aprovados, incluindo 5 novos de comunicação e interface |
| `npm --prefix web run build` | TypeScript e Vite aprovados; aviso de tamanho de bundle maior que 500 kB |
| Migrações 1–37 e todos os arquivos `teste-local`, em ordem numérica | Aprovados em PostgreSQL embarcado PGlite, simulando Auth/MFA e papéis locais; sem conexão remota |
| Novo arquivo `119_testes_fluxo_aproveitamento.sql` | 29 verificações aprovadas: escopo entre IES e cursos, revogação, MFA, competências, versão desatualizada, documentos, conclusão, autorização, portal, snapshots e ausência de proposta/preço |

O runner nativo `scripts/testar-postgres.mjs` inclui a migração 37 e o arquivo 119. Sua execução por `psql` não ocorreu neste ambiente, que não dispõe do servidor/cliente PostgreSQL nativo. O teste embarcado não valida PostgREST, Supabase Auth remoto ou a corrida do novo fluxo entre duas sessões nativas independentes.

A conferência visual em navegador desktop/mobile não foi concluída: o executável Chromium disponível é um lançador sem o binário, e a tentativa de obter o navegador do Playwright recebeu HTTP 403. As verificações de componente usam DOM simulado; não são homologação visual ou ponta a ponta.

## Aplicação e homologação pendentes

1. Obter a autorização específica de migração remota e publicação prevista em `INSTRUCOES-DESENVOLVEDOR.md`; confirmar o projeto Supabase próprio, seu histórico e o alvo de homologação.
2. Aplicar a migração 37 antes de disponibilizar a nova interface. Não publicar a interface antes de o banco possuir as novas RPCs.
3. Executar testes autenticados de duas IES e dois cursos, com contas sintéticas; conferir concorrência entre duas sessões, MFA, revogação, documentos, autorização, portal e retificação.
4. Publicar no serviço de homologação existente e conferir desktop/mobile, acessibilidade e erros de console/rede. Somente depois registrar homologação operacional.
5. Configurar autoridades e critérios da UNITOP somente com os atos reais validados. Não preencher dados fictícios em uma IES real.

## Recuperação

A migração é transacional: falha durante a aplicação não deve deixar uma implantação parcial. Depois de aplicada, não apagar tabelas, pareceres, snapshots ou designações para desfazer a interface. Para interromper a liberação antes da homologação, manter a versão anterior do frontend e não abrir protocolos novos; a API legada preserva análises sem protocolo e recusa escrita sobre protocolos governados. A reversão funcional de protocolos já movimentados exige plano específico de compatibilidade e preservação dos registros; não se recomenda rollback cego do banco.
