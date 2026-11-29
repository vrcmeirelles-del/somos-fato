import type { ItemChecklist, PortalDados } from './tipos';

export function proximoPassoIngresso(i: PortalDados['inscricoes'][number], docs: ItemChecklist[] | undefined): string {
  if (i.etapa === 'confirmado') return 'Ingresso confirmado. Aguarde as orientações da instituição para começar o curso.';
  if (i.etapa === 'perdido' || i.etapa === 'cancelado') return 'Inscrição encerrada. Se precisar, fale com a instituição.';
  if (docs?.some(d => d.obrigatorio && d.documento?.status === 'recusado')) return 'Corrija o documento sinalizado na seção Documentos.';
  if (docs?.some(d => d.obrigatorio && !d.documento)) return 'Envie os documentos marcados como obrigatórios.';
  if (docs?.some(d => d.obrigatorio && d.documento?.status === 'enviado')) return 'Acompanhe a análise dos documentos pela Secretaria.';
  if (i.etapa === 'matricula_comercial') {
    if (i.validacoes?.documental === false) return 'Acompanhe a validação documental pela Secretaria.';
    if (i.validacoes?.academica === false) return i.forma_ingresso === 'transferencia'
      ? 'Acompanhe o parecer de aproveitamento da Coordenação.' : 'Acompanhe a análise acadêmica.';
    if (i.validacoes?.financeira === false) return 'Acompanhe a validação das condições com o Financeiro.';
    return 'Aguarde a confirmação do ingresso pela instituição.';
  }
  if (i.forma_ingresso === 'transferencia') return 'Acompanhe a análise da transferência e confira se há documentos a enviar.';
  if (i.forma_ingresso === 'enem' || i.forma_ingresso === 'vestibular') return 'Veja se há alguma ação no processo seletivo.';
  return 'Acompanhe a candidatura e confira se há pendências nesta página.';
}
