// Foto de documento tirada no celular: reduz para no máximo 2000 px no maior lado e grava em JPEG, para caber no limite de
// envio (3 MB) e subir rápido em rede móvel. PDF e imagens já pequenas passam sem alteração. Tudo acontece no navegador.
import { LIMITE_ARQUIVO } from './arquivo';

const LADO_MAX = 2000;
const ALVO = 1.5 * 1024 * 1024;

export const precisaCompactar = (tipo: string, tamanho: number) => /^image\/(jpeg|png|webp|heic|heif)$/i.test(tipo) && tamanho > ALVO;

export function dimensoes(l: number, a: number, max = LADO_MAX): [number, number] {
  const f = Math.min(1, max / Math.max(l, a));
  return [Math.round(l * f), Math.round(a * f)];
}

export async function prepararArquivo(arq: File): Promise<File> {
  if (!precisaCompactar(arq.type, arq.size)) return arq;
  try {
    const bmp = await createImageBitmap(arq);
    const [l, a] = dimensoes(bmp.width, bmp.height);
    const tela = document.createElement('canvas'); tela.width = l; tela.height = a;
    const ctx = tela.getContext('2d'); if (!ctx) return arq;
    ctx.fillStyle = '#fff'; ctx.fillRect(0, 0, l, a); ctx.drawImage(bmp, 0, 0, l, a); bmp.close();
    for (const q of [0.85, 0.75, 0.65, 0.55]) {
      const blob = await new Promise<Blob | null>((ok) => tela.toBlob(ok, 'image/jpeg', q));
      if (blob && blob.size <= LIMITE_ARQUIVO) return new File([blob], arq.name.replace(/\.[^.]+$/, '') + '.jpg', { type: 'image/jpeg' });
    }
  } catch { /* navegador sem suporte: segue com o original */ }
  return arq;
}
