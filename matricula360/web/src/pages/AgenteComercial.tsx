import { Bot, Copy, FileText, KeyRound, Power } from 'lucide-react';
import { useState } from 'react';
import { useSessao } from '../components/Layout';
import { Aviso, Campo, Cartao, Chip, Estado, Kpi, Mensagem, Titulo, Vazio } from '../components/ui';
import { api } from '../lib/api';
import { dataHora, rotulo } from '../lib/formato';
import { useAcao, useCarregar } from '../lib/hooks';
import type { ErroApi } from '../lib/supabase';
import type { Agente } from '../lib/tipos';

// Campos da ficha oficial do curso (Playbook §33). O agente só afirma o que estiver aqui.
export const CAMPOS_FICHA: { chave: string; rotulo: string; dica: string }[] = [
  { chave: 'duracao', rotulo: 'Duração', dica: 'Ex.: 10 semestres' },
  { chave: 'carga_horaria', rotulo: 'Carga horária', dica: 'Ex.: 3.700 horas' },
  { chave: 'requisitos', rotulo: 'Requisitos de ingresso', dica: 'Ex.: ensino médio completo; para a pós, graduação concluída' },
  { chave: 'rotina', rotulo: 'Rotina e formato', dica: 'Dias e horários, atividades presenciais obrigatórias, polo' },
  { chave: 'diferenciais', rotulo: 'Diferenciais comprovados', dica: 'Laboratórios, práticas, plataforma, apenas o que pode ser demonstrado' },
  { chave: 'situacao_regulatoria', rotulo: 'Situação regulatória', dica: 'Ato de autorização ou reconhecimento' },
  { chave: 'custos_adicionais', rotulo: 'Custos adicionais', dica: 'Taxa de matrícula, materiais, outros' },
  { chave: 'condicao_vigente', rotulo: 'Condição comercial vigente', dica: 'Campanha em vigor e validade real' },
  { chave: 'inicio', rotulo: 'Início das aulas', dica: 'Data prevista' },
  { chave: 'observacoes', rotulo: 'Observações para o atendimento', dica: 'O que o agente deve transferir para a equipe' },
];
const OPERACOES: Record<string, string> = { lead: 'leads recebidos', ofertas: 'consultas à oferta', localizar: 'localizações', situacao: 'consultas de situação',
  proposta: 'propostas', fechar: 'fechamentos e links', registrar: 'registros de conversa', fila: 'leituras da fila', eventos: 'leituras de eventos', indicadores: 'leituras de indicadores pela Vértice', vertice_alunos: 'leituras de alunos pela Vértice', vertice_alunos_resultado: 'resultados da acolhida na Vértice',
  wa_receber: 'mensagens recebidas no WhatsApp', wa_saida: 'lotes de envio do WhatsApp', wa_status: 'status do WhatsApp' };

// Agente comercial e integrações (migração 37): chaves, autonomia, formalização, pontuação e ficha dos cursos.
export function AgenteComercial() {
  const { ies } = useSessao();
  const [recarga, setRecarga] = useState(0);
  const r = useCarregar(() => api.agente(ies!), [ies, recarga]);
  const acao = useAcao();
  const fazer = (fn: () => Promise<string>) => acao.executar(async () => { const t = await fn(); setRecarga((n) => n + 1); return t; });
  const d = r.dados;
  return (
    <>
      <Titulo titulo="Agente comercial e integrações" subtitulo="O agente de IA e o RD Station trabalham por chave de integração, dentro dos limites que o sistema aplica." />
      {(r.erro as ErroApi | null)?.codigo === 'PGRST202' ? <Vazio texto="Disponível após a migração 37 do banco." /> : <Estado carregando={r.carregando && !d} erro={r.erro} />}
      <Mensagem m={acao.mensagem} />
      {d && <Conteudo d={d} ies={ies!} fazer={fazer} enviando={acao.enviando} />}
    </>
  );
}

function Conteudo({ d, ies, fazer, enviando }: { d: Agente; ies: number; fazer: (fn: () => Promise<string>) => void; enviando: boolean }) {
  const [aut, setAut] = useState(d.agente_desconto_max_pct == null ? '' : String(d.agente_desconto_max_pct));
  const [nome, setNome] = useState(''); const [esc, setEsc] = useState<string[]>(['agente']);
  const [nova, setNova] = useState<string | null>(null);
  const [curso, setCurso] = useState<number | null>(d.cursos[0]?.id ?? null);
  const c = d.cursos.find((x) => x.id === curso);
  const [ficha, setFicha] = useState<Record<string, string>>(c?.ficha ?? {});
  const escolherCurso = (id: number) => { setCurso(id); setFicha(d.cursos.find((x) => x.id === id)?.ficha ?? {}); };
  const ativas = d.chaves.filter((k) => !k.revogada_em);
  return (
    <div className="space-y-4">
      <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <Kpi rotulo="Agente" valor={d.agente_ativo ? 'Ligado' : 'Desligado'} icone={Power} destaque={d.agente_ativo} />
        <Kpi rotulo="Conversas registradas (7 dias)" valor={String(d.conversas_7d)} icone={Bot} />
        <Kpi rotulo="Transferências para a equipe em aberto" valor={String(d.transferencias_abertas)} />
        <Kpi rotulo="Propostas do agente (7 dias)" valor={String(d.propostas_agente_7d.total)} detalhe={`${d.propostas_agente_7d.acima_da_autonomia} acima da autonomia (decisão humana)`} />
      </div>

      <Cartao titulo="Funcionamento" icone={Bot}>
        <div className="grid gap-3 md:grid-cols-2">
          <div>
            <p className="text-sm">Desligar o agente bloqueia a interface dele na hora; os leads continuam entrando e a equipe assume.</p>
            <button className={`btn btn-peq mt-2 ${d.agente_ativo ? 'btn-sec' : ''}`} disabled={enviando}
              onClick={() => { if (!d.agente_ativo || window.confirm('Desligar o agente agora? A equipe passa a atender todos os candidatos.'))
                fazer(async () => { await api.configurarAgente(ies, { agente_ativo: !d.agente_ativo }); return d.agente_ativo ? 'Agente desligado.' : 'Agente ligado.'; }); }}>
              <Power className="h-3.5 w-3.5" aria-hidden />{d.agente_ativo ? 'Desligar o agente' : 'Ligar o agente'}</button>
          </div>
          <form className="flex flex-wrap items-end gap-2" onSubmit={(e) => { e.preventDefault(); fazer(async () => {
            await api.configurarAgente(ies, { agente_desconto_max_pct: aut === '' ? null : Number(aut) }); return 'Autonomia do agente salva.'; }); }}>
            <Campo rotulo="Autonomia de desconto do agente (%)"><input className="campo w-32" type="number" min={0} max={100} step="0.5" value={aut} placeholder="igual ao curso" onChange={(e) => setAut(e.target.value)} /></Campo>
            <button className="btn btn-sec btn-peq" disabled={enviando}>Salvar</button>
            <p className="nota w-full">Vazio = o mesmo limite do consultor em cada curso. O sistema usa sempre o menor dos dois; acima disso a proposta vira pedido para a coordenação (Playbook §41).</p>
          </form>
          <Campo rotulo="Formalização da matrícula">
            <select className="campo" value={d.formalizacao} disabled={enviando} onChange={(e) => fazer(async () => { await api.configurarAgente(ies, { formalizacao: e.target.value }); return 'Formalização alterada.'; })}>
              <option value="contrato_online">Contrato aceito online no portal</option>
              <option value="pre_matricula">Pré-matrícula no portal; contrato formalizado pela equipe</option>
            </select>
          </Campo>
          <Campo rotulo="Pontuação dos leads">
            <select className="campo" value={d.modelo_score} disabled={enviando} onChange={(e) => fazer(async () => { await api.configurarAgente(ies, { modelo_score: e.target.value }); return 'Modelo de pontuação alterado.'; })}>
              <option value="score-v1">Modelo do sistema (etapa e atividade)</option>
              <option value="playbook-2027">Playbook comercial (§8: quente, morno, frio)</option>
            </select>
          </Campo>
        </div>
        {d.formalizacao === 'pre_matricula' && <Aviso>Na pré-matrícula, o texto publicado em Integrações e dados → Contrato é o termo de confirmação da pré-matrícula. Ele não substitui o contrato educacional, e a efetivação exige o registro no sistema acadêmico e o contrato assinado (fila de Registro acadêmico).</Aviso>}
      </Cartao>

      <Cartao titulo="Chaves de integração" icone={KeyRound}>
        {nova && (
          <div className="mb-3 rounded-lg border border-alerta/40 bg-alerta/5 p-3 text-sm" role="status">
            <p className="font-medium">Copie a chave agora: ela não será mostrada de novo.</p>
            <code className="mt-1 block break-all text-xs">{nova}</code>
            <button className="btn btn-sec btn-peq mt-2" onClick={() => { void navigator.clipboard?.writeText(nova); }}><Copy className="h-3.5 w-3.5" aria-hidden />Copiar</button>
            <button className="btn btn-fantasma btn-peq mt-2 ml-2" onClick={() => setNova(null)}>Já guardei</button>
          </div>)}
        {!d.chaves.length ? <Vazio texto="Nenhuma chave criada." detalhe="Crie uma chave para o RD Station (leads) e outra para o agente." /> : (
          <div className="tabela" tabIndex={0} role="region" aria-label="Chaves de integração"><table>
            <thead><tr><th>Nome</th><th>Escopo</th><th>Prefixo</th><th>Último uso</th><th>Chamadas 24 h</th><th></th></tr></thead>
            <tbody>{d.chaves.map((k) => (
              <tr key={k.id}>
                <td><span className={k.revogada_em ? 'line-through' : ''}>{k.nome}</span><span className="nota block">criada {dataHora(k.criado_em)}{k.criado_por ? ` por ${k.criado_por}` : ''}</span></td>
                <td>{k.escopos.map((e) => <Chip key={e} tipo="tec">{({ leads: 'entrada de leads', agente: 'agente', envio: 'envio', conversoes: 'conversões', indicadores: 'indicadores (Vértice)', whatsapp: 'WhatsApp (canal)', vertice_alunos: 'alunos (Vértice)' } as Record<string, string>)[e] ?? e}</Chip>)}</td>
                <td><code className="text-xs">{k.prefixo}…</code></td>
                <td>{k.ultimo_uso_em ? dataHora(k.ultimo_uso_em) : 'nunca'}</td>
                <td>{k.chamadas_24h}</td>
                <td>{k.revogada_em ? <Chip>revogada</Chip> : <button className="btn btn-fantasma btn-peq" disabled={enviando}
                  onClick={() => { if (window.confirm(`Revogar a chave "${k.nome}"? A integração que a usa para de funcionar na hora.`)) fazer(async () => { await api.revogarChave(k.id); return 'Chave revogada.'; }); }}>Revogar</button>}</td>
              </tr>))}</tbody></table></div>)}
        <form className="mt-3 flex flex-wrap items-end gap-3" onSubmit={(e) => { e.preventDefault(); fazer(async () => {
          const x = await api.criarChave(ies, nome, esc); setNova(x.chave); setNome(''); return 'Chave criada.'; }); }}>
          <Campo rotulo="Nome da chave"><input className="campo" required minLength={3} maxLength={80} value={nome} placeholder="Ex.: RD Station, Agente Talos" onChange={(e) => setNome(e.target.value)} /></Campo>
          <fieldset className="flex flex-wrap gap-3 text-sm"><legend className="sr-only">Escopos</legend>
            {([['leads', 'Entrada de leads'], ['agente', 'Agente comercial'], ['envio', 'Envio de mensagens'], ['conversoes', 'Conversões para anúncios'], ['whatsapp', 'Canal WhatsApp (Edge Functions)'], ['indicadores', 'Indicadores para a Vértice'], ['vertice_alunos', 'Alunos matriculados para a Vértice (dados pessoais)']] as const).map(([v, t]) => (
              <label key={v} className="flex items-center gap-1"><input type="checkbox" checked={esc.includes(v)}
                onChange={(e) => setEsc(!e.target.checked ? esc.filter((x) => x !== v) : v === 'indicadores' || v === 'vertice_alunos' ? [v] : [...esc.filter((x) => x !== 'indicadores' && x !== 'vertice_alunos'), v])} />{t}</label>))}
          </fieldset>
          <button className="btn btn-peq" disabled={enviando || !esc.length || ativas.length >= 10}>Criar chave</button>
        </form>
        {Object.keys(d.uso_24h).length > 0 && <p className="nota mt-2">Últimas 24 h: {Object.entries(d.uso_24h).map(([k, v]) => `${v} ${OPERACOES[k] ?? k}`).join(' · ')}</p>}
        <p className="nota mt-2">A chave "Indicadores para a Vértice" só lê números agregados por coorte e curso (leads, inscritos, matrículas, ingressantes, meta, conversão, custos e NPS com no mínimo 5 respostas). Nenhum dado pessoal sai por ela, e ela não aceita outro escopo. Revogue a chave para cortar o envio.</p>
        <p className="nota mt-1">A documentação para o integrador (n8n, RD Station, Talos ou RD Conversas) está em docs/unitop/API-INTEGRACAO.md.</p>
      </Cartao>

      <Cartao titulo="Ficha oficial dos cursos" icone={FileText}>
        <p className="text-sm">É a base que o agente consulta. Se a informação não estiver aqui, ele diz que vai verificar e transfere para a equipe (Playbook §33 e §56).</p>
        {!d.cursos.length ? <Vazio texto="Nenhum curso cadastrado." /> : (<>
          <Campo rotulo="Curso" className="mt-2"><select className="campo max-w-md" value={curso ?? ''} onChange={(e) => escolherCurso(Number(e.target.value))}>
            {d.cursos.map((x) => <option key={x.id} value={x.id}>{x.nome} · {rotulo(x.turno)} · {rotulo(x.modalidade)}{Object.keys(x.ficha).length ? '' : ' (sem ficha)'}</option>)}</select></Campo>
          {c && <p className="nota mt-1">Autonomia do agente neste curso: {c.autonomia_pct}% (limite do curso: {c.desconto_max_pct}%). {c.ficha_atualizada_em ? `Ficha atualizada em ${dataHora(c.ficha_atualizada_em)}.` : 'Ficha ainda não preenchida.'}</p>}
          <form className="mt-2 grid gap-2 md:grid-cols-2" onSubmit={(e) => { e.preventDefault(); if (curso) fazer(async () => { await api.salvarFichaCurso(curso, ficha); return 'Ficha do curso salva.'; }); }}>
            {CAMPOS_FICHA.map((f) => (
              <Campo key={f.chave} rotulo={f.rotulo}><textarea className="campo min-h-[4.5rem]" maxLength={1500} placeholder={f.dica} value={ficha[f.chave] ?? ''}
                onChange={(e) => setFicha({ ...ficha, [f.chave]: e.target.value })} /></Campo>))}
            <div className="md:col-span-2"><button className="btn btn-peq" disabled={enviando || !curso}>Salvar ficha</button></div>
          </form></>)}
      </Cartao>
    </div>
  );
}
