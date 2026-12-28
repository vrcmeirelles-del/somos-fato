import { describe, expect, it } from 'vitest';
import { conferirPagamento, csvComissoes, etapaVendedor, linkDoVendedor, reais, situacaoComissao } from './comissoes';
import type { LancamentoComissao } from './tipos';

const l = (id: number, vendedor_id: number, valor_centavos: number, situacao: LancamentoComissao['situacao'] = 'a_pagar') => ({ id, vendedor_id, valor_centavos, situacao });

describe('conferirPagamento', () => {
  it('aceita lançamentos a pagar de um vendedor', () => {
    expect(conferirPagamento([l(1, 7, 15000), l(2, 7, 7500)], [1, 2])).toEqual({ total: 22500, ok: true, motivo: null });
  });
  it('desconta o estorno e recusa total negativo', () => {
    expect(conferirPagamento([l(1, 7, 15000), l(2, 7, -15000)], [1, 2]).ok).toBe(true);
    expect(conferirPagamento([l(1, 7, 7500), l(2, 7, -15000)], [1, 2]).motivo).toMatch(/negativo/);
  });
  it('um vendedor por pagamento; só a pagar; seleção vazia', () => {
    expect(conferirPagamento([l(1, 7, 15000), l(2, 8, 7500)], [1, 2]).motivo).toMatch(/um pagamento por vendedor/);
    expect(conferirPagamento([l(1, 7, 15000, 'carencia')], [1]).ok).toBe(false);
    expect(conferirPagamento([l(1, 7, 15000)], []).ok).toBe(false);
  });
});

describe('apresentação', () => {
  it('etapa na linguagem do vendedor', () => {
    expect(etapaVendedor('confirmado')).toBe('Matrícula efetivada');
    expect(etapaVendedor('matricula_comercial')).toBe('Matrícula em andamento');
  });
  it('situação da comissão e do estorno', () => {
    expect(situacaoComissao('carencia').texto).toBe('em carência');
    expect(situacaoComissao('a_pagar', 'estorno').tipo).toBe('erro');
  });
  it('link pessoal e valores em reais', () => {
    expect(linkDoVendedor('https://app.exemplo', 'a1b2c3d4e5')).toBe('https://app.exemplo/m/a1b2c3d4e5');
    expect(reais(15000)).toBe('150,00');
    expect(reais(-7500)).toBe('-75,00');
  });
  it('CSV com valor em reais e sem injeção de fórmula', () => {
    const csv = csvComissoes([{ id: 1, tipo: 'estorno', categoria: 'graduacao_ead', valor_centavos: -7500, situacao: 'a_pagar', vendedor_id: 2, vendedor: '=Ana', oportunidade_id: 3,
      aluno: 'Aluno', curso: 'ADM', efetivada_em: '2026-12-01T10:00:00Z', liberada_em: '2026-12-08T10:00:00Z', paga_em: null, pagamento_ref: null, paga_por: null, motivo: null, estorno_de: 9 }]);
    expect(csv).toContain("'=Ana");
    expect(csv).toContain("'-75,00");
    expect(csv).toContain('Graduação EaD');
  });
});
