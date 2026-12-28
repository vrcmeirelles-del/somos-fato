import { describe, expect, it } from 'vitest';
import { contraste, textoSobre } from './cores';

describe('contraste', () => {
  it('branco sobre azul escuro, escuro sobre amarelo', () => {
    expect(textoSobre('#1b64be')).toBe('#ffffff');
    expect(textoSobre('#ffd400')).toBe('#0f172a');
    expect(contraste('#000000', '#ffffff')).toBeCloseTo(21, 0);
  });
});
