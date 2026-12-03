import { Filter, Plus, Send, Trash2, Workflow } from 'lucide-react';
import { useState } from 'react';
import { useSessao } from '../components/Layout';
import { Aviso, Campo, Cartao, Chip, Estado, Mensagem, Titulo, Vazio } from '../components/ui';
import { api } from '../lib/api';
import { dataHora, rotulo } from '../lib/formato';
import { useAcao, useCarregar } from '../lib/hooks';
import type { ErroApi } from '../lib/supabase';
import type { Disparo, FiltroSegmento, Fluxo, PassoFluxo, PreviaSegmento, Segmentos } from '../lib/tipos';

const ETAPAS = ['novo', 'contato', 'inscrito', 'pre_matricula', 'matricula_comercial', 'confirmado', 'perdido', 'cancelado'];
const FAIXAS = ['quente', 'morno', 'frio'];
const VARIAVEIS = 'Variáveis: {{nome}}, {{curso}}, {{instituicao}}. Inclua {{descadastro}} (link de saída) em toda mensagem de marketing.';
const resumo = (r: Record<string, number> | null) => (r ? Object.entries(r).map(([k, v]) => `${v} ${rotulo(k).toLowerCase()}`).join(' · ') : '—');

// Segmentos, disparos e fluxos de nutrição: substituem a segmentação, o e-mail marketing e a automação do RD Station.
export function Nutricao() {
  const { ies } = useSessao();
  const [aba, setAba] = useState<'segmentos' | 'disparos' | 'fluxos'>('segmentos');
  const [recarga, setRecarga] = useState(0);
  const seg = useCarregar(() => api.segmentos(ies!), [ies, recarga]);
  const acao = useAcao();
  const fazer = (fn: () => Promise<string>) => acao.executar(async () => { const t = await fn(); setRecarga((n) => n + 1); return t; });
  return (
    <>
      <Titulo titulo="Segmentos, disparos e fluxos" subtitulo="Públicos por filtro, envios únicos e sequências de nutrição. Respeitam consentimento, descadastro e a janela de envio." />
      {(seg.erro as ErroApi | null)?.codigo === 'PGRST202' ? <Vazio texto="Disponível após a migração 38 do banco." /> : <Estado carregando={seg.carregando && !seg.dados} erro={seg.erro} />}
      <Mensagem m={acao.mensagem} />
      {seg.dados && (<>
        <div className="mb-4 flex flex-wrap gap-2" role="tablist">{([['segmentos', 'Segmentos'], ['disparos', 'Disparos'], ['fluxos', 'Fluxos de nutrição']] as const).map(([k, t]) => (
          <button key={k} role="tab" aria-selected={aba === k} className={`btn btn-peq ${aba === k ? '' : 'btn-sec'}`} onClick={() => setAba(k)}>{t}</button>))}</div>
        {aba === 'segmentos' && <SegmentosAba d={seg.dados} fazer={fazer} enviando={acao.enviando} />}
        {aba === 'disparos' && <DisparosAba d={seg.dados} fazer={fazer} enviando={acao.enviando} recarga={recarga} />}
        {aba === 'fluxos' && <FluxosAba d={seg.dados} fazer={fazer} enviando={acao.enviando} recarga={recarga} />}
      </>)}
    </>
  );
}
type Fazer = (fn: () => Promise<string>) => Promise<void>;

function Multi({ rotulo: r, opcoes, valor, mudar }: { rotulo: string; opcoes: { v: string; t: string }[]; valor: string[] | undefined; mudar: (v: string[] | undefined) => void }) {
  const sel = valor ?? [];
  return (
    <fieldset className="rounded-lg border border-linha p-2"><legend className="px-1 text-xs font-semibold text-suave">{r}</legend>
      <div className="flex max-h-32 flex-wrap gap-x-3 gap-y-1 overflow-y-auto text-sm">{opcoes.map((o) => (
        <label key={o.v} className="flex items-center gap-1"><input type="checkbox" checked={sel.includes(o.v)}
          onChange={(e) => { const n = e.target.checked ? [...sel, o.v] : sel.filter((x) => x !== o.v); mudar(n.length ? n : undefined); }} />{o.t}</label>))}
        {!opcoes.length && <span className="nota">sem opções</span>}</div>
    </fieldset>
  );
}

function SegmentosAba({ d, fazer, enviando }: { d: Segmentos; fazer: Fazer; enviando: boolean }) {
  const { ies } = useSessao();
  const [id, setId] = useState<number | undefined>();
  const [nome, setNome] = useState('');
  const [f, setF] = useState<FiltroSegmento>({});
  const [previa, setPrevia] = useState<PreviaSegmento | null>(null);
  const acao = useAcao();
  const set = <K extends keyof FiltroSegmento>(k: K, v: FiltroSegmento[K]) => { setPrevia(null); setF((x) => { const n = { ...x }; if (v === undefined || v === '' as unknown) delete n[k]; else n[k] = v; return n; }); };
  return (
    <div className="grid gap-4 xl:grid-cols-[minmax(0,1.3fr)_minmax(0,1fr)]">
      <Cartao titulo={id ? 'Editar segmento' : 'Novo segmento'} icone={Filter}>
        <Mensagem m={acao.mensagem} />
        <div className="grid gap-2">
          <Campo rotulo="Nome"><input className="campo" maxLength={80} value={nome} onChange={(e) => setNome(e.target.value)} placeholder="Ex.: Direito noturno, leads de anúncio sem resposta" /></Campo>
          <Multi rotulo="Cursos" opcoes={d.cursos.map((c) => ({ v: String(c.id), t: `${c.nome} · ${rotulo(c.turno)}` }))} valor={f.cursos?.map(String)} mudar={(v) => set('cursos', v?.map(Number))} />
          <Multi rotulo="Etapas" opcoes={ETAPAS.map((e) => ({ v: e, t: rotulo(e) }))} valor={f.etapas} mudar={(v) => set('etapas', v)} />
          <div className="grid gap-2 sm:grid-cols-2">
            <Multi rotulo="Coortes" opcoes={d.coortes.map((c) => ({ v: c, t: c }))} valor={f.coortes} mudar={(v) => set('coortes', v)} />
            <Multi rotulo="Faixa de pontuação" opcoes={FAIXAS.map((x) => ({ v: x, t: x }))} valor={f.faixas} mudar={(v) => set('faixas', v)} />
          </div>
          <Multi rotulo="Origem (canal)" opcoes={d.canais.map((c) => ({ v: c, t: c === 'sem_origem' ? 'sem origem' : c }))} valor={f.canais} mudar={(v) => set('canais', v)} />
          <Multi rotulo="Campanhas" opcoes={d.campanhas.map((c) => ({ v: String(c.id), t: `${c.nome} (${c.codigo})` }))} valor={f.campanhas?.map(String)} mudar={(v) => set('campanhas', v?.map(Number))} />
          <div className="grid gap-2 sm:grid-cols-3">
            <Campo rotulo="Sem interação há (dias)"><input className="campo" type="number" min={1} max={3650} value={f.sem_interacao_dias ?? ''} onChange={(e) => set('sem_interacao_dias', e.target.value ? Number(e.target.value) : undefined)} /></Campo>
            <Campo rotulo="Entrou desde"><input className="campo" type="date" value={f.criado_desde ?? ''} onChange={(e) => set('criado_desde', e.target.value || undefined)} /></Campo>
            <Campo rotulo="Entrou até"><input className="campo" type="date" value={f.criado_ate ?? ''} onChange={(e) => set('criado_ate', e.target.value || undefined)} /></Campo>
          </div>
          <div className="flex flex-wrap gap-2">
            <button className="btn btn-sec btn-peq" disabled={acao.enviando} onClick={() => void acao.executar(async () => { setPrevia(await api.previaSegmento(ies!, f)); return 'Prévia calculada.'; })}>Ver prévia</button>
            <button className="btn btn-peq" disabled={enviando || nome.trim().length < 3} onClick={() => void fazer(async () => { const x = await api.salvarSegmento(ies!, nome, f, id); setId(x.id); return 'Segmento salvo.'; })}>Salvar segmento</button>
            {id && <button className="btn btn-fantasma btn-peq" onClick={() => { setId(undefined); setNome(''); setF({}); setPrevia(null); }}>Novo</button>}
          </div>
          {previa && (
            <div className="rounded-lg bg-fundo p-3 text-sm" role="status">
              <p><strong>{previa.total}</strong> pessoa(s) · aptas por e-mail: <strong>{previa.aptos_email}</strong> · por WhatsApp: <strong>{previa.aptos_whatsapp}</strong></p>
              {previa.amostra.length > 0 && <p className="nota mt-1">Amostra: {previa.amostra.join('; ')}</p>}
              <p className="nota mt-1">Aptas = com contato, sem descadastro e com base legal que permite o contato.</p>
            </div>)}
        </div>
      </Cartao>
      <Cartao titulo="Segmentos salvos">
        {!d.segmentos.length ? <Vazio texto="Nenhum segmento." /> : (
          <ul className="space-y-2 text-sm">{d.segmentos.map((s) => (
            <li key={s.id} className="flex items-center justify-between gap-2 rounded-lg border border-linha p-2">
              <span>{s.nome}<span className="nota block">{s.total} pessoa(s) hoje · {Object.keys(s.filtro).map((k) => rotulo(k)).join(', ') || 'todos'}</span></span>
              <button className="btn btn-sec btn-peq" onClick={() => { setId(s.id); setNome(s.nome); setF(s.filtro); setPrevia(null); }}>Editar</button></li>))}</ul>)}
      </Cartao>
    </div>
  );
}

function DisparosAba({ d, fazer, enviando, recarga }: { d: Segmentos; fazer: Fazer; enviando: boolean; recarga: number }) {
  const { ies, tem } = useSessao();
  const r = useCarregar(() => api.disparos(ies!), [ies, recarga]);
  const vazio = { nome: '', segmento_id: String(d.segmentos[0]?.id ?? ''), canal: 'email', assunto: '', corpo: '' };
  const [f, setF] = useState(vazio);
  const [id, setId] = useState<number | undefined>();
  const [quando, setQuando] = useState<Record<number, string>>({});
  if (!d.segmentos.length) return <Vazio texto="Crie um segmento antes do disparo." />;
  return (
    <div className="grid gap-4 xl:grid-cols-2">
      <Cartao titulo={id ? 'Editar rascunho' : 'Novo disparo'} icone={Send}>
        <div className="grid gap-2">
          <Campo rotulo="Nome interno"><input className="campo" maxLength={100} value={f.nome} onChange={(e) => setF({ ...f, nome: e.target.value })} /></Campo>
          <div className="grid gap-2 sm:grid-cols-2">
            <Campo rotulo="Segmento"><select className="campo" value={f.segmento_id} onChange={(e) => setF({ ...f, segmento_id: e.target.value })}>{d.segmentos.map((s) => <option key={s.id} value={s.id}>{s.nome} ({s.total})</option>)}</select></Campo>
            <Campo rotulo="Canal"><select className="campo" value={f.canal} onChange={(e) => setF({ ...f, canal: e.target.value })}><option value="email">E-mail</option><option value="whatsapp">WhatsApp</option></select></Campo>
          </div>
          {f.canal === 'email' && <Campo rotulo="Assunto"><input className="campo" maxLength={150} value={f.assunto} onChange={(e) => setF({ ...f, assunto: e.target.value })} /></Campo>}
          <Campo rotulo="Mensagem"><textarea className="campo min-h-[8rem]" maxLength={4000} value={f.corpo} onChange={(e) => setF({ ...f, corpo: e.target.value })} /></Campo>
          <p className="nota">{VARIAVEIS}{f.canal === 'whatsapp' ? ' No WhatsApp Business, mensagem ativa fora da janela de 24 horas exige modelo aprovado pela Meta [não verificado: confirme com o provedor].' : ''}</p>
          {!/\{\{descadastro\}\}/.test(f.corpo) && f.corpo && <p className="text-xs text-alerta">Falta {'{{descadastro}}'}: inclua o link de saída.</p>}
          <div className="flex gap-2">
            <button className="btn btn-peq" disabled={enviando || f.nome.trim().length < 3 || f.corpo.trim().length < 10} onClick={() => void fazer(async () => {
              const x = await api.salvarDisparo(ies!, { ...f, segmento_id: Number(f.segmento_id) }, id); setId(x.id); return 'Rascunho salvo. O gestor aprova e agenda.'; })}>Salvar rascunho</button>
            {id && <button className="btn btn-fantasma btn-peq" onClick={() => { setId(undefined); setF(vazio); }}>Novo</button>}
          </div>
        </div>
      </Cartao>
      <Cartao titulo="Disparos">
        <Estado carregando={r.carregando && !r.dados} erro={r.erro} />
        {r.dados && !r.dados.length && <Vazio texto="Nenhum disparo." />}
        <ul className="space-y-2 text-sm">{(r.dados ?? []).map((x: Disparo) => (
          <li key={x.id} className="rounded-lg border border-linha p-3">
            <p className="flex flex-wrap items-center gap-2 font-medium">{x.nome}<Chip tipo={x.status === 'gerado' ? 'ok' : x.status === 'agendado' ? 'tec' : x.status === 'cancelado' ? undefined : 'pend'}>{x.status}</Chip>
              <span className="nota">{x.canal === 'email' ? 'e-mail' : 'WhatsApp'} · {x.segmento}</span></p>
            {x.agendado_para && <p className="nota">Agendado para {dataHora(x.agendado_para)}{x.aprovado_por ? ` · aprovado por ${x.aprovado_por}` : ''}</p>}
            {x.status === 'gerado' && <p className="nota">Gerado em {dataHora(x.gerado_em!)}: {resumo(x.resultado)}</p>}
            {(x.status === 'rascunho' || x.status === 'agendado') && (
              <div className="mt-2 flex flex-wrap items-end gap-2">
                {x.status === 'rascunho' && <button className="btn btn-sec btn-peq" onClick={() => { setId(x.id); setF({ nome: x.nome, segmento_id: String(x.segmento_id), canal: x.canal, assunto: x.assunto ?? '', corpo: x.corpo }); }}>Editar</button>}
                {tem('gestor') && <><input className="campo w-52" type="datetime-local" aria-label="Data e hora do disparo" value={quando[x.id] ?? ''} onChange={(e) => setQuando({ ...quando, [x.id]: e.target.value })} />
                  <button className="btn btn-peq" disabled={enviando} onClick={() => void fazer(async () => {
                    await api.agendarDisparo(x.id, quando[x.id] ? new Date(quando[x.id]!).toISOString() : new Date().toISOString());
                    return quando[x.id] ? 'Disparo agendado.' : 'Disparo aprovado para agora: as mensagens são geradas na próxima execução das automações.'; })}>Aprovar e agendar</button></>}
                <button className="btn btn-fantasma btn-peq" disabled={enviando} onClick={() => void fazer(async () => { await api.cancelarDisparo(x.id); return 'Disparo cancelado.'; })}>Cancelar</button>
              </div>)}
          </li>))}</ul>
        {!tem('gestor') && <p className="nota mt-2">Aprovar e agendar disparos é do gestor.</p>}
      </Cartao>
    </div>
  );
}

const passoVazio = (dia: number): PassoFluxo => ({ dia, canal: 'email', assunto: '', corpo: '' });
function FluxosAba({ d, fazer, enviando, recarga }: { d: Segmentos; fazer: Fazer; enviando: boolean; recarga: number }) {
  const { ies, tem } = useSessao();
  const r = useCarregar(() => api.fluxos(ies!), [ies, recarga]);
  const [id, setId] = useState<number | undefined>();
  const [nome, setNome] = useState(''); const [segmento, setSegmento] = useState(String(d.segmentos[0]?.id ?? ''));
  const [passos, setPassos] = useState<PassoFluxo[]>([passoVazio(0)]);
  const set = (i: number, x: Partial<PassoFluxo>) => setPassos(passos.map((p, k) => (k === i ? { ...p, ...x } : p)));
  if (!d.segmentos.length) return <Vazio texto="Crie um segmento antes do fluxo." />;
  return (
    <div className="grid gap-4 xl:grid-cols-2">
      <Cartao titulo={id ? 'Editar fluxo (desativado)' : 'Novo fluxo'} icone={Workflow}>
        <Aviso>Quem entra no segmento é inscrito no fluxo e recebe os passos no dia marcado. O fluxo para sozinho quando a pessoa responde, avança para a pré-matrícula, pede atendimento humano ou se descadastra.</Aviso>
        <div className="mt-2 grid gap-2">
          <div className="grid gap-2 sm:grid-cols-2">
            <Campo rotulo="Nome"><input className="campo" maxLength={100} value={nome} onChange={(e) => setNome(e.target.value)} /></Campo>
            <Campo rotulo="Segmento de entrada"><select className="campo" value={segmento} onChange={(e) => setSegmento(e.target.value)}>{d.segmentos.map((s) => <option key={s.id} value={s.id}>{s.nome}</option>)}</select></Campo>
          </div>
          <ol className="space-y-2">{passos.map((p, i) => (
            <li key={i} className="rounded-lg border border-linha p-2">
              <div className="grid gap-2 sm:grid-cols-[6rem_8rem_minmax(0,1fr)_auto]">
                <Campo rotulo="Dia"><input className="campo" type="number" min={0} max={365} value={p.dia} onChange={(e) => set(i, { dia: Number(e.target.value) })} /></Campo>
                <Campo rotulo="Canal"><select className="campo" value={p.canal} onChange={(e) => set(i, { canal: e.target.value as PassoFluxo['canal'] })}><option value="email">E-mail</option><option value="whatsapp">WhatsApp</option></select></Campo>
                <Campo rotulo="Assunto">{p.canal === 'email' ? <input className="campo" maxLength={150} value={p.assunto ?? ''} onChange={(e) => set(i, { assunto: e.target.value })} /> : <span className="nota block pt-2">—</span>}</Campo>
                <button className="btn btn-fantasma btn-peq self-end" aria-label={`Remover passo ${i + 1}`} disabled={passos.length === 1} onClick={() => setPassos(passos.filter((_, k) => k !== i))}><Trash2 className="h-3.5 w-3.5" aria-hidden /></button>
              </div>
              <textarea className="campo mt-1 min-h-[4rem]" maxLength={4000} aria-label={`Mensagem do passo ${i + 1}`} value={p.corpo} onChange={(e) => set(i, { corpo: e.target.value })} />
            </li>))}</ol>
          {passos.length < 12 && <button className="btn btn-fantasma btn-peq self-start" onClick={() => setPassos([...passos, passoVazio((passos.at(-1)?.dia ?? 0) + 2)])}><Plus className="h-3.5 w-3.5" aria-hidden />Passo</button>}
          <p className="nota">{VARIAVEIS}</p>
          <div className="flex gap-2">
            <button className="btn btn-peq" disabled={enviando || nome.trim().length < 3} onClick={() => void fazer(async () => {
              const x = await api.salvarFluxo(ies!, { nome, segmento_id: Number(segmento), passos }, id); setId(x.id); return 'Fluxo salvo. O gestor ativa.'; })}>Salvar fluxo</button>
            {id && <button className="btn btn-fantasma btn-peq" onClick={() => { setId(undefined); setNome(''); setPassos([passoVazio(0)]); }}>Novo</button>}
          </div>
        </div>
      </Cartao>
      <Cartao titulo="Fluxos">
        <Estado carregando={r.carregando && !r.dados} erro={r.erro} />
        {r.dados && !r.dados.length && <Vazio texto="Nenhum fluxo." />}
        <ul className="space-y-2 text-sm">{(r.dados ?? []).map((x: Fluxo) => (
          <li key={x.id} className="rounded-lg border border-linha p-3">
            <p className="flex flex-wrap items-center gap-2 font-medium">{x.nome}<Chip tipo={x.ativo ? 'ok' : undefined}>{x.ativo ? 'ativo' : 'desativado'}</Chip><span className="nota">{x.segmento} · {x.passos.length} passo(s): dias {x.passos.map((p) => p.dia).join(', ')}</span></p>
            <p className="nota">Inscrições: {resumo(x.inscricoes)} · Mensagens: {resumo(x.mensagens)}</p>
            <div className="mt-2 flex gap-2">
              {!x.ativo && <button className="btn btn-sec btn-peq" onClick={() => { setId(x.id); setNome(x.nome); setSegmento(String(x.segmento_id)); setPassos(x.passos); }}>Editar</button>}
              {tem('gestor') && <button className={`btn btn-peq ${x.ativo ? 'btn-sec' : ''}`} disabled={enviando} onClick={() => void fazer(async () => { await api.ativarFluxo(x.id, !x.ativo); return x.ativo ? 'Fluxo desativado; inscrições ativas interrompidas.' : 'Fluxo ativado.'; })}>{x.ativo ? 'Desativar' : 'Ativar'}</button>}
            </div>
          </li>))}</ul>
        {!tem('gestor') && <p className="nota mt-2">Ativar fluxos é do gestor.</p>}
      </Cartao>
    </div>
  );
}
