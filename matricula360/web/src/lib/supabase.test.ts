import { beforeEach, describe, expect, it } from 'vitest';
import { ErroApi, criarCliente, lerSessao } from './supabase';

type Resp = { status: number; corpo: unknown };
function falso(respostas: Resp[]) {
  const chamadas: { url: string; init?: RequestInit }[] = [];
  const http = (async (url: string, init?: RequestInit) => {
    chamadas.push({ url, init });
    const r = respostas.shift();
    if (!r) throw new Error('chamada inesperada: ' + url);
    return new Response(JSON.stringify(r.corpo), { status: r.status, headers: { 'content-type': 'application/json' } });
  }) as unknown as typeof fetch;
  return { http, chamadas };
}
const token = { access_token: 'a1', refresh_token: 'r1', expires_in: 3600, user: { email: 'x@example.com' } };

describe('cliente Supabase', () => {
  beforeEach(() => sessionStorage.clear());

  it('login guarda sessão e RPC envia apikey + bearer', async () => {
    const f = falso([{ status: 200, corpo: token }, { status: 200, corpo: { ok: 1 } }]);
    const c = criarCliente('https://p.supabase.co', 'sb_publishable_x', f.http);
    await c.entrar('x@example.com', 'segredo');
    expect(lerSessao()?.email).toBe('x@example.com');
    expect(await c.rpc('rpc_me')).toEqual({ ok: 1 });
    const h = f.chamadas[1]!.init!.headers as Record<string, string>;
    expect(f.chamadas[1]!.url).toBe('https://p.supabase.co/rest/v1/rpc/rpc_me');
    expect(h.apikey).toBe('sb_publishable_x');
    expect(h.authorization).toBe('Bearer a1');
  });

  it('credencial errada vira mensagem genérica (sem revelar se o e-mail existe)', async () => {
    const f = falso([{ status: 400, corpo: { error_description: 'Invalid login credentials' } }]);
    const c = criarCliente('https://p.supabase.co', 'k', f.http);
    await expect(c.entrar('x@example.com', 'errada')).rejects.toMatchObject({ message: 'Credenciais inválidas', status: 400 });
    expect(lerSessao()).toBeNull();
  });

  it('mapeia códigos lógicos do banco para status da interface', async () => {
    const casos: [string, number][] = [['P0002', 404], ['42501', 403], ['40001', 409], ['22023', 422]];
    for (const [code, status] of casos) {
      const f = falso([{ status: 200, corpo: token }, { status: 400, corpo: { code, message: 'm', details: '7' } }]);
      const c = criarCliente('https://p.supabase.co', 'k', f.http);
      await c.entrar('x@example.com', 's');
      const e = await c.rpc('rpc_x').catch((x: ErroApi) => x);
      expect(e).toBeInstanceOf(ErroApi);
      expect((e as ErroApi).status).toBe(status);
      if (code === '40001') expect((e as ErroApi).detalhe).toBe('7');
    }
  });

  it('JWT expirado: renova uma vez e repete a chamada', async () => {
    const f = falso([
      { status: 200, corpo: token },
      { status: 401, corpo: { message: 'JWT expired' } },
      { status: 200, corpo: { ...token, access_token: 'a2', refresh_token: 'r2' } },
      { status: 200, corpo: { ok: 2 } },
    ]);
    const c = criarCliente('https://p.supabase.co', 'k', f.http);
    await c.entrar('x@example.com', 's');
    expect(await c.rpc('rpc_me')).toEqual({ ok: 2 });
    expect(f.chamadas[2]!.url).toContain('grant_type=refresh_token');
    expect((f.chamadas[3]!.init!.headers as Record<string, string>).authorization).toBe('Bearer a2');
  });

  it('sem sessão não chama a rede', async () => {
    const f = falso([]);
    const c = criarCliente('https://p.supabase.co', 'k', f.http);
    await expect(c.rpc('rpc_me')).rejects.toMatchObject({ status: 401 });
    expect(f.chamadas.length).toBe(0);
  });

  it('sair limpa a sessão local mesmo se o logout remoto falhar', async () => {
    const f = falso([{ status: 200, corpo: token }, { status: 500, corpo: {} }]);
    const c = criarCliente('https://p.supabase.co', 'k', f.http);
    await c.entrar('x@example.com', 's');
    await c.sair();
    expect(lerSessao()).toBeNull();
  });

  describe('redefinição de senha', () => {
    it('pede o link com redirect codificado e sem sessão', async () => {
      const f = falso([{ status: 200, corpo: {} }]);
      const c = criarCliente('https://p.supabase.co', 'k', f.http);
      await c.pedirRedefinicao('  x@example.com ', 'https://m360.app/redefinir-senha');
      expect(f.chamadas[0]!.url).toBe('https://p.supabase.co/auth/v1/recover?redirect_to=https%3A%2F%2Fm360.app%2Fredefinir-senha');
      const h = f.chamadas[0]!.init!.headers as Record<string, string>;
      expect(h.authorization).toBeUndefined();
      expect(JSON.parse(String(f.chamadas[0]!.init!.body))).toEqual({ email: 'x@example.com' });
    });

    it('limite de envio vira mensagem clara', async () => {
      const f = falso([{ status: 429, corpo: { error_code: 'over_email_send_rate_limit' } }]);
      const c = criarCliente('https://p.supabase.co', 'k', f.http);
      await expect(c.pedirRedefinicao('x@example.com', 'https://a/b')).rejects.toMatchObject({ status: 429, message: expect.stringMatching(/Aguarde/) });
    });

    it('assume a sessão do link de recuperação', () => {
      const c = criarCliente('https://p.supabase.co', 'k', falso([]).http);
      expect(c.assumirRecuperacao('#access_token=a9&refresh_token=r9&expires_in=3600&token_type=bearer&type=recovery')).toBe('ok');
      expect(lerSessao()?.access).toBe('a9');
      expect(lerSessao()?.refresh).toBe('r9');
    });

    it('sem fragmento: não há link; link expirado ou de outro tipo: erro claro e sem sessão', () => {
      const c = criarCliente('https://p.supabase.co', 'k', falso([]).http);
      expect(c.assumirRecuperacao('')).toBe('sem_link');
      expect(() => c.assumirRecuperacao('#error=access_denied&error_code=otp_expired&error_description=Email+link+is+invalid+or+has+expired'))
        .toThrow(/expirou/);
      expect(() => c.assumirRecuperacao('#access_token=a&refresh_token=r&type=signup')).toThrow(/não é de redefinição/);
      expect(lerSessao()).toBeNull();
    });

    it('troca a senha com PUT /user e a sessão atual', async () => {
      const f = falso([{ status: 200, corpo: { id: 'u' } }]);
      const c = criarCliente('https://p.supabase.co', 'k', f.http);
      c.assumirRecuperacao('#access_token=a9&refresh_token=r9&expires_in=3600&type=recovery');
      await c.alterarSenha('nova-senha-123');
      expect(f.chamadas[0]!.url).toBe('https://p.supabase.co/auth/v1/user');
      expect(f.chamadas[0]!.init!.method).toBe('PUT');
      expect((f.chamadas[0]!.init!.headers as Record<string, string>).authorization).toBe('Bearer a9');
      expect(JSON.parse(String(f.chamadas[0]!.init!.body))).toEqual({ password: 'nova-senha-123' });
    });

    it('recusa senha curta sem chamar o servidor', async () => {
      const f = falso([]);
      const c = criarCliente('https://p.supabase.co', 'k', f.http);
      c.assumirRecuperacao('#access_token=a&refresh_token=r&type=recovery');
      await expect(c.alterarSenha('curta')).rejects.toMatchObject({ codigo: 'senha_curta' });
      expect(f.chamadas).toHaveLength(0);
    });

    it('traduz os erros do Supabase: 2FA pendente, senha repetida, senha fraca', async () => {
      const casos: [Resp, string][] = [
        [{ status: 401, corpo: { error_code: 'insufficient_aal', msg: 'AAL2 session is required to update email or password when MFA is enabled.' } }, 'insufficient_aal'],
        [{ status: 422, corpo: { error_code: 'same_password', msg: 'New password should be different from the old password.' } }, 'same_password'],
        [{ status: 422, corpo: { error_code: 'weak_password', msg: 'Password is known to be weak' } }, 'weak_password'],
      ];
      for (const [resp, codigo] of casos) {
        const c = criarCliente('https://p.supabase.co', 'k', falso([resp]).http);
        c.assumirRecuperacao('#access_token=a&refresh_token=r&type=recovery');
        const e = await c.alterarSenha('senha-boa-123').catch((x: ErroApi) => x);
        expect((e as ErroApi).codigo).toBe(codigo);
        expect((e as ErroApi).message).not.toMatch(/AAL2|password/i);
      }
    });
  });
});
