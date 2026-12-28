import { CheckCircle2, ChevronDown, Quote } from 'lucide-react';
import type { ReactNode } from 'react';
import { textoSobre } from '../lib/cores';
import type { Bloco } from '../lib/tipos';

// Desenha os blocos de uma página de captação. Texto puro (sem HTML), com quebras de linha preservadas.
// O bloco "destaque" recebe ao lado o formulário (passado em "formulario"); os botões levam ao formulário (#inscricao).
export function BlocosPagina({ blocos, cor, formulario }: { blocos: Bloco[]; cor: string; formulario?: ReactNode }) {
  const tx = textoSobre(cor);
  const temDestaque = blocos.some((b) => b.tipo === 'destaque');
  return (
    <div className="space-y-8">
      {blocos.map((b, i) => <BlocoUm key={i} b={b} cor={cor} tx={tx} formulario={b.tipo === 'destaque' ? formulario : undefined} />)}
      {!temDestaque && formulario && <section id="inscricao">{formulario}</section>}
    </div>
  );
}

function Titulo({ children }: { children?: string }) {
  return children ? <h2 className="mb-3 text-xl font-semibold text-marinho sm:text-2xl">{children}</h2> : null;
}
function Paragrafo({ children }: { children?: string }) {
  return children ? <p className="whitespace-pre-line text-base leading-relaxed text-texto">{children}</p> : null;
}

function BlocoUm({ b, cor, tx, formulario }: { b: Bloco; cor: string; tx: string; formulario?: ReactNode }) {
  const itens = b.itens ?? [];
  switch (b.tipo) {
    case 'destaque':
      return (
        <section className="overflow-hidden rounded-2xl" style={{ background: cor, color: tx }}>
          <div className="grid gap-6 p-6 sm:p-10 lg:grid-cols-[1.1fr_1fr] lg:items-start">
            <div>
              {b.titulo && <h1 className="text-3xl font-bold leading-tight sm:text-4xl">{b.titulo}</h1>}
              {b.texto && <p className="mt-3 whitespace-pre-line text-lg opacity-95">{b.texto}</p>}
              {b.botao && <a href="#inscricao" className="mt-5 inline-flex items-center gap-1 rounded-lg px-5 py-3 font-semibold lg:hidden" style={{ background: tx, color: cor }}>
                {b.botao}<ChevronDown className="h-4 w-4" aria-hidden /></a>}
            </div>
            {formulario && <div id="inscricao" className="text-texto [&_form]:mt-0">{formulario}</div>}
          </div>
        </section>);
    case 'beneficios':
      return (
        <section><Titulo>{b.titulo}</Titulo><Paragrafo>{b.texto}</Paragrafo>
          <ul className="mt-3 grid gap-3 sm:grid-cols-2 lg:grid-cols-3">{itens.map((it, k) => (
            <li key={k} className="rounded-xl border border-linha bg-white p-4"><p className="flex items-start gap-2 font-semibold text-marinho">
              <CheckCircle2 className="mt-0.5 h-5 w-5 shrink-0" style={{ color: cor }} aria-hidden />{it.titulo}</p>
              {it.texto && <p className="mt-1 whitespace-pre-line text-sm text-texto">{it.texto}</p>}</li>))}</ul>
        </section>);
    case 'numeros':
      return (
        <section><Titulo>{b.titulo}</Titulo>
          <dl className="grid grid-cols-2 gap-3 sm:grid-cols-4">{itens.map((it, k) => (
            <div key={k} className="flex flex-col-reverse rounded-xl border border-linha bg-white p-4 text-center"><dt className="text-sm text-texto">{it.texto}</dt>
              <dd className="text-3xl font-bold text-marinho">{it.titulo}</dd></div>))}</dl>
        </section>);
    case 'cursos':
      return (
        <section><Titulo>{b.titulo}</Titulo><Paragrafo>{b.texto}</Paragrafo>
          <ul className="mt-3 grid gap-3 sm:grid-cols-2">{itens.map((it, k) => (
            <li key={k} className="rounded-xl border-l-4 bg-white p-4 shadow-cartao" style={{ borderColor: cor }}>
              <p className="font-semibold text-marinho">{it.titulo}</p>{it.texto && <p className="mt-1 whitespace-pre-line text-sm text-texto">{it.texto}</p>}</li>))}</ul>
        </section>);
    case 'depoimentos':
      return (
        <section><Titulo>{b.titulo}</Titulo>
          <ul className="grid gap-3 sm:grid-cols-2">{itens.map((it, k) => (
            <li key={k} className="rounded-xl bg-white p-4 shadow-cartao"><Quote className="h-5 w-5" style={{ color: cor }} aria-hidden />
              <blockquote className="mt-1 whitespace-pre-line text-texto">{it.texto}</blockquote>
              {it.titulo && <p className="mt-2 text-sm font-semibold text-marinho">{it.titulo}</p>}</li>))}</ul>
        </section>);
    case 'faq':
      return (
        <section><Titulo>{b.titulo ?? 'Perguntas frequentes'}</Titulo>
          <div className="space-y-2">{itens.map((it, k) => (
            <details key={k} className="rounded-xl border border-linha bg-white p-4"><summary className="cursor-pointer font-semibold text-marinho">{it.titulo}</summary>
              <p className="mt-2 whitespace-pre-line text-texto">{it.texto}</p></details>))}</div>
        </section>);
    case 'chamada':
      return (
        <section className="rounded-2xl p-6 text-center sm:p-10" style={{ background: cor, color: tx }}>
          {b.titulo && <h2 className="text-2xl font-bold">{b.titulo}</h2>}
          {b.texto && <p className="mx-auto mt-2 max-w-2xl whitespace-pre-line opacity-95">{b.texto}</p>}
          {b.botao && <a href="#inscricao" className="mt-4 inline-block rounded-lg px-5 py-3 font-semibold" style={{ background: tx, color: cor }}>{b.botao}</a>}
        </section>);
    default:
      return <section><Titulo>{b.titulo}</Titulo><Paragrafo>{b.texto}</Paragrafo></section>;
  }
}
