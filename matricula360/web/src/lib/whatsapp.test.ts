import { describe, expect, it } from 'vitest';
import { janelaRestante, opcoesDe } from '../pages/AtendimentoWhatsapp';

describe('atendimento WhatsApp', () => {
  it('lê opções de botões e de lista no formato gravado pelo banco', () => {
    expect(opcoesDe({ tipo: 'botoes', opcoes: [{ id: 'grad', titulo: 'Graduação' }] })).toEqual([{ id: 'grad', titulo: 'Graduação' }]);
    expect(opcoesDe({ tipo: 'lista', opcoes: { botao: 'Ver cursos', itens: [{ id: 'c:1', titulo: 'Direito', descricao: 'Noite' }] } }).map((o) => o.id)).toEqual(['c:1']);
    expect(opcoesDe({ tipo: 'resposta', opcoes: { id: 'grad' } })).toEqual([]);
    expect(opcoesDe({ tipo: 'texto', opcoes: null })).toEqual([]);
  });
  it('mostra o tempo restante da janela de 24 horas e some quando ela fecha', () => {
    const agora = Date.parse('2026-12-07T12:00:00Z');
    expect(janelaRestante('2026-12-08T11:30:00Z', agora)).toBe('23h30');
    expect(janelaRestante('2026-12-07T12:45:00Z', agora)).toBe('45 min');
    expect(janelaRestante('2026-12-07T11:59:00Z', agora)).toBeNull();
    expect(janelaRestante(null, agora)).toBeNull();
  });
});
