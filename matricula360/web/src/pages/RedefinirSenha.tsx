import { KeyRound, Loader2, Mail } from 'lucide-react';
import { useEffect, useRef, useState, type FormEvent } from 'react';
import { DoisFatores } from '../components/DoisFatores';
import { api, publico } from '../lib/api';
import type { ErroApi } from '../lib/supabase';

// Pedido do link por e-mail. A resposta é a mesma exista ou não a conta (não revela quem tem cadastro).
export function PedirRedefinicao({ emailInicial = '', aoVoltar, comTitulo = true }: { emailInicial?: string; aoVoltar?: () => void; comTitulo?: boolean }) {
  const [email, setEmail] = useState(emailInicial);
  const [erro, setErro] = useState('');
  const [enviado, setEnviado] = useState(false);
  const [enviando, setEnviando] = useState(false);
  async function enviar(ev: FormEvent) {
    ev.preventDefault();
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email.trim())) { setErro('Digite um e-mail válido.'); return; }
    setErro(''); setEnviando(true);
    try { await api.pedirRedefinicao(email); setEnviado(true); } catch (e) { setErro((e as Error).message); } finally { setEnviando(false); }
  }
  if (enviado) return (
    <div className="grid gap-3" role="status">
      <p className="flex items-start gap-2"><Mail className="mt-1 h-4 w-4 shrink-0 text-tec" aria-hidden />
        <span>Se houver conta com <strong>{email.trim()}</strong>, enviamos um link para criar uma nova senha. Confira também a caixa de spam. O link vale por tempo limitado e só pode ser usado uma vez.</span></p>
      {aoVoltar && <button type="button" className="btn btn-fantasma" onClick={aoVoltar}>Voltar ao login</button>}
    </div>
  );
  return (
    <form onSubmit={(e) => void enviar(e)} className="grid gap-3" noValidate aria-label="Pedir link para redefinir a senha">
      {comTitulo && <h2 className="text-xl font-semibold">Redefinir senha</h2>}
      <p className="text-sm">Digite o e-mail da sua conta. Você recebe um link para criar uma nova senha.</p>
      <label className="grid gap-1">E-mail<input id="email-redefinir" className="campo" type="email" autoComplete="username" required value={email} onChange={(e) => setEmail(e.target.value)} autoFocus /></label>
      <button className="btn" type="submit" disabled={enviando}>{enviando ? 'Enviando…' : 'Enviar link'}</button>
      {aoVoltar && <button type="button" className="btn btn-fantasma" onClick={aoVoltar}>Voltar ao login</button>}
      {erro && <p role="alert" className="text-erro">{erro}</p>}
    </form>
  );
}

// Nova senha + confirmação. Com verificação em duas etapas, pede o código e repete a troca.
export function NovaSenha({ aoConcluir, rotulo = 'Salvar nova senha' }: { aoConcluir: () => Promise<void> | void; rotulo?: string }) {
  const [senha, setSenha] = useState('');
  const [confirma, setConfirma] = useState('');
  const [erro, setErro] = useState('');
  const [enviando, setEnviando] = useState(false);
  const [pedirCodigo, setPedirCodigo] = useState(false);
  const pendente = useRef('');
  async function trocar(nova: string) {
    setErro(''); setEnviando(true);
    try { await api.alterarSenha(nova); pendente.current = ''; setSenha(''); setConfirma(''); await aoConcluir(); }
    catch (e) {
      if ((e as ErroApi).codigo === 'insufficient_aal') { pendente.current = nova; setPedirCodigo(true); }
      else setErro((e as Error).message);
    } finally { setEnviando(false); }
  }
  function enviar(ev: FormEvent) {
    ev.preventDefault();
    if (senha.length < 8) { setErro('A senha precisa ter pelo menos 8 caracteres.'); return; }
    if (senha !== confirma) { setErro('As duas senhas não conferem.'); return; }
    void trocar(senha);
  }
  if (pedirCodigo) return (
    <DoisFatores modo="codigo" aoConcluir={async () => { setPedirCodigo(false); await trocar(pendente.current); }}
      aoSair={() => { pendente.current = ''; setPedirCodigo(false); }} />
  );
  return (
    <form onSubmit={enviar} className="grid gap-3" noValidate>
      <label className="grid gap-1">Nova senha (mínimo de 8 caracteres)<input id="nova-senha" className="campo" type="password" autoComplete="new-password" required minLength={8} value={senha} onChange={(e) => setSenha(e.target.value)} /></label>
      <label className="grid gap-1">Repita a nova senha<input id="confirma-senha" className="campo" type="password" autoComplete="new-password" required value={confirma} onChange={(e) => setConfirma(e.target.value)} /></label>
      <button className="btn" type="submit" disabled={enviando}><KeyRound className="h-4 w-4" aria-hidden />{enviando ? 'Salvando…' : rotulo}</button>
      {erro && <p role="alert" className="text-erro">{erro}</p>}
    </form>
  );
}

// Página aberta pelo link do e-mail: assume a sessão de recuperação, troca a senha e encerra a sessão.
export function RedefinirSenha() {
  const [etapa, setEtapa] = useState<'carregando' | 'nova' | 'pedir' | 'feito'>('carregando');
  const [erro, setErro] = useState('');
  // Lido uma vez: o efeito pode rodar de novo (modo estrito) depois que o token já saiu da barra de endereço.
  const [fragmento] = useState(() => location.hash);
  useEffect(() => {
    document.title = 'Redefinir senha · Matrícula 360°';
    // Tira o token da barra de endereço (histórico, captura de tela, compartilhamento).
    if (location.hash) history.replaceState(null, '', location.pathname);
    publico.iniciar()
      .then(() => setEtapa(api.assumirRecuperacao(fragmento) === 'ok' ? 'nova' : 'pedir'))
      .catch((e: Error) => { setErro(e.message); setEtapa('pedir'); });
  }, [fragmento]);
  return (
    <>
      <header className="bg-marinho px-4 py-4 text-white sm:px-[5vw]"><strong>MATRÍCULA 360°</strong></header>
      <main className="mx-auto max-w-md px-4 py-8">
        <h1 className="mb-3 text-3xl font-bold">Redefinir senha</h1>
        <div className="cartao-base">
          {etapa === 'carregando' && <p className="flex items-center gap-2 text-suave"><Loader2 className="h-4 w-4 animate-spin" aria-hidden />Conferindo o link…</p>}
          {etapa === 'nova' && <NovaSenha aoConcluir={async () => { await api.sair(); setEtapa('feito'); }} />}
          {etapa === 'pedir' && <>{erro && <p role="alert" className="mb-3 text-erro">{erro}</p>}<PedirRedefinicao comTitulo={false} aoVoltar={() => location.assign('/login')} /></>}
          {etapa === 'feito' && (
            <div className="grid gap-3" role="status">
              <p>Senha alterada. Entre com a nova senha.</p>
              <a className="btn" href="/login">Ir para o login</a>
            </div>)}
        </div>
      </main>
    </>
  );
}
