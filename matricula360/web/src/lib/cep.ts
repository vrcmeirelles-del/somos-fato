// CEP: formatação e consulta ao ViaCEP (serviço público e gratuito). Só o CEP sai do navegador; se a consulta falhar
// (sem rede ou bloqueada pela política de segurança do site), o candidato preenche o endereço à mão.
export const soDigitosCep = (v: string) => v.replace(/\D/g, '').slice(0, 8);
export const formatarCep = (v: string) => { const d = soDigitosCep(v); return d.length > 5 ? `${d.slice(0, 5)}-${d.slice(5)}` : d; };

export interface EnderecoCep { logradouro: string; bairro: string; cidade: string; uf: string }

export function lerViaCep(j: unknown): EnderecoCep | null {
  if (!j || typeof j !== 'object' || (j as { erro?: unknown }).erro) return null;
  const o = j as Record<string, unknown>;
  const s = (k: string) => (typeof o[k] === 'string' ? (o[k] as string).trim() : '');
  if (!s('uf') || !s('localidade')) return null;
  return { logradouro: s('logradouro'), bairro: s('bairro'), cidade: s('localidade'), uf: s('uf').toUpperCase() };
}

export async function consultarCep(cep: string, sinal?: AbortSignal): Promise<EnderecoCep | null> {
  const d = soDigitosCep(cep);
  if (d.length !== 8) return null;
  try {
    const r = await fetch(`https://viacep.com.br/ws/${d}/json/`, { signal: sinal, referrerPolicy: 'no-referrer', credentials: 'omit' });
    if (!r.ok) return null;
    return lerViaCep(await r.json());
  } catch { return null; }
}
