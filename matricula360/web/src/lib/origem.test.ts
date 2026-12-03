import { describe, expect, it } from 'vitest';
import { lerOrigem, linkComUtm } from './origem';

describe('origem do lead', () => {
  it('lê UTM, clique e referência', () => {
    expect(lerOrigem('?utm_source=facebook&utm_campaign=vest27&fbclid=abc&x=1', 'https://www.instagram.com/p/1', 'vestibular'))
      .toEqual({ utm_source: 'facebook', utm_campaign: 'vest27', fbclid: 'abc', pagina: 'vestibular', referencia: 'www.instagram.com' });
    expect(lerOrigem('', '')).toEqual({});
  });
  it('monta link com UTM', () => {
    expect(linkComUtm('https://x.br/p/vest', { source: 'meta', medium: 'cpc', campaign: 'vest27' })).toBe('https://x.br/p/vest?utm_source=meta&utm_medium=cpc&utm_campaign=vest27');
    expect(linkComUtm('https://x.br/p/vest', {})).toBe('https://x.br/p/vest');
  });
});
