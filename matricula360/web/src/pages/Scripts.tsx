import { CheckCircle2, MessageSquareQuote, Plus, Search } from 'lucide-react';
import { useMemo, useState } from 'react';
import { useSessao } from '../components/Layout';
import { CoachResumoCartao } from '../components/CoachResumo';
import { ScriptCartao } from '../components/ScriptCartao';
import { Aviso, Campo, Cartao, Estado, Kpi, Mensagem, Titulo, Vazio } from '../components/ui';
import { api } from '../lib/api';
import { CATEGORIAS_OBJECAO } from '../lib/crm';
import { rotulo } from '../lib/formato';
import { useAcao, useCarregar } from '../lib/hooks';
import type { ErroApi } from '../lib/supabase';
import type { ScriptVenda } from '../lib/tipos';

const PRODUTOS = ['todos', 'graduacao_presencial', 'graduacao_ead', 'semipresencial', 'pos'];
const CANAIS = ['whatsapp', 'telefone', 'presencial'];
const semAcento = (s: string) => s.normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase();

// Biblioteca de scripts de objeção: a equipe consulta e usa; gestor e coordenação editam; o gestor aprova (o agente só usa aprovados).
export function Scripts() {
  const { ies, tem } = useSessao();
  const [recarga, setRecarga] = useState(0);
  const r = useCarregar(() => api.scripts(ies!), [ies, recarga]);
  const acao = useAcao();
  const fazer = (fn: () => Promise<string>) => acao.executar(async () => { const t = await fn(); setRecarga((n) => n + 1); return t; });
  const [cat, setCat] = useState(''); const [prod, setProd] = useState(''); const [busca, setBusca] = useState('');
  const [editando, setEditando] = useState<ScriptVenda | 'novo' | null>(null);
  const d = r.dados;
  const lista = useMemo(() => (d?.scripts ?? []).filter((s) => (!cat || s.categoria === cat) && (!prod || s.produtos.includes(prod) || s.produtos.includes('todos'))
    && (!busca.trim() || semAcento([s.titulo, s.resposta, ...s.gatilhos].join(' ')).includes(semAcento(busca.trim())))), [d, cat, prod, busca]);
  const pendentes = (d?.scripts ?? []).filter((s) => s.ativo && !s.aprovado).length;
  const usos = (d?.scripts ?? []).reduce((a, s) => a + s.usos, 0);
  const fech = (d?.scripts ?? []).reduce((a, s) => a + s.superadas + s.nao_superadas, 0);
  const sup = (d?.scripts ?? []).reduce((a, s) => a + s.superadas, 0);
  return (
    <>
      <Titulo titulo="Scripts de objeção" subtitulo="Respostas prontas para as objeções de matrícula, com base no Playbook. Use na ficha do candidato: o uso entra na taxa de superação." />
      {(r.erro as ErroApi | null)?.codigo === 'PGRST202' ? <Vazio texto="Disponível após a migração 40 do banco." /> : <Estado carregando={r.carregando && !d} erro={r.erro} />}
      <Mensagem m={acao.mensagem} />
      {d && !editando && (
        <div className="space-y-4">
          <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
            <Kpi rotulo="Scripts ativos" valor={String(d.scripts.filter((s) => s.ativo).length)} icone={MessageSquareQuote} />
            <Kpi rotulo="Aguardando aprovação" valor={String(pendentes)} detalhe="O agente de IA só usa scripts aprovados" />
            <Kpi rotulo="Usos registrados" valor={String(usos)} />
            <Kpi rotulo="Objeções superadas com script" valor={fech ? `${Math.round((100 * sup) / fech)}%` : '—'} detalhe={fech ? `${sup} de ${fech} com resultado` : 'sem resultados ainda'} destaque />
          </div>
          {d.pode_gerir && <CoachResumoCartao fazer={fazer} enviando={acao.enviando} />}
          {d.pode_gerir && (
            <div className="flex flex-wrap gap-2">
              <button className="btn btn-peq" onClick={() => setEditando('novo')}><Plus className="h-3.5 w-3.5" aria-hidden />Novo script</button>
              {tem('gestor') && pendentes > 0 && <button className="btn btn-sec btn-peq" disabled={acao.enviando}
                onClick={() => { if (window.confirm(`Aprovar ${pendentes} script(s)? Depois de aprovados, o agente de IA pode usá-los.`)) void fazer(async () => `${(await api.aprovarScripts(ies!)).atualizados} script(s) aprovado(s).`); }}>
                <CheckCircle2 className="h-3.5 w-3.5" aria-hidden />Aprovar todos os pendentes</button>}
            </div>)}
          <Cartao>
            <div className="flex flex-wrap items-end gap-2">
              <Campo rotulo="Buscar (frase do candidato ou palavra)" className="grow"><span className="relative block"><Search className="pointer-events-none absolute left-2.5 top-3 h-4 w-4 text-suave" aria-hidden />
                <input className="campo pl-8" value={busca} placeholder="Ex.: vou pensar, caro, FIES, EaD" onChange={(e) => setBusca(e.target.value)} /></span></Campo>
              <Campo rotulo="Produto"><select className="campo" value={prod} onChange={(e) => setProd(e.target.value)}><option value="">Todos</option>{PRODUTOS.slice(1).map((p) => <option key={p} value={p}>{rotulo(p)}</option>)}</select></Campo>
            </div>
            <div className="mt-3 flex flex-wrap gap-1.5" role="group" aria-label="Categoria da objeção">
              <button className={`btn btn-peq ${cat ? 'btn-sec' : ''}`} aria-pressed={!cat} onClick={() => setCat('')}>Todas</button>
              {CATEGORIAS_OBJECAO.map((c) => { const n = d.scripts.filter((s) => s.categoria === c).length; return n ? (
                <button key={c} className={`btn btn-peq ${cat === c ? '' : 'btn-sec'}`} aria-pressed={cat === c} onClick={() => setCat(c)}>{rotulo(c)} ({n})</button>) : null; })}
            </div>
          </Cartao>
          <Aviso>Os trechos entre [colchetes] devem ser completados com a ficha oficial do curso. Nunca prometa condição, prazo ou resultado que não esteja aprovado (Playbook §1, §11 e §41).</Aviso>
          {!lista.length ? <Vazio texto="Nenhum script encontrado." /> : (
            <div className="grid gap-3 xl:grid-cols-2">{lista.map((s) => (
              <ScriptCartao key={s.id} s={s} acoes={d.pode_gerir ? (
                <div className="flex flex-wrap gap-2">
                  <button className="btn btn-sec btn-peq" onClick={() => setEditando(s)}>Editar</button>
                  {tem('gestor') && <button className="btn btn-fantasma btn-peq" disabled={acao.enviando}
                    onClick={() => void fazer(async () => { await api.aprovarScripts(ies!, [s.id], !s.aprovado); return s.aprovado ? 'Aprovação retirada.' : 'Script aprovado.'; })}>{s.aprovado ? 'Retirar aprovação' : 'Aprovar'}</button>}
                </div>) : undefined} />))}</div>)}
        </div>)}
      {d && editando && <Editor s={editando === 'novo' ? null : editando} fechar={(msg) => { setEditando(null); if (msg) void fazer(async () => msg); }} />}
    </>
  );
}

const linhas = (t: string) => t.split('\n').map((x) => x.trim()).filter(Boolean);
function Editor({ s, fechar }: { s: ScriptVenda | null; fechar: (msg?: string) => void }) {
  const { ies } = useSessao();
  const acao = useAcao();
  const [f, setF] = useState({ titulo: s?.titulo ?? '', categoria: s?.categoria ?? 'preco', gatilhos: (s?.gatilhos ?? []).join('\n'), produtos: s?.produtos ?? ['todos'],
    canais: s?.canais ?? CANAIS, objetivo: s?.objetivo ?? '', acolhimento: s?.acolhimento ?? '', perguntas: (s?.perguntas ?? []).join('\n'), resposta: s?.resposta ?? '',
    evidencias: s?.evidencias ?? '', avanco: s?.avanco ?? '', evitar: s?.evitar ?? '', referencia: s?.referencia ?? '', ativo: s?.ativo ?? true });
  const set = (k: keyof typeof f, v: unknown) => setF((x) => ({ ...x, [k]: v }));
  const marca = (k: 'produtos' | 'canais', v: string, on: boolean) => set(k, on ? [...f[k], v] : f[k].filter((x) => x !== v));
  const area = (k: keyof typeof f, r: string, max: number, dica?: string, alto = '4.5rem') => (
    <Campo rotulo={r}><textarea className="campo" style={{ minHeight: alto }} maxLength={max} placeholder={dica} value={String(f[k])} onChange={(e) => set(k, e.target.value)} /></Campo>);
  return (
    <Cartao titulo={s ? `Editar: ${s.titulo}` : 'Novo script'} icone={MessageSquareQuote}>
      <Mensagem m={acao.mensagem} />
      {s?.aprovado && <Aviso>Ao salvar, o script vira a versão {s.versao + 1} e precisa de nova aprovação do gestor para o agente voltar a usá-lo.</Aviso>}
      <div className="mt-2 grid gap-3 lg:grid-cols-2">
        <Campo rotulo="Título (a objeção, como o candidato fala)"><input className="campo" maxLength={120} value={f.titulo} onChange={(e) => set('titulo', e.target.value)} /></Campo>
        <Campo rotulo="Categoria"><select className="campo" value={f.categoria} onChange={(e) => set('categoria', e.target.value)}>{CATEGORIAS_OBJECAO.map((c) => <option key={c} value={c}>{rotulo(c)}</option>)}</select></Campo>
        {area('gatilhos', 'Frases do candidato (uma por linha)', 1500, 'está caro\nachei caro')}
        {area('objetivo', 'Objetivo do script', 300)}
        <fieldset className="flex flex-wrap gap-3 text-sm"><legend className="text-xs font-semibold text-suave">Produtos</legend>{PRODUTOS.map((p) => (
          <label key={p} className="flex items-center gap-1"><input type="checkbox" checked={f.produtos.includes(p)} onChange={(e) => marca('produtos', p, e.target.checked)} />{rotulo(p)}</label>))}</fieldset>
        <fieldset className="flex flex-wrap gap-3 text-sm"><legend className="text-xs font-semibold text-suave">Canais</legend>{CANAIS.map((c) => (
          <label key={c} className="flex items-center gap-1"><input type="checkbox" checked={f.canais.includes(c)} onChange={(e) => marca('canais', c, e.target.checked)} />{rotulo(c)}</label>))}</fieldset>
        {area('acolhimento', '1. Acolher', 600)}
        {area('perguntas', '2. Perguntas de investigação (uma por linha)', 2400)}
        <div className="lg:col-span-2">{area('resposta', '3. Resposta (use {{nome}}, {{curso}}, {{instituicao}} e [dados da ficha])', 3000, undefined, '8rem')}</div>
        {area('evidencias', 'O que mostrar (evidências)', 800)}
        {area('avanco', '4. Pergunta de avanço', 400)}
        {area('evitar', 'O que não dizer', 800)}
        <Campo rotulo="Base (ex.: Playbook §11)"><input className="campo" maxLength={120} value={f.referencia} onChange={(e) => set('referencia', e.target.value)} /></Campo>
        {s && <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={f.ativo} onChange={(e) => set('ativo', e.target.checked)} />Ativo</label>}
      </div>
      <div className="mt-3 flex gap-2">
        <button className="btn" disabled={acao.enviando || f.titulo.trim().length < 3 || f.resposta.trim().length < 20} onClick={() => void acao.executar(async () => {
          await api.salvarScript(ies!, { ...f, gatilhos: linhas(f.gatilhos), perguntas: linhas(f.perguntas) }, s?.id);
          fechar(s ? 'Script salvo (aguardando aprovação).' : 'Script criado (aguardando aprovação).'); return 'Salvo.'; })}>Salvar</button>
        <button className="btn btn-sec" onClick={() => fechar()}>Cancelar</button>
      </div>
    </Cartao>
  );
}
