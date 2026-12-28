// Contraste (WCAG 2.x): escolhe texto branco ou quase preto sobre a cor da marca escolhida pela instituição.
const canal = (hex: string, i: number) => {
  const c = parseInt(hex.slice(i, i + 2), 16) / 255;
  return c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
};
export function luminancia(cor: string): number {
  const hex = cor.trim().replace(/^#/, '');
  if (!/^[0-9a-f]{6}$/i.test(hex)) return 0;
  return 0.2126 * canal(hex, 0) + 0.7152 * canal(hex, 2) + 0.0722 * canal(hex, 4);
}
export function contraste(a: string, b: string): number {
  const la = luminancia(a); const lb = luminancia(b);
  return (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05);
}
export const textoSobre = (fundo: string) => (contraste(fundo, '#ffffff') >= contraste(fundo, '#0f172a') ? '#ffffff' : '#0f172a');
