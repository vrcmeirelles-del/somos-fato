import { CheckCircle2, ChevronDown, ChevronUp } from 'lucide-react';
import { useState, type ReactNode } from 'react';
import { rotulo } from '../lib/formato';
import type { ScriptVenda } from '../lib/tipos';
import { Chip } from './ui';

export const superacao = (s: ScriptVenda) => {
  const fechados = s.superadas + s.nao_superadas;
  return fechados ? `${Math.round((100 * s.superadas) / fechados)}% superadas (${fechados})` : s.usos ? `${s.usos} uso(s), sem resultado ainda` : 'sem uso ainda';
};

// Destaca [dados da ficha] e {{variáveis}} no texto do script, para o atendente saber o que completar.
export function TextoScript({ texto }: { texto: string }) {
  const partes = texto.split(/(\[[^\]]+\]|\{\{[a-z_]+\}\})/g);
  return <p className="whitespace-pre-line">{partes.map((p, i) => p.startsWith('[')
    ? <mark key={i} className="rounded bg-faixa px-0.5 text-texto" title="Complete com a ficha oficial do curso">{p}</mark>
    : p.startsWith('{{') ? <span key={i} className="font-semibold text-tec">{p}</span> : p)}</p>;
}

// Cartão de um script: frases do candidato, objetivo, acolhimento, perguntas, resposta, evidências, avanço e o que evitar.
export function ScriptCartao({ s, acoes, abertoInicial = false }: { s: ScriptVenda; acoes?: ReactNode; abertoInicial?: boolean }) {
  const [aberto, setAberto] = useState(abertoInicial);
  return (
    <article className="rounded-xl border border-linha bg-white p-4">
      <header className="flex flex-wrap items-start justify-between gap-2">
        <div>
          <p className="font-semibold text-marinho">{s.titulo}</p>
          <p className="mt-0.5 flex flex-wrap gap-1 text-xs"><Chip tipo="tec">{rotulo(s.categoria)}</Chip>
            {s.aprovado ? <Chip tipo="ok"><CheckCircle2 className="h-3 w-3" aria-hidden />aprovado</Chip> : <Chip tipo="pend">aguardando aprovação</Chip>}
            {!s.produtos.includes('todos') && s.produtos.map((p) => <Chip key={p}>{rotulo(p)}</Chip>)}
            {!s.ativo && <Chip>inativo</Chip>}<span className="nota">{superacao(s)}</span></p>
        </div>
        <button className="btn btn-fantasma btn-peq" aria-expanded={aberto} onClick={() => setAberto(!aberto)}>
          {aberto ? <ChevronUp className="h-3.5 w-3.5" aria-hidden /> : <ChevronDown className="h-3.5 w-3.5" aria-hidden />}{aberto ? 'Recolher' : 'Ver script'}</button>
      </header>
      {s.gatilhos.length > 0 && <p className="mt-1 text-xs text-suave">Quando o candidato diz: {s.gatilhos.map((g) => `“${g}”`).join(', ')}</p>}
      {aberto && (
        <div className="mt-3 space-y-3 text-sm">
          {s.objetivo && <p><strong>Objetivo:</strong> {s.objetivo}</p>}
          {s.acolhimento && <div><p className="text-xs font-semibold uppercase tracking-wide text-suave">1. Acolher</p><TextoScript texto={s.acolhimento} /></div>}
          {s.perguntas.length > 0 && <div><p className="text-xs font-semibold uppercase tracking-wide text-suave">2. Investigar (uma pergunta por vez)</p>
            <ul className="ml-4 list-disc">{s.perguntas.map((q, i) => <li key={i}><TextoScript texto={q} /></li>)}</ul></div>}
          <div><p className="text-xs font-semibold uppercase tracking-wide text-suave">3. Responder</p><TextoScript texto={s.resposta} /></div>
          {s.evidencias && <p><strong>Mostrar:</strong> {s.evidencias}</p>}
          {s.avanco && <div><p className="text-xs font-semibold uppercase tracking-wide text-suave">4. Avançar</p><TextoScript texto={s.avanco} /></div>}
          {s.evitar && <p className="rounded-lg bg-red-50 p-2 text-erro"><strong>Não dizer:</strong> {s.evitar}</p>}
          {s.referencia && <p className="nota">Base: {s.referencia} · versão {s.versao}{s.aprovado_por ? ` · aprovado por ${s.aprovado_por}` : ''}</p>}
          {acoes}
        </div>)}
    </article>
  );
}
