import { Bot, Clapperboard, Clock, ExternalLink, FlaskConical, Headset, Inbox, MessageCircle, Paperclip, PhoneOff, Send, Settings, UserCheck, Users } from 'lucide-react';
import { useEffect, useRef, useState } from 'react';
import { CoachAoVivo } from '../components/CoachAoVivo';
import { useSessao } from '../components/Layout';
import { Aviso, Campo, Cartao, Chip, Estado, Kpi, Mensagem, Titulo, Vazio } from '../components/ui';
import { TIPOS_VIDEO } from '../components/VideosNaFicha';
import { api } from '../lib/api';
import { dataHora, rotulo } from '../lib/formato';
import { useAcao, useCarregar } from '../lib/hooks';
import type { ErroApi } from '../lib/supabase';
import type { ConfigWa, ConversaWa, ConversaWaResumo, EstadoWa, MensagemWa, OpcaoWa, PainelWa } from '../lib/tipos';

type Fazer = (fn: () => Promise<string>) => Promise<void>;

const FILTROS: [string, string][] = [['fila', 'Fila'], ['minhas', 'Minhas'], ['humano', 'Em atendimento'], ['robo', 'Com o robô'], ['encerradas', 'Encerradas'], ['todas', 'Todas (30 dias)']];
const ESTADO: Record<EstadoWa, { rotulo: string; tipo?: 'ok' | 'pend' | 'erro' | 'tec' }> = {
  robo: { rotulo: 'robô', tipo: 'tec' }, fila: { rotulo: 'na fila', tipo: 'pend' }, humano: { rotulo: 'em atendimento', tipo: 'ok' }, encerrada: { rotulo: 'encerrada' },
};
const PRIORIDADE = ['normal', 'alta', 'urgente'];
const DIAS = ['dom', 'seg', 'ter', 'qua', 'qui', 'sex', 'sáb'];
const AUTOR: Record<MensagemWa['autor'], string> = { candidato: 'Candidato', robo: 'Robô', equipe: 'Equipe', sistema: 'Sistema' };
const STATUS_SAIDA: Record<string, string> = {
  simulada: 'simulação (não saiu)', pendente: 'aguardando envio', reservada: 'enviando', enviada: 'enviada', entregue: 'entregue', lida: 'lida', falhou: 'falhou',
};

// Opções (botões ou lista) de uma mensagem do robô, no formato gravado pelo banco.
export function opcoesDe(m: Pick<MensagemWa, 'tipo' | 'opcoes'>): OpcaoWa[] {
  if (!m.opcoes) return [];
  if (m.tipo === 'botoes' && Array.isArray(m.opcoes)) return m.opcoes;
  if (m.tipo === 'lista' && !Array.isArray(m.opcoes) && 'itens' in m.opcoes) return m.opcoes.itens;
  return [];
}

// Tempo restante da janela de 24 horas do WhatsApp (fora dela, só mensagem modelo aprovada pela Meta).
export function janelaRestante(ate: string | null, agora = Date.now()): string | null {
  if (!ate) return null;
  const min = Math.floor((new Date(ate).getTime() - agora) / 60000);
  if (min <= 0) return null;
  return min >= 60 ? `${Math.floor(min / 60)}h${String(min % 60).padStart(2, '0')}` : `${min} min`;
}

// Atendimento WhatsApp nativo (migração 46). O robô determinístico identifica a instituição, pergunta nível e curso,
// apresenta a ficha oficial e transfere à equipe; aqui a equipe atende a fila. Com o canal desligado, nada sai para o WhatsApp.
export function AtendimentoWhatsapp({ abrirDetalhe }: { abrirDetalhe: (id: number) => void }) {
  const { ies } = useSessao();
  const [filtro, setFiltro] = useState('fila');
  const [sel, setSel] = useState<number | null>(null);
  const [recarga, setRecarga] = useState(0);
  const [aba, setAba] = useState<'conversas' | 'configurar'>('conversas');
  const r = useCarregar(() => api.waPainel(ies!, filtro), [ies, filtro, recarga]);
  const cv = useCarregar(() => (sel ? api.waConversa(sel) : Promise.resolve(null)), [sel, recarga]);
  const acao = useAcao();
  const fazer: Fazer = (fn) => acao.executar(async () => { const t = await fn(); setRecarga((n) => n + 1); return t; });
  const d = r.dados;

  // Atualiza a fila a cada 20 s enquanto a aba está visível (sem custo de envio: é só leitura do painel).
  useEffect(() => {
    const t = window.setInterval(() => { if (document.visibilityState === 'visible') setRecarga((n) => n + 1); }, 20000);
    return () => window.clearInterval(t);
  }, []);

  return (
    <>
      <Titulo titulo="Atendimento WhatsApp" subtitulo="Robô de primeiro atendimento com regras fixas, fila para a equipe e histórico no CRM. Sem IA: a inteligência artificial fica desligada nesta fase." />
      {(r.erro as ErroApi | null)?.codigo === 'PGRST202' ? <Vazio texto="Disponível após a migração 46 do banco." /> : <Estado carregando={r.carregando && !d} erro={r.erro} />}
      <Mensagem m={acao.mensagem} />
      {d && (
        <div className="space-y-4">
          <Indicadores d={d} />
          <StatusCanal c={d.config} demonstracao={d.demonstracao} />
          {d.pode_configurar && (
            <div className="flex gap-1.5" role="tablist">
              <button role="tab" aria-selected={aba === 'conversas'} className={`btn btn-peq ${aba === 'conversas' ? '' : 'btn-fantasma'}`} onClick={() => setAba('conversas')}><Inbox className="h-3.5 w-3.5" aria-hidden />Conversas</button>
              <button role="tab" aria-selected={aba === 'configurar'} className={`btn btn-peq ${aba === 'configurar' ? '' : 'btn-fantasma'}`} onClick={() => setAba('configurar')}><Settings className="h-3.5 w-3.5" aria-hidden />Configuração</button>
            </div>)}
          {aba === 'configurar' && d.pode_configurar ? <Configuracao ies={ies!} c={d.config} demonstracao={d.demonstracao} enviando={acao.enviando} fazer={fazer} /> : (
            <>
              {d.pode_configurar && !d.config.ativo && <Simulador ies={ies!} conversa={cv.dados} enviando={acao.enviando}
                fazer={fazer} abrir={(id) => { setSel(id); setFiltro('todas'); }} />}
              <div className="grid gap-4 lg:grid-cols-[minmax(0,22rem)_minmax(0,1fr)]">
                <Cartao titulo="Conversas" icone={MessageCircle}>
                  <div className="mb-3 flex flex-wrap gap-1">
                    {FILTROS.map(([k, t]) => (
                      <button key={k} className={`btn btn-peq ${filtro === k ? '' : 'btn-fantasma'}`} aria-pressed={filtro === k} onClick={() => setFiltro(k)}>
                        {t}{k === 'fila' && d.indicadores.aguardando ? ` (${d.indicadores.aguardando})` : ''}</button>))}
                  </div>
                  {!d.conversas.length ? <Vazio texto={filtro === 'fila' ? 'Ninguém aguardando a equipe.' : 'Nenhuma conversa neste filtro.'} /> : (
                    <ul className="max-h-[32rem] space-y-1.5 overflow-y-auto">{d.conversas.map((c) => (
                      <li key={c.id}><ItemConversa c={c} ativa={c.id === sel} onClick={() => setSel(c.id)} /></li>))}</ul>)}
                </Cartao>
                {sel == null ? <Cartao titulo="Conversa" icone={MessageCircle}><Vazio texto="Escolha uma conversa." detalhe="A fila mostra primeiro as urgentes (reclamação, menor de idade) e depois a ordem de chegada." /></Cartao> : (
                  <>
                    <Estado carregando={cv.carregando && !cv.dados} erro={cv.erro} />
                    {cv.dados && <PainelConversa c={cv.dados} config={d.config} fazer={fazer} enviando={acao.enviando} abrirDetalhe={abrirDetalhe} />}
                  </>)}
              </div>
            </>)}
        </div>)}
    </>
  );
}

function Indicadores({ d }: { d: PainelWa }) {
  const i = d.indicadores;
  return (
    <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
      <Kpi rotulo="Aguardando a equipe" valor={String(i.aguardando)} icone={Inbox} detalhe={`${i.em_atendimento} em atendimento agora`} destaque={i.aguardando > 0} />
      <Kpi rotulo="Conversas (7 dias)" valor={String(i.conversas)} icone={MessageCircle} detalhe={`${i.transferidas} transferida(s) à equipe`} />
      <Kpi rotulo="Primeira resposta" valor={i.primeira_resposta_min == null ? '—' : `${i.primeira_resposta_min} min`} icone={Clock} detalhe="média, da entrada na fila à resposta" />
      <Kpi rotulo="Leads e links (7 dias)" valor={String(i.leads)} icone={UserCheck} detalhe={`${i.links} link(s) do portal · ${i.descadastros} descadastro(s)`} />
    </div>
  );
}

function StatusCanal({ c, demonstracao }: { c: ConfigWa; demonstracao: boolean }) {
  if (c.ativo) return <Aviso>Canal ligado{c.numero_exibido ? ` no número ${c.numero_exibido}` : ''}. {c.no_horario ? 'Equipe em horário de atendimento' : `Fora do horário (${c.horario_texto}): o robô avisa quando a equipe responde`}.</Aviso>;
  return <Aviso>Canal desligado: nenhuma mensagem sai para o WhatsApp. {demonstracao ? 'Ambiente de demonstração com conversas fictícias.' : 'Use o simulador para testar o robô com conversas fictícias.'} A ligação depende do número oficial na Meta e das funções de envio (etapa 2).</Aviso>;
}

function ItemConversa({ c, ativa, onClick }: { c: ConversaWaResumo; ativa: boolean; onClick: () => void }) {
  const e = ESTADO[c.estado];
  return (
    <button onClick={onClick} aria-current={ativa || undefined}
      className={`w-full rounded-lg border p-2.5 text-left text-sm ${ativa ? 'border-tec bg-tec-50' : 'border-linha hover:bg-tec-50/50'}`}>
      <div className="flex items-center justify-between gap-2">
        <span className="truncate font-semibold text-marinho">{c.nome}</span>
        <span className="shrink-0 text-xs text-suave">{dataHora(c.ultima?.em ?? c.atualizado_em)}</span>
      </div>
      <div className="mt-1 flex flex-wrap items-center gap-1 text-xs">
        <Chip tipo={e.tipo}>{e.rotulo}</Chip>
        {c.estado === 'fila' && c.prioridade > 0 && <Chip tipo="erro">{PRIORIDADE[c.prioridade]}</Chip>}
        {c.motivo && <span className="text-suave">{c.motivo}</span>}
        {c.simulada && <Chip>simulação</Chip>}
        {c.optout && <Chip tipo="erro">descadastrado</Chip>}
      </div>
      {c.curso && <p className="mt-1 truncate text-xs text-suave">{c.curso}{c.atendente ? ` · ${c.atendente}` : ''}</p>}
      {c.ultima?.texto && <p className="mt-1 line-clamp-2 text-xs">{c.ultima.direcao === 'saida' ? `${AUTOR[c.ultima.autor as MensagemWa['autor']] ?? c.ultima.autor}: ` : ''}{c.ultima.texto}</p>}
    </button>
  );
}

function PainelConversa({ c, config, fazer, enviando, abrirDetalhe }: { c: ConversaWa; config: ConfigWa; fazer: Fazer; enviando: boolean; abrirDetalhe: (id: number) => void }) {
  const [texto, setTexto] = useState('');
  const [equipe, setEquipe] = useState<{ id: string; nome: string }[] | null>(null);
  const [para, setPara] = useState('');
  const [videos, setVideos] = useState(false);
  const fim = useRef<HTMLDivElement>(null);
  const janela = janelaRestante(c.janela_ate);
  const ativo = c.estado !== 'encerrada';
  const bloqueio = c.optout ? 'O candidato pediu para não receber mensagens no WhatsApp.'
    : !janela ? 'Janela de 24 horas fechada: só mensagem modelo aprovada pela Meta (etapa 2). Use o telefone ou o e-mail da ficha.' : null;
  useEffect(() => { fim.current?.scrollIntoView({ block: 'nearest' }); }, [c.id, c.mensagens.length]);
  useEffect(() => { setTexto(''); setEquipe(null); setPara(''); setVideos(false); }, [c.id]);
  const e = ESTADO[c.estado];

  return (
    <div className="space-y-4">
      <Cartao titulo={c.nome} icone={MessageCircle} acao={c.oportunidade_id ? <button className="btn btn-fantasma btn-peq" onClick={() => abrirDetalhe(c.oportunidade_id!)}><ExternalLink className="h-3.5 w-3.5" aria-hidden />Abrir ficha</button> : undefined}>
        <div className="flex flex-wrap items-center gap-1 text-xs">
          <span className="text-suave">{c.telefone}</span>
          <Chip tipo={e.tipo}>{e.rotulo}</Chip>
          {c.estado === 'fila' && <Chip tipo={c.prioridade ? 'erro' : 'pend'}>prioridade {PRIORIDADE[c.prioridade]}</Chip>}
          {c.motivo && <Chip>{c.motivo}</Chip>}
          {c.curso && <Chip tipo="tec">{c.curso}</Chip>}
          {c.etapa && <Chip>{rotulo(c.etapa)}</Chip>}
          {c.atendente && <span className="text-suave">Atendente: {c.atendente}</span>}
          {c.simulada && <Chip>simulação</Chip>}
          {janela ? <span className="text-suave">Janela aberta por mais {janela}</span> : <Chip tipo="pend">janela de 24 h fechada</Chip>}
          {c.optout && <Chip tipo="erro"><PhoneOff className="h-3 w-3" aria-hidden />descadastrado</Chip>}
        </div>

        <div className="mt-3 max-h-[28rem] space-y-2 overflow-y-auto rounded-lg bg-tec-50/40 p-3" aria-live="polite">
          {c.mensagens.map((m) => <Bolha key={m.id} m={m} />)}
          <div ref={fim} />
        </div>

        {c.pode_atender && ativo && (
          <div className="mt-3 space-y-2">
            {bloqueio ? <p className="nota">{bloqueio}</p> : (
              <form className="flex items-end gap-2" onSubmit={(ev) => {
                ev.preventDefault(); const t = texto.trim(); if (!t) return;
                void fazer(async () => { const x = await api.waResponder(c.id, t); setTexto(''); return x.status === 'simulada' ? 'Resposta registrada (simulação: não sai para o WhatsApp).' : 'Resposta na fila de envio.'; });
              }}>
                <Campo rotulo="Responder" className="flex-1">
                  <textarea className="campo" rows={2} maxLength={4096} value={texto} onChange={(ev) => setTexto(ev.target.value)}
                    placeholder={c.estado === 'humano' && !c.sou_atendente ? 'Responder assume a conversa' : 'Escreva a resposta ao candidato'} />
                </Campo>
                <button className="btn" disabled={enviando || !texto.trim()}><Send className="h-3.5 w-3.5" aria-hidden />Enviar</button>
              </form>)}
            <div className="flex flex-wrap gap-1.5">
              {!c.sou_atendente && <button className="btn btn-sec btn-peq" disabled={enviando}
                onClick={() => void fazer(async () => { await api.waAssumir(c.id); return 'Conversa assumida: você é o atendente.'; })}><Headset className="h-3.5 w-3.5" aria-hidden />Assumir</button>}
              {c.oportunidade_id && !bloqueio && <button className="btn btn-fantasma btn-peq" onClick={() => setVideos((v) => !v)} aria-expanded={videos}>
                <Clapperboard className="h-3.5 w-3.5" aria-hidden />Enviar vídeo</button>}
              <button className="btn btn-fantasma btn-peq" disabled={enviando} onClick={() => void (async () => { try { setEquipe(await api.waEquipe(c.id)); } catch { setEquipe([]); } })()}>
                <Users className="h-3.5 w-3.5" aria-hidden />Transferir</button>
              <button className="btn btn-fantasma btn-peq" disabled={enviando}
                onClick={() => void fazer(async () => { await api.waDevolver(c.id); return 'Conversa devolvida ao robô.'; })}><Bot className="h-3.5 w-3.5" aria-hidden />Devolver ao robô</button>
              <button className="btn btn-fantasma btn-peq" disabled={enviando}
                onClick={() => void fazer(async () => { await api.waEncerrar(c.id); return 'Conversa encerrada. Se o candidato escrever de novo, o robô reabre.'; })}>Encerrar</button>
            </div>
            {equipe && (
              <div className="flex flex-wrap items-end gap-2">
                {!equipe.length ? <p className="nota">Ninguém da equipe com acesso a este curso.</p> : (
                  <>
                    <Campo rotulo="Transferir para">
                      <select className="campo" value={para} onChange={(ev) => setPara(ev.target.value)}>
                        <option value="">Escolha</option>{equipe.map((u) => <option key={u.id} value={u.id}>{u.nome}</option>)}
                      </select>
                    </Campo>
                    <button className="btn btn-peq" disabled={enviando || !para}
                      onClick={() => void fazer(async () => { await api.waTransferir(c.id, para); setEquipe(null); return 'Conversa transferida.'; })}>Confirmar</button>
                  </>)}
                <button className="btn btn-fantasma btn-peq" onClick={() => setEquipe(null)}>Cancelar</button>
              </div>)}
            {videos && c.oportunidade_id && <EscolherVideo conversa={c.id} op={c.oportunidade_id} enviar={config.enviar_videos} fazer={fazer} enviando={enviando} fechar={() => setVideos(false)} />}
          </div>)}
        {!ativo && <p className="nota mt-3">Conversa encerrada. Se o candidato escrever de novo, o robô reabre o atendimento.</p>}
      </Cartao>

      {c.pode_atender && c.oportunidade_id && ativo && (
        <div className="space-y-2">
          {c.ultima_entrada && <p className="nota">Última mensagem do candidato: “{c.ultima_entrada}”. Cole no coach para ver a sugestão de resposta.</p>}
          <CoachAoVivo op={c.oportunidade_id} fazer={fazer} enviando={enviando} />
        </div>)}
    </div>
  );
}

function Bolha({ m }: { m: MensagemWa }) {
  const sai = m.direcao === 'saida';
  const ops = opcoesDe(m);
  const cor = !sai ? 'bg-white border border-linha' : m.autor === 'equipe' ? 'bg-emerald-50 border border-emerald-200' : 'bg-tec-50 border border-linha';
  return (
    <div className={`flex ${sai ? 'justify-end' : 'justify-start'}`}>
      <div className={`max-w-[85%] rounded-lg px-3 py-2 text-sm ${cor}`}>
        <p className="mb-0.5 text-[11px] font-semibold text-suave">{AUTOR[m.autor]}{m.usuario ? ` · ${m.usuario}` : ''}</p>
        {m.midia && <p className="flex items-center gap-1 text-xs italic"><Paperclip className="h-3 w-3" aria-hidden />{m.midia === 'audio' ? 'Áudio' : m.midia === 'imagem' ? 'Imagem' : m.midia === 'documento' ? 'Documento' : m.midia} (não armazenado)</p>}
        {m.texto && <p className="whitespace-pre-line break-words">{m.texto}</p>}
        {ops.length > 0 && <div className="mt-1.5 flex flex-wrap gap-1">{ops.map((o) => <Chip key={o.id} tipo="tec">{o.titulo}</Chip>)}</div>}
        <p className="mt-1 text-right text-[10px] text-suave">{dataHora(m.em)}{sai ? ` · ${STATUS_SAIDA[m.status] ?? m.status}` : ''}{m.erro ? ` · ${m.erro}` : ''}</p>
      </div>
    </div>
  );
}

function EscolherVideo({ conversa, op, enviar, fazer, enviando, fechar }: { conversa: number; op: number; enviar: boolean; fazer: Fazer; enviando: boolean; fechar: () => void }) {
  const v = useCarregar(() => api.videosOp(op), [op]);
  const lista = (v.dados?.videos ?? []).filter((x) => x.aprovado);
  return (
    <div className="rounded-lg border border-linha p-3">
      <Estado carregando={v.carregando && !v.dados} erro={v.erro} />
      {!enviar && <p className="nota mb-2">O envio automático de vídeos pelo robô está desligado; o envio manual continua disponível.</p>}
      {v.dados && !lista.length && <p className="nota">Nenhum vídeo aprovado para este curso.</p>}
      <ul className="space-y-1.5">{lista.map((x) => (
        <li key={x.id} className="flex flex-wrap items-center justify-between gap-2 text-sm">
          <span><span className="font-medium">{x.titulo}</span> <Chip tipo="tec">{TIPOS_VIDEO[x.tipo] ?? x.tipo}</Chip>{x.enviado_em && <span className="nota"> já enviado</span>}</span>
          <button className="btn btn-peq" disabled={enviando}
            onClick={() => void fazer(async () => { await api.waEnviarVideo(conversa, x.id); fechar(); return 'Vídeo enviado na conversa.'; })}>Enviar</button>
        </li>))}</ul>
    </div>
  );
}

// Simulador: o gestor conversa com o robô como se fosse o candidato. Só funciona com o canal desligado; nada sai da plataforma.
function Simulador({ ies, conversa, enviando, fazer, abrir }: { ies: number; conversa: ConversaWa | null; enviando: boolean; fazer: Fazer; abrir: (id: number) => void }) {
  const [aberto, setAberto] = useState(false);
  const [tel, setTel] = useState('11 90000-0001');
  const [nome, setNome] = useState('Candidato de teste (fictício)');
  const [texto, setTexto] = useState('Oi, quero saber dos cursos');
  const [convSim, setConvSim] = useState<number | null>(null);
  const ultima = conversa && conversa.id === convSim ? [...conversa.mensagens].reverse().find((m) => m.direcao === 'saida' && (m.tipo === 'botoes' || m.tipo === 'lista')) : undefined;
  const ops = ultima ? opcoesDe(ultima) : [];
  const mandar = (t: string | null, opcao?: string, midia?: string) => fazer(async () => {
    const x = await api.waSimular(ies, tel, nome, t, opcao, midia);
    setConvSim(x.conversa_id); abrir(x.conversa_id); if (!opcao && !midia) setTexto('');
    return x.duplicada ? 'Mensagem repetida: ignorada.' : 'Mensagem simulada recebida pelo robô.';
  });
  return (
    <Cartao titulo="Simulador do robô" icone={FlaskConical} acao={<button className="btn btn-fantasma btn-peq" onClick={() => setAberto((a) => !a)} aria-expanded={aberto}>{aberto ? 'Fechar' : 'Abrir'}</button>}>
      {!aberto ? <p className="nota">Converse com o robô como se fosse um candidato. Telefones e nomes fictícios; nenhuma mensagem sai para o WhatsApp.</p> : (
        <div className="space-y-2">
          <div className="grid gap-2 sm:grid-cols-2">
            <Campo rotulo="Telefone fictício (DDD e número)"><input className="campo" value={tel} onChange={(e) => setTel(e.target.value)} inputMode="tel" /></Campo>
            <Campo rotulo="Nome no perfil"><input className="campo" value={nome} onChange={(e) => setNome(e.target.value)} maxLength={80} /></Campo>
          </div>
          <form className="flex items-end gap-2" onSubmit={(e) => { e.preventDefault(); if (texto.trim()) void mandar(texto.trim()); }}>
            <Campo rotulo="Mensagem do candidato" className="flex-1"><input className="campo" value={texto} onChange={(e) => setTexto(e.target.value)} maxLength={1000} /></Campo>
            <button className="btn" disabled={enviando || !texto.trim()}><Send className="h-3.5 w-3.5" aria-hidden />Enviar</button>
          </form>
          {ops.length > 0 && (
            <div><p className="nota mb-1">Toque numa opção do robô:</p>
              <div className="flex flex-wrap gap-1.5">{ops.map((o) => (
                <button key={o.id} className="btn btn-sec btn-peq" disabled={enviando} onClick={() => void mandar(null, o.id)} title={o.descricao}>{o.titulo}</button>))}</div>
            </div>)}
          <div className="flex flex-wrap gap-1.5">
            <span className="nota self-center">Simular mídia:</span>
            {[['audio', 'Áudio'], ['imagem', 'Imagem'], ['documento', 'Documento']].map(([k, t]) => (
              <button key={k} className="btn btn-fantasma btn-peq" disabled={enviando} onClick={() => void mandar(null, undefined, k)}><Paperclip className="h-3.5 w-3.5" aria-hidden />{t}</button>))}
          </div>
          <p className="nota">Experimente: “quero falar com um atendente”, “quanto custa?”, “tenho 16 anos”, “sair”.</p>
        </div>)}
    </Cartao>
  );
}

function Configuracao({ ies, c, demonstracao, enviando, fazer }: { ies: number; c: ConfigWa; demonstracao: boolean; enviando: boolean; fazer: Fazer }) {
  const [f, setF] = useState({
    ativo: c.ativo, phone_number_id: c.phone_number_id ?? '', numero_exibido: c.numero_exibido ?? '', coorte: c.coorte_configurada ?? '',
    inicio: c.horario.inicio, fim: c.horario.fim, dias: c.horario.dias, boas_vindas: c.boas_vindas ?? '', aviso_privacidade_url: c.aviso_privacidade_url ?? '',
    enviar_videos: c.enviar_videos, pos: (c.cursos ?? []).filter((x) => x.nivel === 'pos').map((x) => x.id),
  });
  const set = <K extends keyof typeof f>(k: K, v: (typeof f)[K]) => setF((x) => ({ ...x, [k]: v }));
  const alternar = <T,>(lista: T[], v: T) => (lista.includes(v) ? lista.filter((x) => x !== v) : [...lista, v]);
  return (
    <Cartao titulo="Configuração do canal" icone={Settings}>
      <form className="space-y-3" onSubmit={(e) => {
        e.preventDefault();
        void fazer(async () => {
          const r = await api.waConfigurar(ies, {
            ativo: f.ativo, phone_number_id: f.phone_number_id.trim() || null, numero_exibido: f.numero_exibido.trim() || null, coorte: f.coorte.trim() || null,
            horario: { inicio: f.inicio, fim: f.fim, dias: [...f.dias].sort() }, boas_vindas: f.boas_vindas.trim() || null,
            aviso_privacidade_url: f.aviso_privacidade_url.trim() || null, enviar_videos: f.enviar_videos, cursos_pos: f.pos,
          });
          return r.ativo ? `Canal ligado. Coorte ${r.coorte}.` : `Configuração salva com o canal desligado. Coorte ${r.coorte}.`;
        });
      }}>
        <div className="grid gap-3 sm:grid-cols-2">
          <Campo rotulo="Número exibido ao candidato"><input className="campo" value={f.numero_exibido} onChange={(e) => set('numero_exibido', e.target.value)} placeholder="(00) 0000-0000" maxLength={30} /></Campo>
          <Campo rotulo="Identificador do número na Meta (phone_number_id)"><input className="campo" value={f.phone_number_id} onChange={(e) => set('phone_number_id', e.target.value)} inputMode="numeric" maxLength={40} /></Campo>
          <Campo rotulo={`Coorte divulgada (vazio = automática: ${c.coorte})`}><input className="campo" value={f.coorte} onChange={(e) => set('coorte', e.target.value)} placeholder="2027.1" maxLength={7} /></Campo>
          <Campo rotulo="Aviso de privacidade (endereço)"><input className="campo" type="url" value={f.aviso_privacidade_url} onChange={(e) => set('aviso_privacidade_url', e.target.value)} placeholder="https://" /></Campo>
          <Campo rotulo="Atendimento humano: início"><input className="campo" type="time" value={f.inicio} onChange={(e) => set('inicio', e.target.value)} /></Campo>
          <Campo rotulo="Atendimento humano: fim"><input className="campo" type="time" value={f.fim} onChange={(e) => set('fim', e.target.value)} /></Campo>
        </div>
        <fieldset><legend className="text-sm font-medium">Dias de atendimento humano</legend>
          <div className="mt-1 flex flex-wrap gap-2">{DIAS.map((t, i) => (
            <label key={t} className="flex items-center gap-1 text-sm"><input type="checkbox" checked={f.dias.includes(i)} onChange={() => set('dias', alternar(f.dias, i))} />{t}</label>))}</div>
        </fieldset>
        <Campo rotulo="Mensagem de boas-vindas (opcional; o robô sempre se identifica como atendimento automático)">
          <textarea className="campo" rows={2} maxLength={500} value={f.boas_vindas} onChange={(e) => set('boas_vindas', e.target.value)} />
        </Campo>
        <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={f.enviar_videos} onChange={(e) => set('enviar_videos', e.target.checked)} />O robô envia o vídeo institucional e o do curso (só vídeos aprovados)</label>
        {c.cursos && c.cursos.length > 0 && (
          <fieldset><legend className="text-sm font-medium">Cursos de pós-graduação (o robô separa graduação e pós)</legend>
            <div className="mt-1 grid gap-1 sm:grid-cols-2">{c.cursos.map((x) => (
              <label key={x.id} className="flex items-center gap-2 text-sm"><input type="checkbox" checked={f.pos.includes(x.id)} onChange={() => set('pos', alternar(f.pos, x.id))} />{x.nome}</label>))}</div>
          </fieldset>)}
        <div className="rounded-lg border border-linha p-3 text-sm">
          <label className="flex items-center gap-2 font-medium"><input type="checkbox" checked={f.ativo} disabled={demonstracao} onChange={(e) => set('ativo', e.target.checked)} />Canal ligado</label>
          <p className="nota mt-1">{demonstracao ? 'Ambiente de demonstração: o canal não pode ser ligado.'
            : `Ligar exige o identificador do número na Meta e uma chave de integração com o escopo “Canal WhatsApp”${c.chave_whatsapp ? ' (já existe)' : ' (ainda não criada)'}. Com o canal ligado, as respostas entram na fila de envio das funções da etapa 2.`}</p>
          <p className="nota mt-1">Inteligência artificial: desligada nesta fase (decisão da Bíblia). O robô só usa regras fixas e a ficha oficial do curso.</p>
        </div>
        {!c.endereco_publico && <Aviso>Sem endereço público do site configurado: o robô não gera link do portal e transfere o pedido de inscrição à equipe.</Aviso>}
        <button className="btn" disabled={enviando}><Settings className="h-3.5 w-3.5" aria-hidden />Salvar configuração</button>
      </form>
    </Cartao>
  );
}
