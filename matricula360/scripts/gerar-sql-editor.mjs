// Gera os arquivos do SQL Editor de uma migração em partes (para não truncar) e o consolidado completo.
// Uso: node scripts/gerar-sql-editor.mjs <numero> <arquivo-da-migracao> "<marcador de corte 1>" "<marcador 2>" ...
// Cada parte termina com as permissões das funções que ela cria: nada fica liberado para anônimo entre uma parte e outra.
import { readdirSync, readFileSync, writeFileSync } from 'node:fs';
const [num, arquivo, ...cortes] = process.argv.slice(2);
const raiz = new URL('../supabase/', import.meta.url);
const mig = readdirSync(new URL('migrations/', raiz)).filter((f) => f.endsWith('.sql')).sort();
const ultimo = mig.length;
const consolidado = [`-- Matrícula 360° — migrações 1 a ${ultimo} consolidadas (instalação NOVA, banco vazio). Transação única.`, 'begin;', ''];
for (const m of mig) consolidado.push(`-- ===================== supabase/migrations/${m}`, readFileSync(new URL(`migrations/${m}`, raiz), 'utf8').trimEnd(), '');
consolidado.push('commit;');
writeFileSync(new URL('APLICAR-NO-SQL-EDITOR.sql', raiz), consolidado.join('\n') + '\n');

const s = readFileSync(new URL(`migrations/${arquivo}`, raiz), 'utf8');
const partes = []; let resto = s;
for (const c of cortes) { const i = resto.indexOf(c); if (i < 0) throw new Error(`marcador não encontrado: ${c}`); partes.push(resto.slice(0, i)); resto = resto.slice(i); }
partes.push(resto);
const letras = 'ABCDEFGH';
partes.forEach((p, k) => {
  const ultimaParte = k === partes.length - 1;
  const nomes = [...new Set([...p.matchAll(/create or replace function public\.(rpc_[a-z0-9_]+)\(/g)].map((m) => m[1]))]
    .filter((n) => !n.startsWith('rpc_publico_') && !n.startsWith('rpc_api_'));
  const internas = [...new Set([...p.matchAll(/create or replace function privado\.([a-z0-9_]+)\(/g)].map((m) => m[1]))];
  const rodape = ultimaParte ? '' : `
-- permissões desta parte
do $$ declare f record; begin
  for f in select p.oid::regprocedure a from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'privado' and p.proname = any (array[${internas.map((n) => `'${n}'`).join(', ') || "''"}]) loop
    execute format('revoke execute on function %s from public, anon', f.a);
  end loop;
end $$;
revoke execute on all functions in schema public from public, anon;
do $$ declare f record; begin
  for f in select p.oid::regprocedure a from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname = any (array[${nomes.map((n) => `'${n}'`).join(', ') || "''"}]) loop
    execute format('grant execute on function %s to authenticated', f.a);
  end loop;
end $$;
select privado.conceder_publico();
`;
  const cab = `-- Matrícula 360° — migração ${num}, PARTE ${letras[k]} de ${partes.length}.
-- Para o SQL Editor do projeto jbimijcvvekomovodfze. Requer ${k === 0 ? `as migrações anteriores (até a ${String(Number(num) - 1).padStart(3, '0')})` : `a PARTE ${letras[k - 1]} da migração ${num} já aplicada`}.
-- CONFIRA o projeto na URL antes de executar. Idempotente. Transação única. A última linha deve ser commit;
begin;
${k > 0 ? `-- (continuação da migração ${num})\n` : ''}`;
  writeFileSync(new URL(`APLICAR-0${num}${letras[k]}-NO-SQL-EDITOR.sql`, raiz), cab + p.trimEnd() + '\n' + rodape + '\ncommit;\n');
  console.log(`APLICAR-0${num}${letras[k]}: ${(cab + p).length} bytes`);
});
