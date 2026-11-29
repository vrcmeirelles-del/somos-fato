import type { Etapa, ItemOportunidade, Pagina } from './tipos';

export const ETAPAS_CAPTACAO: Etapa[] = ['novo', 'contato', 'inscrito', 'pre_matricula', 'matricula_comercial'];
export type PrioridadeCaptacao = 'prazo' | 'atribuicao' | 'primeiro' | 'pendencia' | 'acompanhar';
const ordem: PrioridadeCaptacao[] = ['prazo', 'atribuicao', 'primeiro', 'pendencia', 'acompanhar'];

export function filaCaptacao(colunas: [Etapa, Pagina<ItemOportunidade>][], agora: number) {
  const abertas = colunas.filter(([etapa]) => ETAPAS_CAPTACAO.includes(etapa));
  const linhas = abertas.flatMap(([, pagina]) => pagina.itens).filter(o => ETAPAS_CAPTACAO.includes(o.etapa)).map(o => {
    const data = o.proxima_tarefa_em ? Date.parse(o.proxima_tarefa_em) : NaN;
    const vencimento = Number.isFinite(data) ? data : null;
    const prazo = o.sla_atrasado === true || (vencimento !== null && vencimento <= agora);
    const prioridade: PrioridadeCaptacao = prazo ? 'prazo' : !o.responsavel ? 'atribuicao' :
      o.etapa === 'novo' && o.ultima_interacao_em === null ? 'primeiro' :
      o.etapa === 'matricula_comercial' ? 'pendencia' : 'acompanhar';
    return { o, prioridade, vencimento };
  });
  linhas.sort((a, b) => ordem.indexOf(a.prioridade) - ordem.indexOf(b.prioridade) ||
    (a.vencimento ?? Infinity) - (b.vencimento ?? Infinity) || a.o.id - b.o.id);
  return { linhas, total: abertas.reduce((n, [, p]) => n + p.total, 0) };
}
