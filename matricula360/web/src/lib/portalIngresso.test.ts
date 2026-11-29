import { describe, expect, it } from 'vitest';
import { proximoPassoIngresso } from './portalIngresso';
import type { ItemChecklist, PortalDados } from './tipos';

const i: PortalDados['inscricoes'][number] = { id: 1, curso: 'Direito', turno: 'noturno', modalidade: 'presencial', coorte: '2027.1',
  situacao: 'Em validação', etapa: 'matricula_comercial', forma_ingresso: 'transferencia', proposta: null,
  validacoes: { documental: true, academica: false, financeira: false } };
const doc = (status?: string): ItemChecklist => ({ tipo: 'historico', descricao: 'Histórico', obrigatorio: true, documento: status ?
  { id: 1, nome_arquivo: 'ficticio.pdf', mime: 'application/pdf', tamanho: 10, status, motivo_recusa: null, enviado_em: '', enviado_por_tipo: 'candidato' } : null });

describe('próximo passo da candidatura', () => {
  it('prioriza correção, envio, análise documental e parecer de transferência', () => {
    expect(proximoPassoIngresso(i, [doc('recusado')])).toContain('Corrija');
    expect(proximoPassoIngresso(i, [doc()])).toContain('Envie');
    expect(proximoPassoIngresso(i, [doc('enviado')])).toContain('Secretaria');
    expect(proximoPassoIngresso(i, [doc('aprovado')])).toContain('Coordenação');
  });
  it('não trata validações concluídas como confirmação e não pede ação em candidatura encerrada', () => {
    expect(proximoPassoIngresso({...i, validacoes: {documental:true, academica:true, financeira:true}}, undefined)).toContain('Aguarde a confirmação');
    expect(proximoPassoIngresso({...i, etapa:'confirmado'}, [doc()])).toContain('Ingresso confirmado');
    expect(proximoPassoIngresso({...i, etapa:'cancelado'}, [doc()])).toContain('Inscrição encerrada');
  });
});
