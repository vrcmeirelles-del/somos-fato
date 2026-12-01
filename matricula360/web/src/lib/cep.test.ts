import { describe, expect, it } from 'vitest';
import { formatarCep, lerViaCep, soDigitosCep } from './cep';

describe('CEP', () => {
  it('formata e limpa', () => {
    expect(formatarCep('01310100')).toBe('01310-100');
    expect(formatarCep('01310-1009')).toBe('01310-100');
    expect(soDigitosCep(' 01.310-100 ')).toBe('01310100');
  });
  it('lê a resposta do ViaCEP', () => {
    expect(lerViaCep({ logradouro: 'Avenida Paulista', bairro: 'Bela Vista', localidade: 'São Paulo', uf: 'sp' }))
      .toEqual({ logradouro: 'Avenida Paulista', bairro: 'Bela Vista', cidade: 'São Paulo', uf: 'SP' });
    expect(lerViaCep({ erro: true })).toBeNull();
    expect(lerViaCep(null)).toBeNull();
  });
});
