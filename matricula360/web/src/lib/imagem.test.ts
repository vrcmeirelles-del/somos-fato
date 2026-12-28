import { describe, expect, it } from 'vitest';
import { dimensoes, precisaCompactar } from './imagem';

describe('foto de documento', () => {
  it('compacta só imagens grandes', () => {
    expect(precisaCompactar('image/jpeg', 4_000_000)).toBe(true);
    expect(precisaCompactar('image/jpeg', 800_000)).toBe(false);
    expect(precisaCompactar('application/pdf', 4_000_000)).toBe(false);
  });
  it('limita o maior lado mantendo a proporção', () => {
    expect(dimensoes(4000, 3000)).toEqual([2000, 1500]);
    expect(dimensoes(3000, 4000)).toEqual([1500, 2000]);
    expect(dimensoes(1200, 900)).toEqual([1200, 900]);
  });
});
