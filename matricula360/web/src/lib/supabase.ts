// Cliente mínimo do Supabase (Auth + RPC), sem SDK: menos superfície e controle total dos erros.
// Toda autorização acontece no banco (RLS + RPCs). Este cliente só autentica e transporta.
const CHAVE_SESSAO = 'm360_sb_sessao';

export interface Sessao { access: string; refresh: string; expira: number; email?: string }
export interface Fator { id: string; friendly_name?: string; factor_type: string; status: 'verified' | 'unverified'; created_at?: string }
export interface Config { modo: 'supabase' | 'local'; supabase_url?: string; supabase_chave_publicavel?: string }

export class ErroApi extends Error {
  constructor(message: string, public status: number, public codigo?: string, public detalhe?: string | null) { super(message); }
}

// Códigos lógicos devolvidos pelas RPCs (ver migrações 2 e 6) -> status HTTP para a interface.
export const STATUS_POR_CODIGO: Record<string, number> = { P0002: 404, '42501': 403, '40001': 409, '22023': 422 };

export function lerSessao(): Sessao | null {
  try { return JSON.parse(sessionStorage.getItem(CHAVE_SESSAO) || 'null') as Sessao | null; } catch { return null; }
}
function gravarSessao(s: Sessao | null): void {
  try { if (s) sessionStorage.setItem(CHAVE_SESSAO, JSON.stringify(s)); else sessionStorage.removeItem(CHAVE_SESSAO); } catch { /* sem storage */ }
}

export function criarCliente(url: string, chave: string, http: typeof fetch = (...a) => fetch(...a)) {
  async function auth(caminho: string, corpo: unknown, token?: string) {
    const r = await http(`${url}/auth/v1/${caminho}`, {
      method: 'POST',
      headers: { apikey: chave, 'content-type': 'application/json', ...(token ? { authorization: `Bearer ${token}` } : {}) },
      body: JSON.stringify(corpo ?? {}),
    });
    const d = (await r.json().catch(() => ({}))) as Record<string, unknown>;
    if (!r.ok) {
      const msg = r.status === 400 ? 'Credenciais inválidas' : String(d.error_description || d.msg || d.message || 'Falha na autenticação');
      throw new ErroApi(msg, r.status);
    }
    return d;
  }
  function guardar(d: Record<string, unknown>, email?: string) {
    gravarSessao({ access: String(d.access_token), refresh: String(d.refresh_token), expira: Date.now() + Number(d.expires_in) * 1000,
      email: email ?? (d.user as { email?: string } | undefined)?.email });
  }
  // Verificação em duas etapas (Supabase Auth MFA, TOTP). O banco confere o nível da sessão (aal) em cada operação.
  async function authSessao(metodo: 'GET' | 'POST' | 'PUT' | 'DELETE', caminho: string, corpo?: unknown) {
    const s = lerSessao();
    if (!s) throw new ErroApi('Sessão ausente', 401);
    const r = await http(`${url}/auth/v1/${caminho}`, {
      method: metodo, headers: { apikey: chave, authorization: `Bearer ${s.access}`, 'content-type': 'application/json' },
      ...(metodo === 'GET' ? {} : { body: JSON.stringify(corpo ?? {}) }),
    });
    const d = (await r.json().catch(() => ({}))) as Record<string, unknown>;
    if (!r.ok) throw new ErroApi(r.status === 422 && /code/i.test(String(d.msg ?? d.message ?? '')) ? 'Código inválido ou expirado' : String(d.msg || d.message || d.error_description || `Erro ${r.status}`), r.status,
      typeof d.error_code === 'string' ? d.error_code : undefined);
    return d;
  }
  // Redefinição de senha (Supabase Auth). O pedido responde igual exista ou não a conta: não revela quem tem cadastro.
  async function pedirRedefinicao(email: string, voltarPara: string) {
    const r = await http(`${url}/auth/v1/recover?redirect_to=${encodeURIComponent(voltarPara)}`, {
      method: 'POST', headers: { apikey: chave, 'content-type': 'application/json' }, body: JSON.stringify({ email: email.trim() }),
    });
    if (r.ok) return;
    const d = (await r.json().catch(() => ({}))) as Record<string, unknown>;
    if (r.status === 429) throw new ErroApi('Muitos pedidos seguidos. Aguarde alguns minutos e tente de novo.', 429, 'over_email_send_rate_limit');
    if (r.status === 400 || r.status === 422) throw new ErroApi('Confira o e-mail digitado.', r.status, typeof d.error_code === 'string' ? d.error_code : undefined);
    throw new ErroApi('Não foi possível enviar o link agora. Tente de novo em instantes.', r.status);
  }
  // O link do e-mail volta com a sessão de recuperação no fragmento (#access_token=…&type=recovery) ou com o erro.
  function assumirRecuperacao(fragmento: string): 'ok' | 'sem_link' {
    const p = new URLSearchParams(fragmento.replace(/^#/, ''));
    if (p.get('error') || p.get('error_code')) {
      const expirado = p.get('error_code') === 'otp_expired' || /expired|invalid/i.test(p.get('error_description') ?? '');
      throw new ErroApi(expirado ? 'Este link expirou ou já foi usado. Peça um novo.' : 'Link de redefinição inválido. Peça um novo.', 401, p.get('error_code') ?? 'link_invalido');
    }
    if (!p.get('access_token') || !p.get('refresh_token')) return 'sem_link';
    if (p.get('type') !== 'recovery') throw new ErroApi('Este link não é de redefinição de senha.', 400, 'link_invalido');
    guardar({ access_token: p.get('access_token'), refresh_token: p.get('refresh_token'), expires_in: Number(p.get('expires_in')) || 3600 });
    return 'ok';
  }
  // Troca a senha da sessão atual. Conta com verificação em duas etapas exige sessão confirmada pelo código (aal2).
  async function alterarSenha(nova: string) {
    if (nova.length < 8) throw new ErroApi('A senha precisa ter pelo menos 8 caracteres.', 422, 'senha_curta');
    try {
      await authSessao('PUT', 'user', { password: nova });
    } catch (e) {
      const x = e as ErroApi;
      if (x.codigo === 'insufficient_aal' || /AAL2/i.test(x.message)) throw new ErroApi('Confirme o código do aplicativo autenticador para trocar a senha.', 403, 'insufficient_aal');
      if (x.codigo === 'same_password') throw new ErroApi('A nova senha precisa ser diferente da atual.', 422, 'same_password');
      if (x.codigo === 'weak_password') throw new ErroApi('Senha fraca: use mais caracteres, misturando letras, números e símbolos.', 422, 'weak_password');
      if (x.status === 401) throw new ErroApi('Sessão expirada. Peça um novo link de redefinição.', 401, x.codigo);
      throw x;
    }
  }
  async function fatores(): Promise<Fator[]> {
    const u = await authSessao('GET', 'user');
    return ((u.factors as Fator[] | undefined) ?? []).filter((f) => f.factor_type === 'totp');
  }
  async function cadastrarTotp(): Promise<{ id: string; qr: string; segredo: string }> {
    for (const f of await fatores()) if (f.status !== 'verified') await authSessao('DELETE', `factors/${f.id}`).catch(() => undefined);
    const d = await authSessao('POST', 'factors', { factor_type: 'totp', friendly_name: `Matrícula 360° ${new Date().toISOString().slice(0, 16)}` });
    const t = d.totp as { qr_code: string; secret: string };
    return { id: String(d.id), qr: t.qr_code, segredo: t.secret };
  }
  async function verificarTotp(fator: string, codigo: string) {
    const ch = await authSessao('POST', `factors/${fator}/challenge`);
    const s = lerSessao();
    guardar(await authSessao('POST', `factors/${fator}/verify`, { challenge_id: ch.id, code: codigo.trim() }), s?.email);
  }
  async function removerFator(fator: string) { await authSessao('DELETE', `factors/${fator}`); }
  // Cadastro pelo convite (Supabase Auth). Sem sessão de volta = o projeto exige confirmar o e-mail antes de entrar.
  async function cadastrar(email: string, senha: string): Promise<'entrou' | 'confirmar_email'> {
    const d = await auth('signup', { email, password: senha });
    if (d.access_token) { guardar(d, email); return 'entrou'; }
    return 'confirmar_email';
  }
  async function entrar(email: string, senha: string) { guardar(await auth('token?grant_type=password', { email, password: senha })); }
  async function renovar() {
    const s = lerSessao();
    if (!s?.refresh) throw new ErroApi('Sessão expirada', 401);
    guardar(await auth('token?grant_type=refresh_token', { refresh_token: s.refresh }), s.email);
  }
  async function sair() {
    const s = lerSessao();
    gravarSessao(null);
    if (s?.access) await auth('logout', {}, s.access).catch(() => undefined);
  }
  async function rpc<T>(nome: string, args: Record<string, unknown> = {}, tentativa = 0): Promise<T> {
    let s = lerSessao();
    if (!s) throw new ErroApi('Sessão ausente', 401);
    if (s.expira - Date.now() < 60_000) { await renovar(); s = lerSessao(); }
    const r = await http(`${url}/rest/v1/rpc/${nome}`, {
      method: 'POST',
      headers: { apikey: chave, authorization: `Bearer ${s!.access}`, 'content-type': 'application/json' },
      body: JSON.stringify(args),
    });
    const d = (await r.json().catch(() => null)) as { code?: string; message?: string; details?: string | null } | null;
    if (r.status === 401 && /JWT/i.test(d?.message ?? '') && tentativa === 0) { await renovar(); return rpc<T>(nome, args, 1); }
    if (!r.ok) throw new ErroApi(d?.message || `Erro ${r.status}`, (d?.code && STATUS_POR_CODIGO[d.code]) || r.status, d?.code, d?.details);
    return d as T;
  }
  // Chamada pública (formulário e portal do candidato): só a chave publicável, sem sessão. O banco libera apenas rpc_publico_*.
  async function rpcPublico<T>(nome: string, args: Record<string, unknown> = {}): Promise<T> {
    if (!nome.startsWith('rpc_publico_')) throw new ErroApi('Chamada pública não permitida', 403);
    const r = await http(`${url}/rest/v1/rpc/${nome}`, { method: 'POST', headers: { apikey: chave, 'content-type': 'application/json' }, body: JSON.stringify(args) });
    const d = (await r.json().catch(() => null)) as { code?: string; message?: string; details?: string | null } | null;
    if (!r.ok) throw new ErroApi(d?.message || `Erro ${r.status}`, (d?.code && STATUS_POR_CODIGO[d.code]) || r.status, d?.code, d?.details);
    return d as T;
  }
  return { entrar, cadastrar, sair, rpc, rpcPublico, fatores, cadastrarTotp, verificarTotp, removerFator, pedirRedefinicao, assumirRecuperacao, alterarSenha };
}
export type Cliente = ReturnType<typeof criarCliente>;
