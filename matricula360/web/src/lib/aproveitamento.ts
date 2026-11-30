import type { Aproveitamento, DisciplinaAproveitamento } from './tipos';
export interface PendenciaEstudo { item: string; motivo: string; situacao: 'aberta'|'recebida'|'conferida'; responsavel?: string; solicitado_em?: string; recebido_em?: string }
export interface DisciplinaEstudo extends DisciplinaAproveitamento { justificativa?: string; documento_ref?: string; unidade?: string; origem_concluida?: boolean }
export interface DadosFluxo {
 periodo_declarado?: string; periodo_provisorio?: string; data_ingresso?: string; evidencia_ingresso?: string;
 historico_ref?: string; ementas_ref?: string; declaracao_integral_ref?: string; pendencias?: PendenciaEstudo[];
 limite_documental?: string; fundamento_prazo?: string; matriz_destino?: string; fundamento_periodo?: string;
 periodo_confirmado?: number|string; remanescentes?: string; enquadramento_financeiro?: string; edital_ref?: string;
 tempestividade?: string; fundamento_tempestividade?: string;
 autorizacao?: { cargo: string; ato: string; em: string }; parecer_versao?: number;
 comprovante_lancamento?: string; ultima_comunicacao?: { texto: string; comprovante: string; em: string };
}
export interface FluxoEstudo extends Aproveitamento {
 ies_id: number;
 equipe_autorizavel: {id:string;nome:string}[];
 fluxo: { oportunidade_id: number; versao: number; status: string; dados: DadosFluxo; atualizado_em: string }|null;
 permissoes: { triar: boolean; decidir: boolean; financeiro: boolean; autorizar: boolean; lancar: boolean; designar: boolean };
 historico: { versao: number; acao: string; status: string; por: string; em: string }[];
 autoridades: { usuario_id: string; nome: string; cargo: string; ato: string }[];
}
export const SITUACOES_ESTUDO: Record<string,string> = {
 recebido:'Recebido', aguardando_documentos:'Aguardando complementação documental', em_analise:'Em análise curricular',
 decidido:'Período confirmado pela coordenação', aguardando_autorizacao:'Aguardando autorização da Pró-Reitoria',
 aguardando_lancamento:'Aguardando lançamento pela Secretaria', concluido:'Lançamento registrado',
};
export function textoComunicacaoEstudo(op: number, dados: DadosFluxo, status: string) {
 const pendentes=(dados.pendencias??[]).filter(p=>p.situacao!=='conferida');
 return `Aproveitamento de estudos — protocolo #${op}. Situação: ${SITUACOES_ESTUDO[status]??status}.\n`+
 (dados.parecer_versao ? `Período confirmado: ${dados.periodo_confirmado}º. Matriz: ${dados.matriz_destino}. Consulte o parecer e as equivalências no portal.\n` : 'O período definitivo depende da decisão curricular da coordenação.\n')+
 (pendentes.length ? 'Pendências: '+pendentes.map(p=>`${p.item}: ${p.motivo}`).join('; ')+'.\n' : '')+
 (dados.limite_documental ? `Data documental informada pela instituição: ${dados.limite_documental}.\n` : '')+
 `Enquadramento financeiro: ${dados.enquadramento_financeiro||'aguardando validação pela área responsável'}.`;
}
