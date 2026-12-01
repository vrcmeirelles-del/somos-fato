import { ArrowDown, ArrowUp, Copy, ExternalLink, LayoutTemplate, Plus, Trash2 } from 'lucide-react';
import { useState } from 'react';
import { BlocosPagina } from '../components/BlocosPagina';
import { useSessao } from '../components/Layout';
import { Aviso, Campo, Cartao, Chip, Estado, Mensagem, Titulo, Vazio } from '../components/ui';
import { api } from '../lib/api';
import { contraste } from '../lib/cores';
import { dataHora } from '../lib/formato';
import { useAcao, useCarregar } from '../lib/hooks';
import { linkComUtm } from '../lib/origem';
import type { ErroApi } from '../lib/supabase';
import type { Bloco, PaginaCaptacao, Paginas, TipoBloco } from '../lib/tipos';

export const TIPOS_BLOCO: { tipo: TipoBloco; nome: string; itens?: { titulo: string; texto: string } ; botao?: boolean }[] = [
  { tipo: 'destaque', nome: 'Destaque com formulário', botao: true },
  { tipo: 'beneficios', nome: 'Benefícios', itens: { titulo: 'Benefício', texto: 'Descrição' } },
  { tipo: 'numeros', nome: 'Números', itens: { titulo: 'Número (ex.: 25 anos)', texto: 'Legenda' } },
  { tipo: 'cursos', nome: 'Cursos', itens: { titulo: 'Curso', texto: 'Turno, modalidade, diferencial' } },
  { tipo: 'depoimentos', nome: 'Depoimentos (autorizados)', itens: { titulo: 'Autor', texto: 'Depoimento' } },
  { tipo: 'faq', nome: 'Perguntas frequentes', itens: { titulo: 'Pergunta', texto: 'Resposta' } },
  { tipo: 'texto', nome: 'Texto livre' },
  { tipo: 'chamada', nome: 'Chamada final', botao: true },
];
const MODELO: Bloco[] = [
  { tipo: 'destaque', titulo: 'Seu futuro começa aqui', texto: 'Inscreva-se no vestibular e garanta sua vaga.', botao: 'Quero me inscrever' },
  { tipo: 'beneficios', titulo: 'Por que estudar conosco', itens: [{ titulo: 'Prática desde o início', texto: 'Ambientes de aprendizagem autorizados.' }, { titulo: 'Bolsas e condições', texto: 'Programas institucionais vigentes.' }] },
  { tipo: 'faq', titulo: 'Perguntas frequentes', itens: [{ titulo: 'Como é o processo seletivo?', texto: 'Descreva aqui conforme o edital.' }] },
  { tipo: 'chamada', titulo: 'Garanta sua vaga', botao: 'Inscrever-me agora' },
];

// Páginas de captação: substituem as landing pages do RD Station. Conteúdo por blocos, sem HTML.
export function PaginasCaptacao() {
  const { ies } = useSessao();
  const [recarga, setRecarga] = useState(0);
  const r = useCarregar(() => api.paginas(ies!), [ies, recarga]);
  const [editando, setEditando] = useState<PaginaCaptacao | 'nova' | null>(null);
  const d = r.dados;
  return (
    <>
      <Titulo titulo="Páginas de captação" subtitulo="Páginas de inscrição da instituição, com o formulário, a origem do lead e a contagem de visitas." />
      {(r.erro as ErroApi | null)?.codigo === 'PGRST202' ? <Vazio texto="Disponível após a migração 38 do banco." /> : <Estado carregando={r.carregando && !d} erro={r.erro} />}
      {d && !editando && <Lista d={d} editar={setEditando} />}
      {d && editando && <Editor d={d} pagina={editando === 'nova' ? null : editando} fechar={() => { setEditando(null); setRecarga((n) => n + 1); }} />}
    </>
  );
}

function Lista({ d, editar }: { d: Paginas; editar: (p: PaginaCaptacao | 'nova') => void }) {
  if (!d.formularios.length) return <Vazio texto="Crie antes um formulário de captação." detalhe="Marketing e Captação → Formulários de captação." />;
  return (
    <Cartao titulo="Páginas" icone={LayoutTemplate} acao={<button className="btn btn-peq" onClick={() => editar('nova')}><Plus className="h-3.5 w-3.5" aria-hidden />Nova página</button>}>
      {!d.paginas.length ? <Vazio texto="Nenhuma página ainda." /> : (
        <div className="tabela" tabIndex={0} role="region" aria-label="Páginas de captação"><table>
          <thead><tr><th>Página</th><th>Formulário</th><th>Visitas (30 dias)</th><th>Leads (30 dias)</th><th>Conversão</th><th>Situação</th><th></th></tr></thead>
          <tbody>{d.paginas.map((p) => (
            <tr key={p.id}>
              <td>{p.titulo}<span className="nota block">/p/{p.slug} · {dataHora(p.atualizado_em)}</span></td>
              <td>{p.formulario}</td><td>{p.visitas_30d}</td><td>{p.leads_30d}</td>
              <td>{p.visitas_30d ? `${((100 * p.leads_30d) / p.visitas_30d).toFixed(1).replace('.', ',')}%` : '—'}</td>
              <td><Chip tipo={p.publicada ? 'ok' : undefined}>{p.publicada ? 'publicada' : 'rascunho'}</Chip></td>
              <td><button className="btn btn-sec btn-peq" onClick={() => editar(p)}>Editar</button></td>
            </tr>))}</tbody></table></div>)}
    </Cartao>
  );
}

function Editor({ d, pagina, fechar }: { d: Paginas; pagina: PaginaCaptacao | null; fechar: () => void }) {
  const { ies } = useSessao();
  const acao = useAcao();
  const [f, setF] = useState({ titulo: pagina?.titulo ?? '', slug: pagina?.slug ?? '', formulario_id: String(pagina?.formulario_id ?? d.formularios[0]?.id ?? ''),
    cor: pagina?.cor ?? '#1b64be', publicada: pagina?.publicada ?? false });
  const [blocos, setBlocos] = useState<Bloco[]>(pagina?.blocos?.length ? pagina.blocos : MODELO);
  const [id, setId] = useState<number | undefined>(pagina?.id);
  const [utm, setUtm] = useState({ source: '', medium: '', campaign: '' });
  const set = (i: number, x: Partial<Bloco>) => setBlocos(blocos.map((b, k) => (k === i ? { ...b, ...x } : b)));
  const mover = (i: number, dir: -1 | 1) => { const n = [...blocos]; const j = i + dir; if (j < 0 || j >= n.length) return; [n[i], n[j]] = [n[j]!, n[i]!]; setBlocos(n); };
  const base = `${location.origin}/p/${f.slug || 'endereco'}`;
  const link = linkComUtm(base, utm);
  const contrasteOk = Math.max(contraste(f.cor, '#ffffff'), contraste(f.cor, '#0f172a')) >= 4.5;
  return (
    <div className="space-y-4">
      <Mensagem m={acao.mensagem} />
      <div className="grid gap-4 xl:grid-cols-[minmax(0,1fr)_minmax(0,1fr)]">
        <div className="space-y-4">
          <Cartao titulo={pagina ? 'Editar página' : 'Nova página'} icone={LayoutTemplate}>
            <div className="grid gap-2 sm:grid-cols-2">
              <Campo rotulo="Título (aba do navegador)"><input className="campo" maxLength={120} value={f.titulo} onChange={(e) => setF({ ...f, titulo: e.target.value })} /></Campo>
              <Campo rotulo="Endereço (/p/…)"><input className="campo" maxLength={61} value={f.slug} placeholder="vestibular-2027" onChange={(e) => setF({ ...f, slug: e.target.value.toLowerCase().replace(/[^a-z0-9-]/g, '-') })} /></Campo>
              <Campo rotulo="Formulário"><select className="campo" value={f.formulario_id} onChange={(e) => setF({ ...f, formulario_id: e.target.value })}>
                {d.formularios.map((x) => <option key={x.id} value={x.id}>{x.titulo}{x.ativo ? '' : ' (inativo)'}</option>)}</select></Campo>
              <Campo rotulo="Cor da marca"><div className="flex items-center gap-2"><input type="color" className="h-10 w-14 rounded border border-linha" value={f.cor} onChange={(e) => setF({ ...f, cor: e.target.value })} aria-label="Escolher cor" />
                <input className="campo w-28" value={f.cor} onChange={(e) => setF({ ...f, cor: e.target.value })} />{!contrasteOk && <span className="text-xs text-alerta">contraste baixo</span>}</div></Campo>
              <label className="flex items-center gap-2 text-sm sm:col-span-2"><input type="checkbox" checked={f.publicada} onChange={(e) => setF({ ...f, publicada: e.target.checked })} />Publicada (visível em /p/{f.slug || '…'})</label>
            </div>
          </Cartao>
          <Cartao titulo="Blocos">
            <ol className="space-y-3">{blocos.map((b, i) => {
              const def = TIPOS_BLOCO.find((t) => t.tipo === b.tipo);
              return (
                <li key={i} className="min-w-0 rounded-lg border border-linha p-3">
                  <div className="mb-2 flex items-center justify-between gap-2"><span className="text-sm font-semibold">{i + 1}. {def?.nome}</span>
                    <span className="flex gap-1">
                      <button className="btn btn-fantasma btn-peq" aria-label="Subir bloco" disabled={i === 0} onClick={() => mover(i, -1)}><ArrowUp className="h-3.5 w-3.5" aria-hidden /></button>
                      <button className="btn btn-fantasma btn-peq" aria-label="Descer bloco" disabled={i === blocos.length - 1} onClick={() => mover(i, 1)}><ArrowDown className="h-3.5 w-3.5" aria-hidden /></button>
                      <button className="btn btn-fantasma btn-peq" aria-label="Remover bloco" onClick={() => setBlocos(blocos.filter((_, k) => k !== i))}><Trash2 className="h-3.5 w-3.5" aria-hidden /></button></span></div>
                  <div className="grid gap-2">
                    <input className="campo" placeholder="Título" maxLength={150} value={b.titulo ?? ''} onChange={(e) => set(i, { titulo: e.target.value })} aria-label={`Título do bloco ${i + 1}`} />
                    <textarea className="campo min-h-[3.5rem]" placeholder="Texto" maxLength={2000} value={b.texto ?? ''} onChange={(e) => set(i, { texto: e.target.value })} aria-label={`Texto do bloco ${i + 1}`} />
                    {def?.botao && <input className="campo" placeholder="Texto do botão" maxLength={60} value={b.botao ?? ''} onChange={(e) => set(i, { botao: e.target.value })} aria-label={`Botão do bloco ${i + 1}`} />}
                    {def?.itens && (<>
                      {(b.itens ?? []).map((it, k) => (
                        <div key={k} className="grid gap-1 rounded bg-fundo p-2 sm:grid-cols-[minmax(0,1fr)_minmax(0,2fr)_auto]">
                          <input className="campo" placeholder={def.itens!.titulo} maxLength={120} value={it.titulo ?? ''} aria-label={`${def.itens!.titulo} ${k + 1}`}
                            onChange={(e) => set(i, { itens: (b.itens ?? []).map((x, j) => (j === k ? { ...x, titulo: e.target.value } : x)) })} />
                          <input className="campo" placeholder={def.itens!.texto} maxLength={600} value={it.texto ?? ''} aria-label={`${def.itens!.texto} ${k + 1}`}
                            onChange={(e) => set(i, { itens: (b.itens ?? []).map((x, j) => (j === k ? { ...x, texto: e.target.value } : x)) })} />
                          <button className="btn btn-fantasma btn-peq" aria-label="Remover item" onClick={() => set(i, { itens: (b.itens ?? []).filter((_, j) => j !== k) })}><Trash2 className="h-3.5 w-3.5" aria-hidden /></button>
                        </div>))}
                      {(b.itens?.length ?? 0) < 12 && <button className="btn btn-fantasma btn-peq self-start" onClick={() => set(i, { itens: [...(b.itens ?? []), { titulo: '', texto: '' }] })}><Plus className="h-3.5 w-3.5" aria-hidden />Item</button>}
                    </>)}
                  </div>
                </li>);
            })}</ol>
            {blocos.length < 20 && <div className="mt-3 flex flex-wrap gap-2">{TIPOS_BLOCO.map((t) => (
              <button key={t.tipo} className="btn btn-sec btn-peq" onClick={() => setBlocos([...blocos, { tipo: t.tipo, ...(t.itens ? { itens: [{ titulo: '', texto: '' }] } : {}) }])}>
                <Plus className="h-3.5 w-3.5" aria-hidden />{t.nome}</button>))}</div>}
          </Cartao>
          <div className="flex flex-wrap gap-2">
            <button className="btn" disabled={acao.enviando || !f.titulo.trim() || f.slug.length < 4} onClick={() => void acao.executar(async () => {
              const limpos = blocos.map((b) => ({ ...b, itens: b.itens?.filter((x) => x.titulo?.trim() || x.texto?.trim()) }));
              const x = await api.salvarPagina(ies!, { ...f, formulario_id: Number(f.formulario_id), blocos: limpos }, id); setId(x.id);
              return f.publicada ? `Página salva e publicada em /p/${x.slug}.` : 'Rascunho salvo.'; })}>Salvar</button>
            <button className="btn btn-sec" onClick={fechar}>Voltar à lista</button>
            {id && f.publicada && <a className="btn btn-sec" href={`/p/${f.slug}`} target="_blank" rel="noreferrer"><ExternalLink className="h-3.5 w-3.5" aria-hidden />Abrir página</a>}
          </div>
          <Cartao titulo="Link de divulgação com origem (UTM)">
            <p className="text-sm">Use um link por anúncio ou canal. Se a campanha usar como utm_campaign o código cadastrado em Campanhas e custos, o lead entra ligado à campanha e ao custo.</p>
            <div className="mt-2 grid gap-2 sm:grid-cols-3">
              <Campo rotulo="Origem (utm_source)"><input className="campo" placeholder="meta, google, instagram" value={utm.source} onChange={(e) => setUtm({ ...utm, source: e.target.value })} /></Campo>
              <Campo rotulo="Mídia (utm_medium)"><input className="campo" placeholder="cpc, email, social" value={utm.medium} onChange={(e) => setUtm({ ...utm, medium: e.target.value })} /></Campo>
              <Campo rotulo="Campanha (utm_campaign)"><input className="campo" placeholder="código da campanha" value={utm.campaign} onChange={(e) => setUtm({ ...utm, campaign: e.target.value })} /></Campo>
            </div>
            <p className="mt-2 break-all rounded bg-fundo p-2 text-xs">{link}</p>
            <button className="btn btn-sec btn-peq mt-2" onClick={() => void navigator.clipboard?.writeText(link)}><Copy className="h-3.5 w-3.5" aria-hidden />Copiar link</button>
          </Cartao>
        </div>
        <div>
          <p className="mb-2 text-sm font-semibold text-suave">Prévia</p>
          <div className="max-h-[80vh] overflow-y-auto rounded-xl border border-linha bg-fundo p-3">
            <BlocosPagina blocos={blocos} cor={f.cor} formulario={<div className="rounded-xl border border-dashed border-linha bg-white p-5 text-sm text-suave">Formulário: {d.formularios.find((x) => String(x.id) === f.formulario_id)?.titulo}</div>} />
          </div>
          <Aviso>Imagens e códigos de rastreamento de terceiros não são usados: a página carrega rápido e não coleta dados além do formulário. Visitas são contadas por dia e origem, sem cookie.</Aviso>
        </div>
      </div>
    </div>
  );
}
