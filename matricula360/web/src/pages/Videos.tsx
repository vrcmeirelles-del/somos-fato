import { CheckCircle2, Clapperboard, ExternalLink, Pencil, Plus, Settings } from 'lucide-react';
import { useState } from 'react';
import { useSessao } from '../components/Layout';
import { Aviso, Campo, Cartao, Chip, Estado, Kpi, Mensagem, Titulo, Vazio } from '../components/ui';
import { TIPOS_VIDEO, duracao } from '../components/VideosNaFicha';
import { api } from '../lib/api';
import { useAcao, useCarregar } from '../lib/hooks';
import type { ErroApi } from '../lib/supabase';
import type { Video, Videos as DadosVideos } from '../lib/tipos';

const COM_PESSOA = ['coordenador', 'depoimento', 'curso', 'infraestrutura'];
const PLATAFORMA: Record<string, string> = { youtube: 'YouTube', vimeo: 'Vimeo', google_drive: 'Google Drive', instagram: 'Instagram', outro: 'Link' };

// Biblioteca de vídeos para o candidato. O vídeo fica hospedado fora (YouTube não listado, Vimeo, Drive ou site próprio);
// aqui ficam o link, a mensagem que acompanha, a aprovação e a medição de abertura.
export function Videos() {
  const { ies, estrutura } = useSessao();
  const [recarga, setRecarga] = useState(0);
  const r = useCarregar(() => api.videos(ies!), [ies, recarga]);
  const acao = useAcao();
  const fazer = (fn: () => Promise<string>) => acao.executar(async () => { const t = await fn(); setRecarga((n) => n + 1); return t; });
  const [editando, setEditando] = useState<Video | 'novo' | null>(null);
  const d = r.dados;
  const lista = d?.videos ?? [];
  const envios = lista.reduce((a, v) => a + v.envios, 0);
  const rastreados = lista.reduce((a, v) => a + v.rastreados, 0);
  const abertos = lista.reduce((a, v) => a + v.abertos, 0);
  const grupos = [...new Set(lista.map((v) => v.curso ?? ''))];
  return (
    <>
      <Titulo titulo="Vídeos para o candidato" subtitulo="Vídeo institucional e vídeos dos cursos (coordenação, apresentação, depoimentos) para enviar na conversa, com link que mostra quem abriu." />
      {(r.erro as ErroApi | null)?.codigo === 'PGRST202' ? <Vazio texto="Disponível após a migração 45 do banco." /> : <Estado carregando={r.carregando && !d} erro={r.erro} />}
      <Mensagem m={acao.mensagem} />
      {d && editando && <FormVideo v={editando === 'novo' ? null : editando} cursos={estrutura?.cursos ?? []} enviando={acao.enviando}
        cancelar={() => setEditando(null)} salvar={(dados) => fazer(async () => {
          await api.salvarVideo(ies!, dados, editando === 'novo' ? undefined : editando.id); setEditando(null);
          return 'Vídeo salvo. Ele só pode ser enviado depois da aprovação do gestor.'; })} />}
      {d && !editando && (
        <div className="space-y-4">
          <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
            <Kpi rotulo="Vídeos aprovados" valor={String(lista.filter((v) => v.aprovado && v.ativo).length)} icone={Clapperboard} />
            <Kpi rotulo="Aguardando aprovação" valor={String(lista.filter((v) => !v.aprovado && v.ativo).length)} detalhe="Só vídeo aprovado é enviado" />
            <Kpi rotulo="Envios" valor={String(envios)} detalhe={`${lista.filter((v) => v.envios > 0).length} vídeo(s) já enviados`} />
            <Kpi rotulo="Abertura" valor={rastreados ? `${Math.round((100 * abertos) / rastreados)}%` : '—'} detalhe={rastreados ? `${abertos} de ${rastreados} com link rastreável` : 'sem envios rastreáveis ainda'} destaque />
          </div>
          {d.pode_aprovar && <Configuracao d={d} enviando={acao.enviando} fazer={fazer} />}
          <Aviso>A regra “Vídeos de boas-vindas” está {d.automacao_ativa ? 'ligada' : 'desligada'} na central de automações. Ligada, envia o institucional ao lead novo e, depois, o vídeo do curso.</Aviso>
          {d.pode_gerir && <button className="btn btn-peq" onClick={() => setEditando('novo')}><Plus className="h-3.5 w-3.5" aria-hidden />Novo vídeo</button>}
          {!lista.length && <Vazio texto="Nenhum vídeo cadastrado." detalhe="Comece pelo vídeo institucional e por um recado da coordenação de cada curso." />}
          {grupos.map((g) => (
            <Cartao key={g || 'inst'} titulo={g || 'Institucionais (todos os cursos)'} icone={Clapperboard}>
              <ul className="space-y-2">{lista.filter((v) => (v.curso ?? '') === g).map((v) => (
                <li key={v.id} className="rounded-lg border border-linha p-3 text-sm">
                  <div className="flex flex-wrap items-start justify-between gap-2">
                    <div>
                      <p className="font-semibold text-marinho">{v.titulo}</p>
                      <p className="mt-0.5 flex flex-wrap items-center gap-1 text-xs">
                        <Chip tipo="tec">{TIPOS_VIDEO[v.tipo] ?? v.tipo}</Chip><Chip>{PLATAFORMA[v.plataforma] ?? v.plataforma}</Chip>
                        {v.aprovado ? <Chip tipo="ok"><CheckCircle2 className="h-3 w-3" aria-hidden />aprovado</Chip> : <Chip tipo="pend">aguardando aprovação</Chip>}
                        {!v.ativo && <Chip>inativo</Chip>}
                        {COM_PESSOA.includes(v.tipo) && (v.autorizacao_imagem ? <Chip tipo="ok">autorização de imagem</Chip> : <Chip tipo="pend">sem autorização de imagem</Chip>)}
                        {duracao(v.duracao_seg) && <span className="nota">{duracao(v.duracao_seg)}</span>}
                        <span className="nota">{v.envios} envio(s){v.rastreados ? ` · ${v.abertos} aberto(s)` : ''}</span></p>
                      {v.apresentador && <p className="text-xs text-suave">Com {v.apresentador}</p>}
                      {v.descricao && <p className="mt-1">{v.descricao}</p>}
                      <p className="mt-1 text-xs text-suave">Mensagem: {v.mensagem ?? v.mensagem_padrao}</p>
                    </div>
                    <div className="flex flex-wrap gap-1.5">
                      <a className="btn btn-fantasma btn-peq" href={v.url} target="_blank" rel="noopener noreferrer"><ExternalLink className="h-3.5 w-3.5" aria-hidden />Abrir</a>
                      {d.pode_gerir && <button className="btn btn-fantasma btn-peq" onClick={() => setEditando(v)}><Pencil className="h-3.5 w-3.5" aria-hidden />Editar</button>}
                      {d.pode_aprovar && <button className={`btn btn-peq ${v.aprovado ? 'btn-sec' : ''}`} disabled={acao.enviando}
                        onClick={() => void fazer(async () => { await api.aprovarVideo(v.id, !v.aprovado); return v.aprovado ? 'Aprovação retirada: o vídeo não é mais enviado.' : 'Vídeo aprovado para envio.'; })}>
                        {v.aprovado ? 'Retirar aprovação' : 'Aprovar'}</button>}
                    </div>
                  </div>
                </li>))}</ul>
            </Cartao>))}
        </div>)}
    </>
  );
}

function Configuracao({ d, enviando, fazer }: { d: DadosVideos; enviando: boolean; fazer: (fn: () => Promise<string>) => Promise<void> }) {
  const { ies } = useSessao();
  const [end, setEnd] = useState(d.endereco_publico ?? '');
  const [rastreado, setRastreado] = useState(d.link_rastreado);
  return (
    <Cartao titulo="Links enviados" icone={Settings}>
      <form className="flex flex-wrap items-end gap-3" onSubmit={(e) => { e.preventDefault(); void fazer(async () => {
        await api.configurarVideos(ies!, end.trim() || null, rastreado); return 'Configuração dos links salva.'; }); }}>
        <Campo rotulo="Endereço público do site (https://dominio)" className="grow">
          <input className="campo" value={end} placeholder={typeof window !== 'undefined' ? window.location.origin : 'https://'} onChange={(e) => setEnd(e.target.value)} /></Campo>
        <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={rastreado} onChange={(e) => setRastreado(e.target.checked)} />Link rastreável (mede quem abriu)</label>
        <button className="btn btn-peq" disabled={enviando}>Salvar</button>
      </form>
      <p className="nota mt-2">Link rastreável: o candidato recebe um link deste site que registra a abertura e leva ao vídeo; a prévia no WhatsApp mostra o site, não a capa do vídeo.
        Link direto: vai o link do YouTube ou Vimeo, com a capa do vídeo na prévia, mas sem medir abertura. Sem endereço público, o envio pela caixa de saída fica bloqueado (o “Copiar” continua funcionando).</p>
    </Cartao>
  );
}

function FormVideo({ v, cursos, enviando, cancelar, salvar }: { v: Video | null; cursos: { id: number; nome: string; turno: string }[]; enviando: boolean;
  cancelar: () => void; salvar: (dados: Record<string, unknown>) => Promise<void> }) {
  const [f, setF] = useState({
    tipo: v?.tipo ?? 'institucional', curso_id: v?.curso_id ? String(v.curso_id) : '', titulo: v?.titulo ?? '', url: v?.url ?? '',
    duracao_seg: v?.duracao_seg ? String(v.duracao_seg) : '', apresentador: v?.apresentador ?? '', descricao: v?.descricao ?? '', mensagem: v?.mensagem ?? '',
    autorizacao_imagem: v?.autorizacao_imagem ?? false, autorizacao_registro: v?.autorizacao_registro ?? '', ativo: v?.ativo ?? true, ordem: String(v?.ordem ?? 0),
  });
  const set = (k: keyof typeof f, val: string | boolean) => setF({ ...f, [k]: val });
  const semCurso = f.tipo === 'institucional' || f.tipo === 'processo_seletivo';
  return (
    <Cartao titulo={v ? `Editar: ${v.titulo}` : 'Novo vídeo'} icone={Clapperboard}>
      <form className="grid gap-3 sm:grid-cols-2" onSubmit={(e) => { e.preventDefault(); void salvar({ ...f, curso_id: semCurso ? null : f.curso_id || null,
        duracao_seg: f.duracao_seg || null, ordem: Number(f.ordem) || 0 }); }}>
        <Campo rotulo="Tipo"><select className="campo" value={f.tipo} onChange={(e) => set('tipo', e.target.value)}>
          {Object.entries(TIPOS_VIDEO).map(([k, n]) => <option key={k} value={k}>{n}</option>)}</select></Campo>
        <Campo rotulo={semCurso ? 'Curso (não se aplica)' : 'Curso'}><select className="campo" value={semCurso ? '' : f.curso_id} disabled={semCurso}
          required={f.tipo === 'curso' || f.tipo === 'coordenador'} onChange={(e) => set('curso_id', e.target.value)}>
          <option value="">{semCurso ? 'Todos os cursos' : 'Todos os cursos (só para depoimento ou infraestrutura)'}</option>
          {cursos.map((c) => <option key={c.id} value={c.id}>{c.nome} · {c.turno}</option>)}</select></Campo>
        <Campo rotulo="Título" className="sm:col-span-2"><input className="campo" required minLength={3} maxLength={120} value={f.titulo} onChange={(e) => set('titulo', e.target.value)} /></Campo>
        <Campo rotulo="Link do vídeo (https://)" className="sm:col-span-2"><input className="campo" required type="url" pattern="https://.*" maxLength={500} value={f.url}
          placeholder="https://youtu.be/… (no YouTube, use “não listado”)" onChange={(e) => set('url', e.target.value)} /></Campo>
        <Campo rotulo="Duração (segundos)"><input className="campo" type="number" min={5} max={3600} value={f.duracao_seg} onChange={(e) => set('duracao_seg', e.target.value)} /></Campo>
        <Campo rotulo="Quem aparece (opcional)"><input className="campo" maxLength={120} value={f.apresentador} onChange={(e) => set('apresentador', e.target.value)} /></Campo>
        <Campo rotulo="Descrição (para a equipe)" className="sm:col-span-2"><input className="campo" maxLength={500} value={f.descricao} onChange={(e) => set('descricao', e.target.value)} /></Campo>
        <Campo rotulo="Mensagem que acompanha o link (opcional; use {{video}}, {{nome}}, {{curso}}, {{instituicao}})" className="sm:col-span-2">
          <textarea className="campo" maxLength={600} value={f.mensagem} placeholder={v?.mensagem_padrao ?? 'Oi, {{nome}}! Separei um vídeo rápido para você: {{video}}'}
            onChange={(e) => set('mensagem', e.target.value)} /></Campo>
        {COM_PESSOA.includes(f.tipo) && (
          <div className="sm:col-span-2 rounded-lg bg-faixa p-3 text-sm">
            <label className="flex items-start gap-2"><input type="checkbox" className="mt-1" checked={f.autorizacao_imagem} onChange={(e) => set('autorizacao_imagem', e.target.checked)} />
              <span>Há autorização por escrito de uso de imagem e voz de todas as pessoas que aparecem, arquivada pela instituição. Sem ela, o vídeo não é aprovado.</span></label>
            <input className="campo mt-2 w-full" maxLength={200} placeholder="Onde está arquivada (ex.: termo assinado em 01/12/2026, pasta da coordenação)"
              value={f.autorizacao_registro} onChange={(e) => set('autorizacao_registro', e.target.value)} />
          </div>)}
        <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={f.ativo} onChange={(e) => set('ativo', e.target.checked)} />Ativo</label>
        <Campo rotulo="Ordem"><input className="campo" type="number" min={0} max={99} value={f.ordem} onChange={(e) => set('ordem', e.target.value)} /></Campo>
        <div className="flex gap-2 sm:col-span-2">
          <button className="btn" disabled={enviando}>Salvar</button>
          <button type="button" className="btn btn-sec" onClick={cancelar}>Cancelar</button>
        </div>
        {v && <p className="nota sm:col-span-2">Salvar uma edição cria a versão {v.versao + 1} e volta a exigir aprovação.</p>}
      </form>
    </Cartao>
  );
}
