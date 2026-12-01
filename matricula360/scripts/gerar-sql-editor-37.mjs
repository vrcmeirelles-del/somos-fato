// Gera os arquivos do SQL Editor da migração 37 (em duas partes, para não truncar) e o consolidado 1–37.
import { readdirSync, readFileSync, writeFileSync } from 'node:fs';
const raiz = new URL('../supabase/', import.meta.url);
const mig = readdirSync(new URL('migrations/', raiz)).filter((f) => f.endsWith('.sql')).sort();
const consolidado = ['-- Matrícula 360° — migrações 1 a 37 consolidadas (instalação NOVA, banco vazio). Transação única.', 'begin;', ''];
for (const m of mig) consolidado.push(`-- ===================== supabase/migrations/${m}`, readFileSync(new URL(`migrations/${m}`, raiz), 'utf8').trimEnd(), '');
consolidado.push('commit;');
writeFileSync(new URL('APLICAR-NO-SQL-EDITOR.sql', raiz), consolidado.join('\n') + '\n');
const s = readFileSync(new URL('migrations/20261201000037_agente_pre_matricula.sql', raiz), 'utf8');
const corte = '-- ---------------------------------------------------------------- API: entrada de leads';
const [a, b] = s.split(corte);
const rodapeA = `
revoke execute on function privado.api_ies(text, text, text), privado.cadastro_situacao(bigint), privado.docs_resumo(bigint), privado.etapa_comercial(bigint),
  privado.proxima_acao(bigint), privado.score_playbook(bigint), privado.score_oportunidade(bigint), privado.aplicar_qualificacao(bigint, jsonb),
  privado.autonomia_agente(bigint, bigint), privado.conceder_publico() from public, anon, authenticated;
revoke execute on all functions in schema public from public, anon;
grant execute on function public.rpc_criar_chave_integracao(bigint, text, text[]), public.rpc_revogar_chave_integracao(bigint), public.rpc_agente(bigint),
  public.rpc_configurar_agente(bigint, jsonb), public.rpc_salvar_ficha_curso(bigint, jsonb), public.rpc_qualificar(bigint, jsonb) to authenticated;
select privado.conceder_publico();
`;
const cab = (parte, req) => `-- Matrícula 360° — migração 37, PARTE ${parte} de 2: agente comercial, entrada de leads, pré-matrícula e fila de registro acadêmico.
-- Para o SQL Editor do projeto jbimijcvvekomovodfze. Requer ${req}.
-- CONFIRA o projeto na URL antes de executar. Idempotente. Transação única. A última linha deve ser commit;
begin;
`;
writeFileSync(new URL('APLICAR-037A-NO-SQL-EDITOR.sql', raiz), cab('A', 'as migrações anteriores (até a 036)') + a.trimEnd() + '\n' + rodapeA + '\ncommit;\n');
writeFileSync(new URL('APLICAR-037B-NO-SQL-EDITOR.sql', raiz), cab('B', 'a PARTE A da migração 37 já aplicada') + '-- (continuação da migração 37)\n' + corte + b.trimEnd() + '\n\ncommit;\n');
console.log('gerados: APLICAR-037A, APLICAR-037B e o consolidado 1–37');
