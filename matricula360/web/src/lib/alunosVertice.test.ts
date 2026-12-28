import { describe, expect, it } from 'vitest';
import { situacaoEvento } from '../pages/AlunosVertice';

describe('alunos na Vértice', () => {
  it('traduz a situação do evento para quem acompanha a acolhida', () => {
    expect(situacaoEvento({ lido_em: null, resultado: null, resultado_detalhe: null, tipo: 'efetivada' })).toEqual({ texto: 'aguardando a Vértice', tipo: 'pend' });
    expect(situacaoEvento({ lido_em: 'x', resultado: 'acolhido', resultado_detalhe: null, tipo: 'efetivada' }).tipo).toBe('ok');
    expect(situacaoEvento({ lido_em: 'x', resultado: 'pendente_curso', resultado_detalhe: null, tipo: 'efetivada' }).texto).toBe('curso sem correspondência');
    expect(situacaoEvento({ lido_em: 'x', resultado: 'erro', resultado_detalhe: 'sem CPF', tipo: 'efetivada' }).texto).toBe('erro: sem CPF');
    expect(situacaoEvento({ lido_em: 'x', resultado: null, resultado_detalhe: null, tipo: 'cancelada' }).texto).toBe('lido pela Vértice');
  });
});
