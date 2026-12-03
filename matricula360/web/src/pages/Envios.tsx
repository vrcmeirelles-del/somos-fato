import { FileSpreadsheet, Inbox, Settings2, Upload } from 'lucide-react';
import { useState } from 'react';
import { useSessao } from '../components/Layout';
import { Aviso, Campo, Cartao, Chip, Estado, Kpi, Mensagem, Titulo, Vazio } from '../components/ui';
import { api } from '../lib/api';
import { lerLinhasTexto } from '../lib/cursosPlanilha';
import { dataHora, rotulo } from '../lib/formato';
import { useAcao, useCarregar } from '../lib/hooks';
import { CAMPOS_IMPORTACAO, mapearCabecalho, montarLinhas } from '../lib/importacao';
import type { ErroApi } from '../lib/supabase';
import type { Envios as TEnvios, ResultadoImportacao } from '../lib/tipos';

const DIAS = ['dom', 'seg', 'ter', 'qua', 'qui', 'sex', 'sáb'];
const STATUS = ['pendente', 'reservada', 'enviada', 'simulada', 'bloqueada', 'falhou', 'devolvida'];

// Envios: modo (simulação ou integrador), janela de horário, conversões para anúncios e a caixa de saída de todas as mensagens.
export function Envios() {
  const { ies, tem } = useSessao();
  const [filtro, setFiltro] = useState('');
  const [recarga, setRecarga] = useState(0);
  const r = useCarregar(() => api.envios(ies!, filtro || undefined), [ies, filtro, recarga]);
  const acao = useAcao();
  const fazer = (fn: () => Promise<string>) => acao.executar(async () => { const t = await fn(); setRecarga((n) => n + 1); return t; });
  const d = r.dados;
  return (
    <>
      <Titulo titulo="Envios e caixa de saída" subtitulo="Tudo o que régua, disparos e fluxos mandam passa por aqui. Nada sai sem o modo integrador e a chave de envio." />
      {(r.erro as ErroApi | null)?.codigo === 'PGRST202' ? <Vazio texto="Disponível após a migração 38 do banco." /> : <Estado carregando={r.carregando && !d} erro={r.erro} />}
      <Mensagem m={acao.mensagem} />
      {d && (
        <div className="space-y-4">
          <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
            <Kpi rotulo="Modo de envio" valor={d.envio_modo === 'integrador' ? 'Integrador' : 'Simulação'} destaque={d.envio_modo === 'integrador'} />
            <Kpi rotulo="Na fila (pendentes)" valor={String(d.contagem.pendente ?? 0)} />
            <Kpi rotulo="Enviadas (30 dias)" valor={String(d.contagem.enviada ?? 0)} detalhe={`${d.contagem.simulada ?? 0} simuladas · ${d.contagem.bloqueada ?? 0} bloqueadas`} />
            <Kpi rotulo="Descadastros (30 dias)" valor={String(d.descadastros_30d)} />
          </div>
          {tem('gestor') && <Config d={d} fazer={fazer} enviando={acao.enviando} />}
          <Cartao titulo="Caixa de saída (últimas 100)" icone={Inbox} acao={
            <select className="campo w-44" aria-label="Filtrar por situação" value={filtro} onChange={(e) => setFiltro(e.target.value)}>
              <option value="">Todas</option>{STATUS.map((s) => <option key={s} value={s}>{rotulo(s)}</option>)}</select>}>
            {!d.mensagens.length ? <Vazio texto="Nenhuma mensagem." /> : (
              <div className="tabela" tabIndex={0} role="region" aria-label="Caixa de saída"><table>
                <thead><tr><th>Quando</th><th>Canal</th><th>Para</th><th>Mensagem</th><th>Origem</th><th>Situação</th></tr></thead>
                <tbody>{d.mensagens.map((m) => (
                  <tr key={m.id}>
                    <td className="whitespace-nowrap">{dataHora(m.criado_em)}</td><td>{m.canal === 'email' ? 'e-mail' : m.canal}</td><td>{m.destino ?? '—'}</td>
                    <td>{m.assunto && <strong className="block">{m.assunto}</strong>}<span className="line-clamp-2 text-xs">{m.corpo}</span></td>
                    <td>{m.origem}</td>
                    <td><Chip tipo={m.status === 'enviada' ? 'ok' : m.status === 'bloqueada' || m.status === 'falhou' || m.status === 'devolvida' ? 'erro' : m.status === 'pendente' ? 'pend' : 'tec'}>{rotulo(m.status)}</Chip>
                      {(m.motivo || m.erro) && <span className="nota block">{m.erro ?? m.motivo}</span>}</td>
                  </tr>))}</tbody></table></div>)}
            {tem('gestor') && (d.contagem.pendente ?? 0) > 0 && <button className="btn btn-fantasma btn-peq mt-2" disabled={acao.enviando}
              onClick={() => { if (window.confirm('Cancelar todas as mensagens pendentes?')) void fazer(async () => `${(await api.cancelarPendentes(ies!)).canceladas} mensagem(ns) cancelada(s).`); }}>Cancelar todas as pendentes</button>}
          </Cartao>
          {tem('gestor') && <Importacao />}
        </div>)}
    </>
  );
}

function Config({ d, fazer, enviando }: { d: TEnvios; fazer: (fn: () => Promise<string>) => Promise<void>; enviando: boolean }) {
  const { ies } = useSessao();
  const [j, setJ] = useState(d.janela_envio);
  return (
    <Cartao titulo="Configuração" icone={Settings2}>
      <div className="grid gap-4 lg:grid-cols-3">
        <div>
          <p className="text-sm font-semibold">Modo de envio</p>
          <p className="nota">Simulação: as mensagens ficam registradas e nada sai. Integrador: o n8n retira as mensagens com a chave de escopo "envio" (Governança → Agente comercial e integrações) e envia pelo canal autorizado.</p>
          <button className={`btn btn-peq mt-2 ${d.envio_modo === 'integrador' ? 'btn-sec' : ''}`} disabled={enviando} onClick={() => {
            const novo = d.envio_modo === 'integrador' ? 'simulacao' : 'integrador';
            if (novo === 'simulacao' || window.confirm('Ligar o envio real? As mensagens pendentes passam a sair pelo integrador.'))
              void fazer(async () => { await api.configurarEnvios(ies!, { envio_modo: novo }); return novo === 'integrador' ? 'Envio real ligado (integrador).' : 'Voltou para simulação.'; }); }}>
            {d.envio_modo === 'integrador' ? 'Voltar para simulação' : 'Ligar envio pelo integrador'}</button>
        </div>
        <form onSubmit={(e) => { e.preventDefault(); void fazer(async () => { await api.configurarEnvios(ies!, { janela_envio: j }); return 'Janela de envio salva.'; }); }}>
          <p className="text-sm font-semibold">Janela de envio (horário de Brasília)</p>
          <div className="mt-1 flex items-end gap-2"><Campo rotulo="Início"><input className="campo" type="time" value={j.inicio} onChange={(e) => setJ({ ...j, inicio: e.target.value })} /></Campo>
            <Campo rotulo="Fim"><input className="campo" type="time" value={j.fim} onChange={(e) => setJ({ ...j, fim: e.target.value })} /></Campo></div>
          <fieldset className="mt-1 flex flex-wrap gap-2 text-sm"><legend className="sr-only">Dias</legend>{DIAS.map((n, i) => (
            <label key={n} className="flex items-center gap-1"><input type="checkbox" checked={j.dias.includes(i)} onChange={(e) => setJ({ ...j, dias: e.target.checked ? [...j.dias, i].sort() : j.dias.filter((x) => x !== i) })} />{n}</label>))}</fieldset>
          <button className="btn btn-sec btn-peq mt-2" disabled={enviando}>Salvar janela</button>
        </form>
        <div>
          <p className="text-sm font-semibold">Conversões para anúncios</p>
          <p className="nota">Libera ao integrador (chave de escopo "conversoes") os eventos lead, pré-matrícula e matrícula, com gclid/fbclid e e-mail e telefone em SHA-256, só de quem deu consentimento. [Não verificado] Validar a base legal e o aviso de privacidade antes de ligar.</p>
          <label className="mt-2 flex items-center gap-2 text-sm"><input type="checkbox" checked={d.compartilhar_conversoes} disabled={enviando}
            onChange={(e) => void fazer(async () => { await api.configurarEnvios(ies!, { compartilhar_conversoes: e.target.checked }); return e.target.checked ? 'Conversões liberadas ao integrador.' : 'Conversões desligadas.'; })} />Compartilhar conversões</label>
        </div>
      </div>
    </Cartao>
  );
}

// Importação da base exportada do RD Station (ou de outra planilha): mapeia colunas, preserva descadastros e exige base legal.
function Importacao() {
  const { ies, estrutura } = useSessao();
  const acao = useAcao();
  const [linhas, setLinhas] = useState<string[][] | null>(null);
  const [mapa, setMapa] = useState<Record<string, number | null>>({});
  const [op, setOp] = useState({ curso_id: '', coorte: '', sem: false, justificativa: '' });
  const [res, setRes] = useState<ResultadoImportacao | null>(null);
  const cursos = estrutura?.cursos ?? [];
  async function abrir(f: File) {
    setRes(null);
    const cel = /\.xlsx$/i.test(f.name) ? ((await (await import('read-excel-file')).default(f)) as unknown[][]).map((l) => l.map((c) => (c == null ? '' : String(c))))
      : lerLinhasTexto(await f.text());
    setLinhas(cel); setMapa(mapearCabecalho(cel[0] ?? []));
  }
  const corpo = linhas ? montarLinhas(linhas.slice(1), mapa) : [];
  return (
    <Cartao titulo="Importar base (RD Station ou planilha)" icone={FileSpreadsheet}>
      <Mensagem m={acao.mensagem} />
      <p className="text-sm">Exporte os contatos do RD Station em planilha e envie aqui. Quem tinha descadastro continua descadastrado; quem já existe não é duplicado.</p>
      <label className="btn btn-sec btn-peq mt-2 cursor-pointer"><Upload className="h-3.5 w-3.5" aria-hidden />Escolher arquivo (.xlsx ou .csv)
        <input type="file" className="sr-only" accept=".xlsx,.csv,.txt" onChange={(e) => { const f = e.target.files?.[0]; if (f) void acao.executar(async () => { await abrir(f); return `Arquivo lido: ${f.name}.`; }); }} /></label>
      {linhas && (<>
        <p className="mt-3 text-sm font-semibold">Colunas ({linhas.length - 1} linhas)</p>
        <div className="mt-1 grid gap-2 sm:grid-cols-3 lg:grid-cols-4">{CAMPOS_IMPORTACAO.map((c) => (
          <Campo key={c.chave} rotulo={c.rotulo}><select className="campo" value={mapa[c.chave] ?? ''} onChange={(e) => setMapa({ ...mapa, [c.chave]: e.target.value === '' ? null : Number(e.target.value) })}>
            <option value="">—</option>{(linhas[0] ?? []).map((h, i) => <option key={i} value={i}>{h || `coluna ${i + 1}`}</option>)}</select></Campo>))}</div>
        <div className="mt-3 grid gap-2 sm:grid-cols-2">
          <Campo rotulo="Curso padrão (quando a planilha não tiver)"><select className="campo" value={op.curso_id} onChange={(e) => setOp({ ...op, curso_id: e.target.value })}>
            <option value="">—</option>{cursos.map((c) => <option key={c.id} value={c.id}>{c.nome} · {rotulo(c.turno)}</option>)}</select></Campo>
          <Campo rotulo="Coorte padrão (AAAA.1 ou AAAA.2)"><input className="campo" value={op.coorte} placeholder="2027.1" onChange={(e) => setOp({ ...op, coorte: e.target.value })} /></Campo>
        </div>
        <Aviso>Sem coluna de consentimento marcada como "sim", o contato só entra se você escolher legítimo interesse e justificar. [Não verificado] Essa escolha exige avaliação jurídica (LGPD, art. 7º, IX, e art. 10).</Aviso>
        <label className="mt-2 flex items-center gap-2 text-sm"><input type="checkbox" checked={op.sem} onChange={(e) => setOp({ ...op, sem: e.target.checked })} />Importar também quem não tem consentimento registrado, com base em legítimo interesse</label>
        {op.sem && <Campo rotulo="Justificativa (registrada na auditoria)"><textarea className="campo" maxLength={300} value={op.justificativa} onChange={(e) => setOp({ ...op, justificativa: e.target.value })} /></Campo>}
        <button className="btn btn-peq mt-3" disabled={acao.enviando || mapa.nome == null || (mapa.email == null && mapa.telefone == null)} onClick={() => void acao.executar(async () => {
          const tot: ResultadoImportacao = { linhas: 0, criados: 0, existentes: 0, ignorados: 0, erros: [] };
          for (let i = 0; i < corpo.length; i += 1000) {
            const x = await api.importarLeads(ies!, corpo.slice(i, i + 1000), { curso_id: op.curso_id ? Number(op.curso_id) : null, coorte: op.coorte || null,
              base_sem_consentimento: op.sem ? 'legitimo_interesse' : null, justificativa: op.sem ? op.justificativa : null });
            tot.linhas += x.linhas; tot.criados += x.criados; tot.existentes += x.existentes; tot.ignorados += x.ignorados;
            tot.erros.push(...x.erros.map((e) => ({ ...e, linha: e.linha + i + 1 })));
          }
          setRes(tot); return `Importação concluída: ${tot.criados} criados, ${tot.existentes} já existentes, ${tot.ignorados} ignorados.`; })}>
          Importar {corpo.length} linha(s)</button>
      </>)}
      {res && res.erros.length > 0 && <details className="mt-2 text-sm"><summary className="cursor-pointer">Linhas ignoradas ({res.erros.length})</summary>
        <ul className="mt-1 max-h-48 overflow-y-auto text-xs">{res.erros.map((e, i) => <li key={i}>Linha {e.linha}: {e.motivo}</li>)}</ul></details>}
    </Cartao>
  );
}
