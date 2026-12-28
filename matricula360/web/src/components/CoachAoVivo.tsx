import { AlertTriangle, Clapperboard, Copy, Info, Lightbulb, Sparkles } from 'lucide-react';
import { useState } from 'react';
import { api } from '../lib/api';
import { CATEGORIAS_OBJECAO } from '../lib/crm';
import { rotulo } from '../lib/formato';
import type { ErroApi } from '../lib/supabase';
import type { Coach, CoachAlerta, CoachSugestao } from '../lib/tipos';
import { useSessao } from './Layout';
import { TextoScript } from './ScriptCartao';
import { Campo, Chip } from './ui';

type Fazer = (fn: () => Promise<string>) => Promise<void>;

// Mensagens fictícias para testar o coach no ambiente de demonstração.
export const EXEMPLOS_COACH = [
  'Achei muito caro, não esperava esse valor',
  'Vou pensar e te dou um retorno',
  'Trabalho de plantão 12x36, não sei se consigo',
  'Preciso ver com minha esposa',
  'Só consigo fazer com FIES ou Prouni',
  'Esse curso é reconhecido pelo MEC?',
  'Consegue 50% de desconto?',
  'Quero me matricular, como faço?',
  'Não quero mais, pare de mandar mensagem',
];

const COR_ALERTA: Record<CoachAlerta['nivel'], string> = {
  critico: 'border-red-300 bg-red-50 text-erro',
  atencao: 'border-amber-300 bg-amber-50 text-alerta',
  info: 'border-linha bg-tec-50 text-marinho',
};
// Vídeo que reforça a resposta, conforme a objeção identificada (o envio fica no painel de vídeos da ficha).
export function dicaVideo(r: Coach): string | null {
  if (r.alertas.some((a) => a.tipo === 'desistencia' || a.tipo === 'canal_descadastrado')) return null;
  const cats = r.categorias.slice(0, 2).map((c) => c.categoria);
  if (cats.some((c) => c === 'credibilidade' || c === 'concorrencia')) return 'Reforce com o vídeo institucional (painel “Vídeos para o candidato”, nesta ficha).';
  if (cats.some((c) => c === 'empregabilidade' || c === 'ead_qualidade' || c === 'outra')) return 'Reforce com o vídeo do curso ou o recado da coordenação (painel “Vídeos para o candidato”, nesta ficha).';
  return null;
}
const CONFIANCA: Record<CoachSugestao['confianca'], 'ok' | 'pend' | undefined> = { alta: 'ok', media: 'pend', baixa: undefined };

// Coach ao vivo (versão 1): o atendente cola a mensagem do candidato e recebe até 3 scripts da biblioteca, com o nome e o curso
// preenchidos, mais alertas de contexto. Regra fixa no banco, sem IA e sem envio externo; o texto da mensagem não é guardado.
export function CoachAoVivo({ op, fazer, enviando }: { op: number; fazer: Fazer; enviando: boolean }) {
  const { estrutura } = useSessao();
  const [msg, setMsg] = useState('');
  const [canal, setCanal] = useState('whatsapp');
  const [r, setR] = useState<Coach | null>(null);
  const [erro, setErro] = useState<string | null>(null);
  const [indisponivel, setIndisponivel] = useState(false);
  const [carregando, setCarregando] = useState(false);

  const analisar = async (categoria?: string, texto = msg) => {
    if (texto.trim().length < 2) return;
    setCarregando(true); setErro(null);
    try { setR(await api.coach(op, texto.trim(), canal, categoria)); }
    catch (e) {
      if ((e as ErroApi).codigo === 'PGRST202') setIndisponivel(true);
      else setErro((e as Error).message);
    } finally { setCarregando(false); }
  };
  if (indisponivel) return null;

  return (
    <section aria-label="Coach ao vivo" className="rounded-xl border border-tec-100 bg-tec-50/40 p-3">
      <h3 className="mb-1 flex items-center gap-1.5 font-semibold text-marinho"><Lightbulb className="h-4 w-4 text-tec" aria-hidden />Coach ao vivo</h3>
      <p className="nota mb-2">Cole a última mensagem do candidato. O sistema identifica a objeção e sugere o script da biblioteca. A mensagem não fica guardada.</p>
      <form className="space-y-2" onSubmit={(e) => { e.preventDefault(); void analisar(); }}>
        <Campo rotulo="Mensagem do candidato">
          <textarea className="campo min-h-[4.5rem]" maxLength={2000} value={msg} placeholder="Ex.: achei caro, vou pensar, preciso ver com minha mãe"
            onChange={(e) => setMsg(e.target.value)}
            onKeyDown={(e) => { if (e.key === 'Enter' && (e.ctrlKey || e.metaKey)) { e.preventDefault(); void analisar(); } }} />
        </Campo>
        <div className="flex flex-wrap items-end gap-2">
          <Campo rotulo="Canal"><select className="campo" value={canal} onChange={(e) => setCanal(e.target.value)}>
            {['whatsapp', 'telefone', 'presencial'].map((c) => <option key={c} value={c}>{rotulo(c)}</option>)}</select></Campo>
          <button className="btn btn-peq" disabled={carregando || msg.trim().length < 2}><Sparkles className="h-3.5 w-3.5" aria-hidden />{carregando ? 'Analisando…' : 'Sugerir resposta'}</button>
        </div>
      </form>
      {estrutura?.ies.demonstracao && (
        <div className="mt-2">
          <p className="text-xs text-suave">Exemplos fictícios para testar:</p>
          <div className="mt-1 flex flex-wrap gap-1">{EXEMPLOS_COACH.map((x) => (
            <button key={x} type="button" className="btn btn-fantasma btn-peq text-xs" onClick={() => { setMsg(x); void analisar(undefined, x); }}>“{x}”</button>))}</div>
        </div>)}
      {erro && <p role="alert" className="mt-2 text-sm text-erro">{erro}</p>}
      {r && <Resultado r={r} fazer={fazer} enviando={enviando} manual={(c) => void analisar(c)} />}
    </section>
  );
}

function Resultado({ r, fazer, enviando, manual }: { r: Coach; fazer: Fazer; enviando: boolean; manual: (categoria: string) => void }) {
  const ctx = r.contexto;
  return (
    <div className="mt-3 space-y-2" aria-live="polite">
      {r.alertas.map((a, i) => (
        <p key={i} role={a.nivel === 'critico' ? 'alert' : undefined} className={`flex items-start gap-2 rounded-lg border px-3 py-2 text-sm ${COR_ALERTA[a.nivel]}`}>
          <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0" aria-hidden />
          <span>{a.mensagem}{a.proxima_acao && a.proxima_acao.tipo !== 'nenhuma' && <span className="block text-xs">Próxima ação: {rotulo(a.proxima_acao.tipo)}{a.proxima_acao.motivo ? ` — ${a.proxima_acao.motivo}` : ''}</span>}</span>
        </p>))}
      {r.categorias.length > 0 && (
        <p className="flex flex-wrap items-center gap-1 text-xs text-suave">Identificado:
          {r.categorias.slice(0, 4).map((c) => <Chip key={c.categoria} tipo="tec">{rotulo(c.categoria)}</Chip>)}</p>)}
      {dicaVideo(r) && <p className="flex items-start gap-2 rounded-lg border border-linha bg-white px-3 py-2 text-sm"><Clapperboard className="mt-0.5 h-4 w-4 shrink-0 text-tec" aria-hidden />{dicaVideo(r)}</p>}
      {r.sugestoes.map((s, i) => <CartaoSugestao key={s.script_id} s={s} aberto={i === 0} sugestao={r.sugestao_id} fazer={fazer} enviando={enviando} />)}
      {r.sem_correspondencia && (
        <div className="rounded-lg border border-linha bg-white p-3 text-sm">
          <p className="mb-1.5">Nenhum script reconhecido para esta mensagem. Escolha a objeção:</p>
          <div className="flex flex-wrap gap-1">{(r.categorias_disponiveis ?? CATEGORIAS_OBJECAO).map((c) => (
            <button key={c} type="button" className="btn btn-sec btn-peq" onClick={() => manual(c)}>{rotulo(c)}</button>))}</div>
        </div>)}
      <div className="rounded-lg bg-white p-2.5 text-xs text-suave">
        <p><strong className="text-marinho">Contexto:</strong> etapa {rotulo(ctx.etapa)} · {ctx.curso} · limite de desconto {ctx.desconto_max_pct}%
          {ctx.objecoes_abertas.length > 0 && <> · objeções abertas: {ctx.objecoes_abertas.map((o) => rotulo(o)).join(', ')}</>}
          {ctx.documentos && ctx.documentos.obrigatorios > 0 && <> · documentos {ctx.documentos.enviados}/{ctx.documentos.obrigatorios}</>}</p>
        {ctx.bolsas.length > 0 && <p>Bolsas e financiamentos vigentes: {ctx.bolsas.map((b) => `${b.nome} (até ${b.percentual_max}%)`).join('; ')}</p>}
        <p className="mt-1">{r.regra}</p>
        <p className="mt-1 flex items-center gap-1"><Info className="h-3 w-3" aria-hidden />Versão 2 com IA: desativada. {r.ia.motivo}</p>
      </div>
    </div>
  );
}

function CartaoSugestao({ s, aberto: abertoInicial, sugestao, fazer, enviando }: { s: CoachSugestao; aberto: boolean; sugestao: number; fazer: Fazer; enviando: boolean }) {
  const [aberto, setAberto] = useState(abertoInicial);
  return (
    <article className="rounded-xl border border-linha bg-white p-3 text-sm">
      <header className="flex flex-wrap items-start justify-between gap-2">
        <div>
          <p className="font-semibold text-marinho">{s.titulo}</p>
          <p className="mt-0.5 flex flex-wrap gap-1 text-xs"><Chip tipo="tec">{rotulo(s.categoria)}</Chip>
            <Chip tipo={CONFIANCA[s.confianca]}>confiança {s.confianca === 'media' ? 'média' : s.confianca}</Chip>
            {s.aprovado ? <Chip tipo="ok">aprovado</Chip> : <Chip tipo="pend">aguardando aprovação do gestor</Chip>}</p>
          {s.motivos.length > 0 && <p className="mt-0.5 text-xs text-suave">{s.motivos.join(' · ')}</p>}
        </div>
        <button type="button" className="btn btn-fantasma btn-peq" aria-expanded={aberto} onClick={() => setAberto(!aberto)}>{aberto ? 'Recolher' : 'Ver script'}</button>
      </header>
      {aberto && (
        <div className="mt-2 space-y-2">
          {s.objetivo && <p><strong>Objetivo:</strong> {s.objetivo}</p>}
          {s.acolhimento && <div><p className="text-xs font-semibold uppercase tracking-wide text-suave">1. Acolher</p><TextoScript texto={s.acolhimento} /></div>}
          {s.perguntas.length > 0 && <div><p className="text-xs font-semibold uppercase tracking-wide text-suave">2. Investigar (uma pergunta por vez)</p>
            <ul className="ml-4 list-disc">{s.perguntas.map((q, i) => <li key={i}><TextoScript texto={q} /></li>)}</ul></div>}
          <div><p className="text-xs font-semibold uppercase tracking-wide text-suave">3. Responder</p><TextoScript texto={s.resposta} /></div>
          {s.evidencias && <p><strong>Mostrar:</strong> {s.evidencias}</p>}
          {s.avanco && <div><p className="text-xs font-semibold uppercase tracking-wide text-suave">4. Avançar</p><TextoScript texto={s.avanco} /></div>}
          {s.evitar && <p className="rounded-lg bg-red-50 p-2 text-erro"><strong>Não dizer:</strong> {s.evitar}</p>}
          <button type="button" className="btn btn-sec btn-peq" disabled={enviando} onClick={() => void fazer(async () => {
            const x = await api.coachUsar(sugestao, s.script_id);
            try { await navigator.clipboard?.writeText(x.texto); } catch { /* sem área de transferência */ }
            return 'Texto copiado com o nome do candidato. Complete os [colchetes] com a ficha e, depois, marque a objeção como superada ou não.';
          })}><Copy className="h-3.5 w-3.5" aria-hidden />Usar e copiar</button>
        </div>)}
    </article>
  );
}
