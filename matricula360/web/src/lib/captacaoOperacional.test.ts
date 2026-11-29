import { describe, expect, it } from 'vitest';
import { filaCaptacao } from './captacaoOperacional';
import type { Etapa, ItemOportunidade, Pagina } from './tipos';

const agora = Date.parse('2026-11-29T12:00:00Z');
const item = (id: number, extras: Partial<ItemOportunidade> = {}): ItemOportunidade =>
  ({ id, nome: 'Candidato fictício', etapa: 'novo', versao: 1, coorte: '2027.1', curso_id: 1,
    curso: 'Direito', turno: 'noturno', forma_ingresso: 'transferencia', responsavel: 'Atendente',
    email: null, telefone: null, dados_mascarados: true, ...extras });
const coluna = (etapa: Etapa, itens: ItemOportunidade[], total = itens.length): [Etapa, Pagina<ItemOportunidade>] =>
  [etapa, { itens, total, pagina: 1, por_pagina: 50 }];

describe('fila de captação', () => {
  it('prioriza prazos, atribuição, primeiro contato e validações; exclui encerrados', () => {
    const r = filaCaptacao([
      coluna('novo', [item(1), item(2, { responsavel: null }), item(3, { ultima_interacao_em: null }),
        item(4, { sla_atrasado: true }), item(5, { proxima_tarefa_em: '2026-11-28T12:00:00Z' })]),
      coluna('matricula_comercial', [item(6, { etapa: 'matricula_comercial' })]),
      coluna('confirmado', [item(7, { etapa: 'confirmado', sla_atrasado: true })]),
      coluna('perdido', [item(8, { etapa: 'perdido' })]),
      coluna('cancelado', [item(9, { etapa: 'cancelado' })]),
    ], agora);
    expect(r.linhas.map(l => [l.o.id, l.prioridade])).toEqual([
      [5, 'prazo'], [4, 'prazo'], [2, 'atribuicao'], [3, 'primeiro'], [6, 'pendencia'], [1, 'acompanhar'],
    ]);
    expect(r.total).toBe(6);
  });
  it('trata horário igual como vencido e não inventa atraso ou contato inicial quando o dado não veio', () => {
    const { linhas, total } = filaCaptacao([coluna('novo', [
      item(1, { proxima_tarefa_em: 'inválida' }),
      item(2, { proxima_tarefa_em: '2026-11-29T12:00:00Z' }),
      item(3, { proxima_tarefa_em: '2026-11-29T12:01:00Z' }),
    ], 51)], agora);
    expect(linhas.map(x => [x.o.id, x.prioridade])).toEqual([[2, 'prazo'], [3, 'acompanhar'], [1, 'acompanhar']]);
    expect(total).toBe(51);
  });
});
