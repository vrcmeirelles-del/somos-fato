// Origem do lead a partir do endereço da página: parâmetros UTM, identificadores de clique dos anúncios e site de referência.
// Nada é gravado no navegador; a origem vai junto com a inscrição.
const CHAVES = ['utm_source', 'utm_medium', 'utm_campaign', 'utm_content', 'utm_term', 'gclid', 'fbclid'] as const;

export function lerOrigem(busca: string, referencia: string, pagina?: string): Record<string, string> {
  const q = new URLSearchParams(busca);
  const o: Record<string, string> = {};
  for (const k of CHAVES) { const v = q.get(k); if (v) o[k] = v.slice(0, 200); }
  if (pagina) o.pagina = pagina;
  try { const h = referencia ? new URL(referencia).hostname : ''; if (h) o.referencia = h; } catch { /* referência inválida */ }
  return o;
}

export const origemDaUrl = (pagina?: string) =>
  typeof location === 'undefined' ? {} : lerOrigem(location.search, typeof document !== 'undefined' ? document.referrer : '', pagina);

// Link de divulgação com UTM (para anúncios, e-mail e redes).
export function linkComUtm(base: string, utm: { source?: string; medium?: string; campaign?: string; content?: string }): string {
  const q = new URLSearchParams();
  if (utm.source) q.set('utm_source', utm.source.trim());
  if (utm.medium) q.set('utm_medium', utm.medium.trim());
  if (utm.campaign) q.set('utm_campaign', utm.campaign.trim());
  if (utm.content) q.set('utm_content', utm.content.trim());
  const s = q.toString();
  return s ? `${base}?${s}` : base;
}
