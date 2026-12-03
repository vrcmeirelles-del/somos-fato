import { describe, expect, it } from 'vitest';
import { mapearCabecalho, montarLinhas } from './importacao';

describe('importação de base', () => {
  it('reconhece colunas por sinônimo, com e sem acento', () => {
    const m = mapearCabecalho(['Nome', 'E-mail', 'Celular', 'Conversão de origem', 'Opt-out']);
    expect(m.nome).toBe(0); expect(m.email).toBe(1); expect(m.telefone).toBe(2); expect(m.campanha).toBe(3); expect(m.optout_email).toBe(4);
    expect(m.curso).toBeNull();
  });
  it('monta as linhas e ignora linhas vazias', () => {
    const m = mapearCabecalho(['nome', 'email']);
    expect(montarLinhas([['Ana', 'a@x.br'], ['', ''], ['Bia', ' b@x.br ']], m)).toEqual([{ nome: 'Ana', email: 'a@x.br' }, { nome: 'Bia', email: 'b@x.br' }]);
  });
});
