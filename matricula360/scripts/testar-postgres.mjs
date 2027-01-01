// Aplica as migrações Supabase num Postgres LOCAL descartável e roda os testes de RLS.
// Nunca aponte M360_PG_URL para um banco de produção ou de outro produto.
import { execFileSync, spawn, spawnSync } from 'node:child_process';

const URL_ADMIN = process.env.M360_PG_URL || 'postgresql://postgres:local@127.0.0.1:5432/postgres';
const BANCO = 'm360_teste_rls';
if (!/127\.0\.0\.1|localhost/.test(URL_ADMIN)) {
  console.error('Por segurança, este script só roda contra Postgres local.');
  process.exit(1);
}
const urlTeste = URL_ADMIN.replace(/\/[^/]*$/, `/${BANCO}`);
const psql = (url, args, opts = {}) => execFileSync('psql', [url, '-v', 'ON_ERROR_STOP=1', '-X', ...args], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'], ...opts });

psql(URL_ADMIN, ['-q', '-c', `DROP DATABASE IF EXISTS ${BANCO}`, '-c', `CREATE DATABASE ${BANCO}`]);
const arquivos = [
  'supabase/teste-local/00_simulacao_supabase.sql',
  'supabase/migrations/20261125000001_esquema_rls.sql',
  'supabase/migrations/20261125000002_rpcs.sql',
  'supabase/migrations/20261125000003_rpcs_complementares.sql',
  'supabase/migrations/20261125000004_indices_fk.sql',
  'supabase/migrations/20261125000005_rpcs_leitura.sql',
  'supabase/migrations/20261125000006_codigos_http.sql',
  'supabase/migrations/20261125000007_correcoes_fase2.sql',
  'supabase/migrations/20261125000008_central_inteligencia.sql',
  'supabase/migrations/20261125000009_conformidade_biblia_v02.sql',
  'supabase/migrations/20261125000010_crm_avancado.sql',
  'supabase/migrations/20261125000011_governanca.sql',
  'supabase/migrations/20261125000012_planejamento_campanhas.sql',
  'supabase/migrations/20261125000013_funis.sql',
  'supabase/migrations/20261125000014_maim_performance.sql',
  'supabase/migrations/20261125000015_recuperacao.sql',
  'supabase/migrations/20261125000016_academia.sql',
  'supabase/migrations/20261125000017_relacionamento.sql',
  'supabase/migrations/20261125000018_captacao_publica_portal.sql',
  'supabase/migrations/20261125000019_documentos.sql',
  'supabase/migrations/20261125000020_eventos_seletivo.sql',
  'supabase/migrations/20261125000021_matricula_comunicacao_integracoes.sql',
  'supabase/migrations/20261126000022_aceite_reforcado.sql',
  'supabase/migrations/20261126000023_bolsas_financiamento.sql',
  'supabase/migrations/20261126000024_rematricula.sql',
  'supabase/migrations/20261126000025_sucesso_aluno.sql',
  'supabase/migrations/20261126000026_dois_fatores.sql',
  'supabase/migrations/20261126000027_captacao_campo.sql',
  'supabase/migrations/20261126000028_pesquisas.sql',
  'supabase/migrations/20261126000029_banca_aproveitamento.sql',
  'supabase/migrations/20261126000030_onda_c_interna.sql',
  'supabase/migrations/20261126000031_automacoes.sql',
  'supabase/migrations/20261126000032_bi_alta_gestao.sql',
  'supabase/migrations/20261126000033_bi_ajustes.sql',
  'supabase/migrations/20261126000034_bi_graficos.sql',
  'supabase/migrations/20261126000035_implantacao.sql',
  'supabase/migrations/20261126000036_demonstracao.sql',
  'supabase/migrations/20261201000037_agente_pre_matricula.sql',
  'supabase/migrations/20261201000038_marketing_substitui_rd.sql',
  'supabase/migrations/20261201000039_demo_agente_marketing.sql',
  'supabase/migrations/20261202000040_scripts_objecao.sql',
  'supabase/migrations/20261202000041_reputacao_scripts_situacao.sql',
  'supabase/migrations/20261202000042_demo_reputacao.sql',
  'supabase/migrations/20261203000043_indicadores_vertice.sql',
  'supabase/migrations/20261206000044_coach_ao_vivo.sql',
  'supabase/migrations/20261207000045_videos_candidato.sql',
  'supabase/migrations/20261208000046_atendimento_whatsapp.sql',
  'supabase/migrations/20261209000047_alunos_vertice.sql',
  'supabase/migrations/20261210000048_vendedores_comissoes.sql',
  'supabase/migrations/20261231000049_atendimento_captacao_vertice.sql',
  'supabase/teste-local/10_semente.sql',
];
for (const f of arquivos) {
  try { psql(urlTeste, ['-q', '-f', f]); console.log(`aplicado: ${f}`); }
  catch (e) { console.error(`FALHA ao aplicar ${f}\n${e.stderr}`); process.exit(1); }
}

let falhou = false;
const rt = spawnSync('psql', [urlTeste, '-X', '-tAq', '-v', 'ON_ERROR_STOP=1', '-o', '/dev/null', '-f', 'supabase/teste-local/20_testes_rls.sql', '-f', 'supabase/teste-local/30_testes_complementares.sql', '-f', 'supabase/teste-local/40_testes_leitura.sql', '-f', 'supabase/teste-local/50_testes_fase2.sql', '-f', 'supabase/teste-local/60_testes_central.sql', '-f', 'supabase/teste-local/70_testes_biblia_v02.sql', '-f', 'supabase/teste-local/80_testes_crm.sql', '-f', 'supabase/teste-local/90_testes_governanca.sql', '-f', 'supabase/teste-local/95_testes_planejamento.sql', '-f', 'supabase/teste-local/97_testes_funis.sql', '-f', 'supabase/teste-local/98_testes_performance.sql', '-f', 'supabase/teste-local/99_testes_recuperacao.sql', '-f', 'supabase/teste-local/100_testes_academia.sql', '-f', 'supabase/teste-local/101_testes_relacionamento.sql', '-f', 'supabase/teste-local/102_testes_captacao_publica.sql', '-f', 'supabase/teste-local/103_testes_documentos.sql', '-f', 'supabase/teste-local/104_testes_eventos_seletivo.sql', '-f', 'supabase/teste-local/105_testes_matricula_comunicacao.sql', '-f', 'supabase/teste-local/106_testes_aceite_reforcado.sql', '-f', 'supabase/teste-local/107_testes_bolsas.sql', '-f', 'supabase/teste-local/108_testes_rematricula.sql', '-f', 'supabase/teste-local/109_testes_sucesso_aluno.sql', '-f', 'supabase/teste-local/110_testes_dois_fatores.sql', '-f', 'supabase/teste-local/111_testes_campo.sql', '-f', 'supabase/teste-local/112_testes_pesquisas.sql', '-f', 'supabase/teste-local/113_testes_banca_aproveitamento.sql', '-f', 'supabase/teste-local/114_testes_onda_c.sql', '-f', 'supabase/teste-local/115_testes_automacoes.sql', '-f', 'supabase/teste-local/116_testes_bi_executivo.sql', '-f', 'supabase/teste-local/117_testes_implantacao.sql', '-f', 'supabase/teste-local/118_testes_demonstracao.sql', '-f', 'supabase/teste-local/119_testes_agente_pre_matricula.sql', '-f', 'supabase/teste-local/120_testes_marketing.sql', '-f', 'supabase/teste-local/121_testes_demo_extra.sql', '-f', 'supabase/teste-local/122_testes_scripts.sql', '-f', 'supabase/teste-local/123_testes_reputacao.sql', '-f', 'supabase/teste-local/124_testes_demo_reputacao.sql', '-f', 'supabase/teste-local/125_testes_indicadores_vertice.sql', '-f', 'supabase/teste-local/126_testes_coach.sql', '-f', 'supabase/teste-local/127_testes_videos.sql', '-f', 'supabase/teste-local/128_testes_whatsapp.sql', '-f', 'supabase/teste-local/129_testes_alunos_vertice.sql', '-f', 'supabase/teste-local/130_testes_vendedores.sql', '-f', 'supabase/teste-local/131_testes_atendimento_captacao.sql'], { encoding: 'utf8' });
const linhas = (rt.stderr || '').split('\n').map((l) => l.replace(/^psql:[^ ]+ (NOTICE|ERROR):\s+/, (_, t) => (t === 'ERROR' ? 'ERRO: ' : ''))).filter(Boolean);
for (const l of linhas) console.log(l);
const okRls = linhas.filter((l) => l.startsWith('OK ') && !l.startsWith('OK  fim')).length;
console.log(`--- ${okRls} verificações de RLS aprovadas; código de saída ${rt.status}`);
if (rt.status !== 0) falhou = true;

// Corrida real: duas sessões concorrentes mudando a mesma oportunidade com a mesma versão.
function sessao(apelido, para, atrasoMs, segurar) {
  const sql = `set role authenticated; select set_config('request.jwt.claim.sub', teste.id('${apelido}')::text, false);
    begin; select public.rpc_mover_etapa(3, '${para}', 1, 'corrida'); ${segurar ? 'select pg_sleep(1);' : ''} commit;`;
  return new Promise((ok) => setTimeout(() => {
    const p = spawn('psql', [urlTeste, '-X', '-q', '-v', 'ON_ERROR_STOP=1', '-c', sql]);
    let err = ''; p.stderr.on('data', (b) => { err += b; });
    p.on('close', (code) => ok({ code, err }));
  }, atrasoMs));
}
const relatorio = (await Promise.all([sessao('comercial_a', 'contato', 0, true), sessao('gestor_a', 'perdido', 300, false)]));
const [a, b] = relatorio;
const corridaOk = a.code === 0 && b.code !== 0 && /Conflito de versão/.test(b.err);
console.log(`${corridaOk ? 'OK ' : 'FALHOU:'} corrida real entre duas sessões: a primeira vence e a segunda recebe conflito de versão`);
if (!corridaOk) { falhou = true; console.log(a, b); }

const lint = execFileSync('psql', [urlTeste, '-X', '-tA', '-c', `
  select count(*) from pg_tables where schemaname in ('public','privado') and not rowsecurity`], { encoding: 'utf8' }).trim();
console.log(`${lint === '0' ? 'OK ' : 'FALHOU:'} todas as tabelas com RLS habilitada (${lint} sem RLS)`);
if (lint !== '0') falhou = true;
const semPath = execFileSync('psql', [urlTeste, '-X', '-tA', '-c', `
  select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('public','privado') and not coalesce(array_to_string(p.proconfig, ',') like '%search_path=%', false)`], { encoding: 'utf8' }).trim();
console.log(`${semPath === '0' ? 'OK ' : 'FALHOU:'} todas as funções com search_path fixo (${semPath} sem)`);
if (semPath !== '0') falhou = true;

psql(URL_ADMIN, ['-q', '-c', `DROP DATABASE IF EXISTS ${BANCO}`]);
process.exit(falhou ? 1 : 0);
