import { CheckCircle2, Loader2, MailX, PlayCircle } from 'lucide-react';
import { useEffect, useState } from 'react';
import { useParams } from 'react-router-dom';
import { BlocosPagina } from '../components/BlocosPagina';
import { Mensagem } from '../components/ui';
import { publico } from '../lib/api';
import { useAcao, useCarregar } from '../lib/hooks';
import { origemDaUrl } from '../lib/origem';
import { FormInscricao, InscricaoConcluida, Moldura } from './Publico';

// Página de captação pública (/p/<endereço>): blocos da instituição + formulário com a origem do lead.
export function PaginaPublica() {
  const { slug = '' } = useParams();
  const origem = origemDaUrl(slug);
  const p = useCarregar(async () => { await publico.iniciar(); return publico.pagina(slug, origem.utm_source ?? (origem.referencia ? 'referencia' : undefined)); }, [slug]);
  const [fim, setFim] = useState<{ mensagem: string; portal?: string } | null>(null);
  useEffect(() => { if (p.dados) document.title = `${p.dados.titulo} · ${p.dados.formulario.instituicao}`; }, [p.dados]);
  if (p.erro) return <Moldura><p role="alert" className="text-erro">{p.erro.message}</p></Moldura>;
  const d = p.dados;
  if (!d) return <Moldura><p className="flex items-center gap-2 text-suave"><Loader2 className="h-4 w-4 animate-spin" aria-hidden />Carregando…</p></Moldura>;
  const form = fim ? <InscricaoConcluida fim={fim} />
    : <FormInscricao slug={d.formulario_slug} d={d.formulario} origem={origem} aoConcluir={setFim} botao="Quero me inscrever" />;
  return (
    <div className="min-h-screen bg-fundo">
      <header className="border-b border-linha bg-white px-4 py-3"><div className="mx-auto max-w-5xl font-semibold text-marinho">{d.formulario.instituicao}</div></header>
      <main className="mx-auto max-w-5xl px-4 py-6"><BlocosPagina blocos={d.blocos} cor={d.cor} formulario={form} /></main>
      <footer className="mx-auto max-w-5xl px-4 pb-8 text-xs text-suave">Seus dados são tratados conforme a LGPD e o termo de consentimento acima. Você pode pedir o descadastro a qualquer momento.</footer>
    </div>
  );
}

// Descadastro em um clique (/descadastro#<código>): mostra o contato mascarado e confirma o pedido.
export function Descadastro() {
  const token = typeof location !== 'undefined' ? location.hash.replace(/^#/, '') : '';
  const [recarga, setRecarga] = useState(0);
  const r = useCarregar(async () => { await publico.iniciar(); return publico.descadastro(token); }, [token, recarga]);
  const acao = useAcao();
  useEffect(() => { document.title = 'Descadastro'; }, []);
  if (!token) return <Moldura><p>Abra o link de descadastro recebido na mensagem.</p></Moldura>;
  if (r.erro) return <Moldura><p role="alert" className="text-erro">{r.erro.message}</p></Moldura>;
  const d = r.dados;
  if (!d) return <Moldura><p className="flex items-center gap-2 text-suave"><Loader2 className="h-4 w-4 animate-spin" aria-hidden />Carregando…</p></Moldura>;
  const canal = d.canal === 'email' ? 'e-mail' : 'WhatsApp';
  const pedir = (todos: boolean) => void acao.executar(async () => { await publico.descadastro(token, true, todos); setRecarga((n) => n + 1);
    return todos ? 'Pronto: você não receberá mais mensagens da instituição por nenhum canal.' : `Pronto: você não receberá mais mensagens por ${canal}.`; });
  return (
    <Moldura instituicao={d.instituicao}>
      <div className="rounded-xl border border-linha bg-white p-5">
        <h1 className="flex items-center gap-2 text-xl font-semibold text-marinho"><MailX className="h-5 w-5" aria-hidden />Descadastro</h1>
        <Mensagem m={acao.mensagem} />
        {d.descadastrado
          ? <p className="mt-2 flex items-center gap-2 text-ok"><CheckCircle2 className="h-5 w-5" aria-hidden />O contato {d.destino} não recebe mais mensagens por {canal}.</p>
          : <><p className="mt-2">Deseja deixar de receber mensagens de {d.instituicao} por {canal} no contato {d.destino}?</p>
              <button className="btn mt-3" disabled={acao.enviando} onClick={() => pedir(false)}>Sim, não quero mais receber por {canal}</button></>}
        {!d.todos && <button className="btn btn-fantasma btn-peq mt-3 block" disabled={acao.enviando} onClick={() => pedir(true)}>Não quero receber por nenhum canal</button>}
        <p className="nota mt-3">Mensagens sobre uma matrícula em andamento podem continuar pelo portal do candidato.</p>
      </div>
    </Moldura>
  );
}

// Link de vídeo enviado ao candidato (/v#<código>): registra a abertura e leva ao vídeo. Nenhum dado do candidato na página.
export function VideoPublicoPagina() {
  const token = typeof location !== 'undefined' ? location.hash.replace(/^#/, '') : '';
  const r = useCarregar(async () => { await publico.iniciar(); return publico.video(token); }, [token]);
  const d = r.dados;
  useEffect(() => {
    if (!d) return;
    document.title = `${d.titulo} · ${d.instituicao}`;
    if (!d.demonstracao) window.location.replace(d.url);
  }, [d]);
  if (!token) return <Moldura><p>Abra o link do vídeo recebido na mensagem.</p></Moldura>;
  if (r.erro) return <Moldura><p role="alert" className="text-erro">{r.erro.message}</p></Moldura>;
  if (!d) return <Moldura><p className="flex items-center gap-2 text-suave"><Loader2 className="h-4 w-4 animate-spin" aria-hidden />Abrindo o vídeo…</p></Moldura>;
  return (
    <Moldura instituicao={d.instituicao}>
      <div className="rounded-xl border border-linha bg-white p-5">
        <h1 className="flex items-center gap-2 text-xl font-semibold text-marinho"><PlayCircle className="h-5 w-5" aria-hidden />{d.titulo}</h1>
        {d.demonstracao
          ? <p className="mt-2">Este é um vídeo de demonstração (fictício). Em uma instituição real, o candidato seria levado direto ao vídeo.</p>
          : <><p className="mt-2 text-suave">Abrindo o vídeo…</p><a className="btn mt-3 inline-flex" href={d.url} rel="noopener noreferrer">Assistir agora</a></>}
      </div>
    </Moldura>
  );
}
