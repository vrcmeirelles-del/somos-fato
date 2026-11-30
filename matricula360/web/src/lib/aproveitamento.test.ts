import {describe,it,expect} from 'vitest';
import {textoComunicacaoEstudo} from './aproveitamento';
describe('comunicação de aproveitamento',()=>{
 it('não transforma período provisório em confirmado nem inventa prazo ou preço',()=>{
  const texto=textoComunicacaoEstudo(10,{periodo_provisorio:'5',periodo_confirmado:'6'},'em_analise');
  expect(texto).toContain('depende da decisão'); expect(texto).not.toContain('6º'); expect(texto).not.toContain('30 dias');expect(texto).not.toContain('R$');
 });
 it('inclui somente pendências abertas ou recebidas e o período decidido',()=>{
  const texto=textoComunicacaoEstudo(10,{parecer_versao:4,periodo_confirmado:3,matriz_destino:'Matriz real',pendencias:[{item:'Histórico',motivo:'ausente',situacao:'aberta'},{item:'Ementas',motivo:'conferidas',situacao:'conferida'}]},'decidido');
  expect(texto).toContain('Período confirmado: 3º');expect(texto).toContain('Histórico: ausente');expect(texto).not.toContain('Ementas:');
 });
});
