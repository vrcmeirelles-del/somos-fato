// Importação de base de contatos (exportação do RD Station ou outra planilha): reconhece colunas por sinônimos.
// [Não verificado] Os nomes exatos das colunas exportadas pelo RD variam com a conta e o idioma; por isso o mapeamento é editável.
export const CAMPOS_IMPORTACAO: { chave: string; rotulo: string; sinonimos: string[] }[] = [
  { chave: 'nome', rotulo: 'Nome', sinonimos: ['nome', 'name', 'nome completo'] },
  { chave: 'email', rotulo: 'E-mail', sinonimos: ['email', 'e-mail', 'e mail'] },
  { chave: 'telefone', rotulo: 'Telefone / celular', sinonimos: ['celular', 'telefone', 'whatsapp', 'mobile phone', 'personal phone', 'telefone celular', 'fone'] },
  { chave: 'curso', rotulo: 'Curso', sinonimos: ['curso', 'curso de interesse', 'interesse'] },
  { chave: 'coorte', rotulo: 'Coorte', sinonimos: ['coorte', 'semestre', 'periodo de ingresso'] },
  { chave: 'origem', rotulo: 'Origem', sinonimos: ['origem', 'fonte', 'origem da primeira conversao', 'source'] },
  { chave: 'campanha', rotulo: 'Campanha', sinonimos: ['campanha', 'conversao de origem', 'primeira conversao', 'ultima conversao'] },
  { chave: 'consentimento', rotulo: 'Consentimento (sim/não)', sinonimos: ['consentimento', 'base legal', 'opt-in', 'optin', 'aceite', 'aceita comunicacao'] },
  { chave: 'consentimento_em', rotulo: 'Data do consentimento', sinonimos: ['data do consentimento', 'data de criacao', 'criado em', 'data de conversao'] },
  { chave: 'optout_email', rotulo: 'Descadastro de e-mail (sim/não)', sinonimos: ['descadastrado', 'opt-out', 'optout', 'unsubscribed', 'descadastro email', 'bounce'] },
  { chave: 'optout_whatsapp', rotulo: 'Descadastro de WhatsApp (sim/não)', sinonimos: ['optout whatsapp', 'descadastro whatsapp'] },
];

const norm = (s: string) => s.normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase().replace(/[_]/g, ' ').trim();

export function mapearCabecalho(cab: string[]): Record<string, number | null> {
  const n = cab.map((c) => norm(String(c ?? '')));
  const out: Record<string, number | null> = {};
  const usados = new Set<number>();
  for (const c of CAMPOS_IMPORTACAO) {
    let i = n.findIndex((h, k) => !usados.has(k) && c.sinonimos.includes(h));
    if (i < 0) i = n.findIndex((h, k) => !usados.has(k) && c.sinonimos.some((s) => h.startsWith(s)));
    out[c.chave] = i >= 0 ? i : null;
    if (i >= 0) usados.add(i);
  }
  return out;
}

export function montarLinhas(linhas: string[][], mapa: Record<string, number | null>): Record<string, string>[] {
  return linhas.filter((l) => l.some((c) => String(c ?? '').trim()))
    .map((l) => Object.fromEntries(Object.entries(mapa).filter(([, i]) => i != null).map(([k, i]) => [k, String(l[i!] ?? '').trim()])));
}
