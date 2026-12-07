// Regras de apresentação do vendedor externo e das comissões (migração 48). O cálculo vale no banco; aqui só se exibe e confere.
import { paraCsv, rotulo } from './formato';
import type { LancamentoComissao, SituacaoComissao } from './tipos';

// Etapa do candidato na linguagem de quem vende (sem jargão interno do funil).
const ETAPA: Record<string, string> = {
  novo: 'Recebido pela instituição', contato: 'Em contato', inscrito: 'Inscrito', pre_matricula: 'Pré-matrícula',
  matricula_comercial: 'Matrícula em andamento', confirmado: 'Matrícula efetivada', perdido: 'Não seguiu', cancelado: 'Matrícula cancelada',
};
export const etapaVendedor = (etapa: string) => ETAPA[etapa] ?? rotulo(etapa);

export function situacaoComissao(s: SituacaoComissao, tipo: 'comissao' | 'estorno' = 'comissao'): { texto: string; tipo?: 'ok' | 'pend' | 'erro' | 'tec' } {
  if (tipo === 'estorno') return s === 'paga' ? { texto: 'estorno descontado', tipo: 'ok' } : s === 'cancelada' ? { texto: 'estorno cancelado' } : { texto: 'estorno a descontar', tipo: 'erro' };
  if (s === 'carencia') return { texto: 'em carência', tipo: 'pend' };
  if (s === 'a_pagar') return { texto: 'a pagar', tipo: 'tec' };
  if (s === 'paga') return { texto: 'paga', tipo: 'ok' };
  return { texto: 'cancelada' };
}

// Confere a seleção de pagamento como o banco vai conferir: só "a pagar", um vendedor por vez, total não negativo.
export function conferirPagamento(lancamentos: Pick<LancamentoComissao, 'id' | 'situacao' | 'vendedor_id' | 'valor_centavos'>[], ids: number[]):
  { total: number; ok: boolean; motivo: string | null } {
  const sel = lancamentos.filter((l) => ids.includes(l.id));
  const total = sel.reduce((t, l) => t + l.valor_centavos, 0);
  if (sel.length === 0) return { total, ok: false, motivo: 'Escolha os lançamentos a pagar.' };
  if (sel.some((l) => l.situacao !== 'a_pagar')) return { total, ok: false, motivo: 'Só lançamentos a pagar podem ser pagos.' };
  if (new Set(sel.map((l) => l.vendedor_id)).size > 1) return { total, ok: false, motivo: 'Registre um pagamento por vendedor (uma NF/RPA por vez).' };
  if (total < 0) return { total, ok: false, motivo: 'O total ficaria negativo: inclua comissões que cubram o estorno.' };
  return { total, ok: true, motivo: null };
}

export const linkDoVendedor = (origem: string, codigo: string) => `${origem}/m/${codigo}`;

// Reais com vírgula ("150,00"), para planilha; o sinal do estorno é preservado.
export const reais = (centavos: number) => (centavos / 100).toFixed(2).replace('.', ',');

export function csvComissoes(l: LancamentoComissao[]): string {
  return paraCsv(l.map((x) => ({ ...x, tipo: rotulo(x.tipo), categoria: rotulo(x.categoria), situacao: rotulo(x.situacao), valor: reais(x.valor_centavos),
    efetivada_em: x.efetivada_em?.slice(0, 10), liberada_em: x.liberada_em?.slice(0, 10) })),
  [['id', 'Lançamento'], ['vendedor', 'Vendedor'], ['aluno', 'Aluno'], ['curso', 'Curso'], ['categoria', 'Categoria'], ['tipo', 'Tipo'], ['valor', 'Valor (R$)'],
   ['situacao', 'Situação'], ['efetivada_em', 'Efetivada em'], ['liberada_em', 'Liberada em'], ['paga_em', 'Paga em'], ['pagamento_ref', 'Referência'], ['motivo', 'Observação']]);
}
