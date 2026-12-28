import { AlertTriangle, CheckCircle2, GraduationCap, Link2, RefreshCcw, Send, Settings, UserCheck } from 'lucide-react';
import { useState } from 'react';
import { useSessao } from '../components/Layout';
import { Aviso, Campo, Cartao, Chip, Estado, Kpi, Mensagem, Titulo, Vazio } from '../components/ui';
import { api } from '../lib/api';
import { dataHora } from '../lib/formato';
import { useAcao, useCarregar } from '../lib/hooks';
import type { ErroApi } from '../lib/supabase';
import type { AlunosVertice as Dados, EventoVertice } from '../lib/tipos';

type Fazer = (fn: () => Promise<string>) => Promise<void>;

const FILTROS: [string, string][] = [['todos', 'Últimos 30 dias'], ['aguardando', 'Aguardando leitura'], ['atencao', 'Pedem atenção'], ['acolhidos', 'Acolhidos'], ['cancelados', 'Cancelados e removidos']];
const TIPO: Record<EventoVertice['tipo'], string> = { efetivada: 'Matrícula efetivada', atualizada: 'Dados atualizados', cancelada: 'Matrícula cancelada', removida: 'Dados eliminados' };
const ORIGEM: Record<EventoVertice['origem'], string | null> = { automatica: null, inclusao: 'incluída ao ligar', reenvio: 'reenvio', demonstracao: 'demonstração' };
const CAMPOS: Record<string, string> = { nome: 'nome', email: 'e-mail', celular: 'celular', contato: 'preferência de contato', cpf: 'CPF', numero_matricula: 'número de matrícula', curso: 'curso', coorte: 'coorte' };
const CONVITE: Record<string, string> = { enviado: 'convite ao Fato & Ordem enviado', confirmado: 'vinculado ao Fato & Ordem', recusado: 'recusou o Fato & Ordem' };

// Situação de um evento, do ponto de vista de quem acompanha a acolhida.
export function situacaoEvento(e: Pick<EventoVertice, 'lido_em' | 'resultado' | 'resultado_detalhe' | 'tipo'>): { texto: string; tipo?: 'ok' | 'pend' | 'erro' | 'tec' } {
  if (!e.lido_em) return { texto: 'aguardando a Vértice', tipo: 'pend' };
  if (e.resultado === 'acolhido') return { texto: 'acolhido na Vértice', tipo: 'ok' };
  if (e.resultado === 'pendente_curso') return { texto: 'curso sem correspondência', tipo: 'erro' };
  if (e.resultado === 'erro') return { texto: e.resultado_detalhe ? `erro: ${e.resultado_detalhe}` : 'erro na Vértice', tipo: 'erro' };
  if (e.resultado === 'ignorado') return { texto: 'ignorado pela Vértice' };
  return { texto: e.tipo === 'efetivada' ? 'lido, sem resultado ainda' : 'lido pela Vértice', tipo: 'tec' };
}

// Ponte de alunos com a Vértice (migração 47): a matrícula efetivada leva o aluno à Vértice, que faz a acolhida
// e o convite ao Fato & Ordem. O Matrícula 360° só registra; quem lê é a Vértice, pela chave de integração.
export function AlunosVertice({ abrirDetalhe }: { abrirDetalhe: (id: number) => void }) {
  const { ies } = useSessao();
  const [filtro, setFiltro] = useState('todos');
  const [recarga, setRecarga] = useState(0);
  const r = useCarregar(() => api.alunosVertice(ies!, filtro), [ies, filtro, recarga]);
  const acao = useAcao();
  const fazer: Fazer = (fn) => acao.executar(async () => { const t = await fn(); setRecarga((n) => n + 1); return t; });
  const d = r.dados;
  const reenviaveis = (d?.eventos ?? []).filter((e) => e.tipo === 'efetivada' && (e.resultado === 'pendente_curso' || e.resultado === 'erro'));

  return (
    <>
      <Titulo titulo="Alunos na Vértice" subtitulo="Matrícula efetivada vira acolhida na Vértice: boas-vindas, primeiro acesso e convite ao Fato & Ordem. Documentos não saem do Matrícula 360°." />
      {(r.erro as ErroApi | null)?.codigo === 'PGRST202' ? <Vazio texto="Disponível após a migração 47 do banco." /> : <Estado carregando={r.carregando && !d} erro={r.erro} />}
      <Mensagem m={acao.mensagem} />
      {d && (
        <div className="space-y-4">
          <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
            <Kpi rotulo="Efetivadas (30 dias)" valor={String(d.indicadores.efetivadas)} icone={GraduationCap} detalhe={`${d.indicadores.aguardando} aguardando a Vértice`} />
            <Kpi rotulo="Acolhidos na Vértice" valor={String(d.indicadores.acolhidos)} icone={UserCheck}
              detalhe={d.indicadores.efetivadas ? `${Math.round((100 * d.indicadores.acolhidos) / d.indicadores.efetivadas)}% das efetivadas` : 'sem efetivações no período'} destaque />
            <Kpi rotulo="Fato & Ordem" valor={String(d.indicadores.convites_confirmados)} icone={Link2} detalhe={`vinculados, de ${d.indicadores.convites} convite(s)`} />
            <Kpi rotulo="Pedem atenção" valor={String(d.indicadores.atencao)} icone={AlertTriangle} detalhe={`${d.indicadores.cancelados} cancelamento(s) avisados`} destaque={d.indicadores.atencao > 0} />
          </div>
          <Status d={d} />
          {d.pode_configurar && <Configuracao ies={ies!} d={d} enviando={acao.enviando} fazer={fazer} />}
          <Cartao titulo="Alunos enviados" icone={Send} acao={d.pode_configurar && d.config.ativo && reenviaveis.length > 0 ? (
            <button className="btn btn-sec btn-peq" disabled={acao.enviando}
              onClick={() => void fazer(async () => { const x = await api.reenviarAlunosVertice(ies!, [...new Set(reenviaveis.map((e) => e.oportunidade_id))]); return `${x.reenviados} aluno(s) reenviado(s) à Vértice.`; })}>
              <RefreshCcw className="h-3.5 w-3.5" aria-hidden />Reenviar os que pedem atenção</button>) : undefined}>
            <div className="mb-3 flex flex-wrap gap-1">{FILTROS.map(([k, t]) => (
              <button key={k} className={`btn btn-peq ${filtro === k ? '' : 'btn-fantasma'}`} aria-pressed={filtro === k} onClick={() => setFiltro(k)}>{t}</button>))}</div>
            {!d.eventos.length ? <Vazio texto="Nenhum aluno neste filtro." detalhe={d.config.ativo ? 'Cada matrícula efetivada aparece aqui na hora.' : 'Com a ponte desligada, nada é registrado.'} /> : (
              <div className="overflow-x-auto">
                <table className="tabela">
                  <thead><tr><th>Aluno</th><th>Evento</th><th>Situação</th><th>Fato & Ordem</th></tr></thead>
                  <tbody>{d.eventos.map((e) => {
                    const st = situacaoEvento(e);
                    return (
                      <tr key={e.id}>
                        <td>
                          <button className="font-medium text-tec hover:underline" onClick={() => abrirDetalhe(e.oportunidade_id)}>{e.nome}</button>
                          {e.curso && <p className="text-xs text-suave">{e.curso}{e.codigo_vertice ? ` · Vértice ${e.codigo_vertice}` : ' · sem código da Vértice'}</p>}
                          {e.tipo === 'efetivada' && !e.tem_cpf && <p className="text-xs text-alerta">Sem CPF no cadastro</p>}
                        </td>
                        <td>
                          <p>{TIPO[e.tipo]}</p>
                          <p className="text-xs text-suave">{dataHora(e.criado_em)}{ORIGEM[e.origem] ? ` · ${ORIGEM[e.origem]}` : ''}</p>
                          {e.campos.length > 0 && <p className="text-xs text-suave">{e.campos.map((c) => CAMPOS[c] ?? c).join(', ')}</p>}
                        </td>
                        <td><Chip tipo={st.tipo}>{st.texto}</Chip>{e.lido_em && <p className="mt-0.5 text-xs text-suave">lido {dataHora(e.lido_em)}</p>}</td>
                        <td>{e.convite_fo ? <Chip tipo={e.convite_fo === 'confirmado' ? 'ok' : e.convite_fo === 'recusado' ? 'erro' : 'pend'}>{CONVITE[e.convite_fo]}</Chip> : <span className="nota">—</span>}</td>
                      </tr>);
                  })}</tbody>
                </table>
              </div>)}
          </Cartao>
        </div>)}
    </>
  );
}

function Status({ d }: { d: Dados }) {
  const c = d.config;
  if (c.ativo) return (
    <Aviso>
      Ponte ligada desde {dataHora(c.ativado_em)}. {c.chave ? (c.ultima_leitura ? `Última leitura da Vértice: ${dataHora(c.ultima_leitura)}.` : 'A Vértice ainda não leu nenhum aluno.') : 'Falta criar a chave de integração "Alunos matriculados para a Vértice" em Agente comercial e integrações.'}
      {' '}Compartilhamento declarado coberto pelo contrato por {c.contrato_declarado_por ?? '—'} em {dataHora(c.contrato_declarado_em)}.
    </Aviso>);
  return <Aviso>Ponte desligada: nenhuma matrícula é registrada para a Vértice. {d.demonstracao ? 'Ambiente de demonstração com alunos fictícios.' : 'O gestor liga a ponte depois de corresponder os cursos e declarar que o contrato com a Vértice cobre o compartilhamento.'}</Aviso>;
}

function Configuracao({ ies, d, enviando, fazer }: { ies: number; d: Dados; enviando: boolean; fazer: Fazer }) {
  const [cod, setCod] = useState<Record<number, string>>(() => Object.fromEntries((d.cursos ?? []).map((c) => [c.id, c.codigo_vertice ?? ''])));
  const [declaro, setDeclaro] = useState(false);
  const [incluir, setIncluir] = useState(false);
  const [desde, setDesde] = useState(() => new Date(Date.now() - 7 * 86400000).toISOString().slice(0, 10));
  const cursos = d.cursos ?? [];
  const alterados = cursos.filter((c) => (c.codigo_vertice ?? '') !== (cod[c.id] ?? '').trim()).map((c) => ({ id: c.id, codigo: (cod[c.id] ?? '').trim() || null }));
  const semCodigo = cursos.filter((c) => !(cod[c.id] ?? '').trim()).length;
  const declarado = !!d.config.contrato_declarado_em;
  return (
    <Cartao titulo="Configuração" icone={Settings}>
      <div className="space-y-4">
        <div>
          <p className="text-sm font-medium">Correspondência de cursos</p>
          <p className="nota mb-2">Código do curso na Vértice (campo “código” do curso lá). Aluno de curso sem código chega à Vértice como pendente.</p>
          {!cursos.length ? <p className="nota">Nenhum curso cadastrado.</p> : (
            <div className="grid gap-2 sm:grid-cols-2">{cursos.map((c) => (
              <Campo key={c.id} rotulo={`${c.nome} — ${c.campus}`}>
                <input className="campo" value={cod[c.id] ?? ''} maxLength={40} placeholder="ex.: DIR-N"
                  onChange={(e) => setCod((x) => ({ ...x, [c.id]: e.target.value }))} />
              </Campo>))}</div>)}
          <div className="mt-2 flex flex-wrap items-center gap-2">
            <button className="btn btn-sec btn-peq" disabled={enviando || !alterados.length}
              onClick={() => void fazer(async () => { await api.configurarAlunosVertice(ies, { cursos: alterados }); return `${alterados.length} curso(s) atualizado(s).`; })}>Salvar códigos</button>
            {semCodigo > 0 && <span className="nota">{semCodigo} curso(s) sem código.</span>}
          </div>
        </div>
        <div className="rounded-lg border border-linha p-3 text-sm">
          {d.config.ativo ? (
            <div className="flex flex-wrap items-center justify-between gap-2">
              <p className="flex items-center gap-1.5 font-medium"><CheckCircle2 className="h-4 w-4 text-ok" aria-hidden />Ponte ligada</p>
              <button className="btn btn-fantasma btn-peq" disabled={enviando}
                onClick={() => void fazer(async () => { await api.configurarAlunosVertice(ies, { ativo: false }); return 'Ponte desligada: novas matrículas não vão mais para a Vértice.'; })}>Desligar</button>
            </div>
          ) : (
            <div className="space-y-2">
              {!declarado && (
                <label className="flex items-start gap-2">
                  <input type="checkbox" className="mt-0.5" checked={declaro} onChange={(e) => setDeclaro(e.target.checked)} />
                  <span>Declaro que o contrato da instituição com a Vértice cobre o compartilhamento de nome, CPF, e-mail, celular, curso e número de matrícula dos alunos matriculados, para acolhida e acesso aos serviços acadêmicos. <span className="text-suave">[Não verificado: cláusula a validar com o jurídico e o encarregado de dados.]</span></span>
                </label>)}
              <label className="flex items-center gap-2">
                <input type="checkbox" checked={incluir} onChange={(e) => setIncluir(e.target.checked)} />Incluir também as matrículas efetivadas desde
                <input type="date" className="campo w-auto" value={desde} disabled={!incluir} onChange={(e) => setDesde(e.target.value)} aria-label="Data inicial" />
                <span className="nota">(até 180 dias)</span>
              </label>
              <button className="btn" disabled={enviando || d.demonstracao || (!declarado && !declaro)}
                onClick={() => void fazer(async () => {
                  const x = await api.configurarAlunosVertice(ies, { ativo: true, declaracao_contrato: declaro || undefined, incluir_desde: incluir ? desde : undefined });
                  return `Ponte ligada.${x.incluidos ? ` ${x.incluidos} matrícula(s) anterior(es) incluída(s).` : ''} Crie a chave de integração para a Vértice, se ainda não existir.`;
                })}><Send className="h-3.5 w-3.5" aria-hidden />Ligar a ponte</button>
              {d.demonstracao && <p className="nota">Ambiente de demonstração: a ponte não é ligada.</p>}
            </div>)}
          <p className="nota mt-2">Vão para a Vértice só: nome, CPF, e-mail, celular, preferência de contato, curso, coorte, número de matrícula, data da efetivação e se é menor de idade. Documentos, endereço e dados do representante legal ficam aqui.</p>
        </div>
      </div>
    </Cartao>
  );
}
