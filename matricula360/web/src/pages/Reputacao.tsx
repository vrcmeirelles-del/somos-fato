import { AlertTriangle, Settings2, Star } from 'lucide-react';
import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { useSessao } from '../components/Layout';
import { Aviso, Campo, Cartao, Chip, Estado, Kpi, Mensagem, Titulo, Vazio } from '../components/ui';
import { api } from '../lib/api';
import { dataHora } from '../lib/formato';
import { useAcao, useCarregar } from '../lib/hooks';
import type { ErroApi } from '../lib/supabase';
import type { Reputacao } from '../lib/tipos';

const pct = (n: number, t: number) => (t ? `${Math.round((100 * n) / t)}%` : '—');

// Reputação online: quem responde à pesquisa (aluno ou ingressante) recebe o convite para avaliar no Google, qualquer que seja a nota.
// Nota baixa não deixa de ser convidada: ela abre um atendimento (caso ou tarefa) para resolver o problema de verdade.
export function ReputacaoOnline({ abrirDetalhe }: { abrirDetalhe: (id: number) => void }) {
  const { ies } = useSessao();
  const [recarga, setRecarga] = useState(0);
  const r = useCarregar(() => api.reputacao(ies!), [ies, recarga]);
  const acao = useAcao();
  const fazer = (fn: () => Promise<string>) => acao.executar(async () => { const t = await fn(); setRecarga((n) => n + 1); return t; });
  const d = r.dados;
  const u = d?.ultimos_90d;
  const notas = u ? u.promotores + u.neutros + u.detratores : 0;
  return (
    <>
      <Titulo titulo="Reputação online" subtitulo="Convite para avaliar no Google a quem respondeu à pesquisa, sem filtrar pela nota; nota baixa vira atendimento." />
      {(r.erro as ErroApi | null)?.codigo === 'PGRST202' ? <Vazio texto="Disponível após a migração 41 do banco." /> : <Estado carregando={r.carregando && !d} erro={r.erro} />}
      <Mensagem m={acao.mensagem} />
      {d && u && (
        <div className="space-y-4">
          <Aviso>
            O convite vai a todas as notas, de 0 a 10. Pedir avaliação só a quem está satisfeito (filtro por nota) contraria as regras de avaliações do Google e pode
            levar à remoção das avaliações [Não verificado: conferir a política vigente do Google]. Nunca ofereça desconto, brinde ou vantagem em troca de avaliação.
          </Aviso>
          {!d.avaliacao_link && <Aviso>Sem link de avaliação configurado: ninguém é convidado, mas as notas baixas já abrem atendimento.</Aviso>}
          {!d.automacao_ativa && <Aviso>A regra "Reputação online" está desligada em Automações.</Aviso>}
          <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
            <Kpi rotulo="Respostas processadas (90 dias)" valor={String(u.respostas)} icone={Star} />
            <Kpi rotulo="Convites para avaliar" valor={String(u.convites)} detalhe={u.sem_link || u.bloqueados ? `${u.sem_link} sem link · ${u.bloqueados} bloqueados por canal ou descadastro` : 'um por pessoa a cada 180 dias'} />
            <Kpi rotulo="NPS das respostas" valor={notas ? String(Math.round((100 * (u.promotores - u.detratores)) / notas)) : '—'}
              detalhe={`${pct(u.promotores, notas)} promotores · ${pct(u.neutros, notas)} neutros · ${pct(u.detratores, notas)} detratores`} />
            <Kpi rotulo="Notas baixas com atendimento" valor={String(u.alertas)} destaque={d.alertas_abertos.length > 0} detalhe={`${d.alertas_abertos.length} ainda em aberto`} />
          </div>
          <Cartao titulo="Notas baixas em aberto" icone={AlertTriangle}>
            {!d.alertas_abertos.length ? <Vazio texto="Nenhuma nota baixa aguardando atendimento." /> : (
              <div className="tabela" tabIndex={0} role="region" aria-label="Notas baixas em aberto"><table>
                <thead><tr><th>Oportunidade</th><th>Nota</th><th>Atendimento</th><th>Recebida em</th></tr></thead>
                <tbody>{d.alertas_abertos.map((a) => (
                  <tr key={`${a.oportunidade_id}-${a.em}`}>
                    <td><button className="font-medium text-tec hover:underline" onClick={() => abrirDetalhe(a.oportunidade_id)}>Abrir ficha #{a.oportunidade_id}</button></td>
                    <td><Chip tipo={a.nps <= 4 ? 'erro' : 'pend'}>{a.nps}</Chip></td>
                    <td>{a.tipo === 'caso' ? <Link className="text-tec hover:underline" to={`/ies/${ies}/sucesso`}>Caso em Sucesso do aluno</Link> : 'Tarefa para o responsável'}</td>
                    <td>{dataHora(a.em)}</td>
                  </tr>))}</tbody>
              </table></div>)}
            <p className="nota mt-2">Aluno ou ingressante com nota baixa vira caso de prioridade alta; candidato em negociação vira tarefa de contato para o responsável. Use os scripts "Reclamação pública" e "Ameaça de avaliação" na área de scripts.</p>
          </Cartao>
          <Config d={d} fazer={fazer} enviando={acao.enviando} />
        </div>)}
    </>
  );
}

function Config({ d, fazer, enviando }: { d: Reputacao; fazer: (fn: () => Promise<string>) => Promise<void>; enviando: boolean }) {
  const { ies } = useSessao();
  const [f, setF] = useState({ link: d.avaliacao_link ?? '', canal: d.avaliacao_canal, texto: d.avaliacao_texto, nota: d.avaliacao_nota_alerta });
  useEffect(() => { setF({ link: d.avaliacao_link ?? '', canal: d.avaliacao_canal, texto: d.avaliacao_texto, nota: d.avaliacao_nota_alerta }); }, [d]);
  const faltam = ['{{link_avaliacao}}', '{{descadastro}}'].filter((v) => !f.texto.includes(v));
  const linkOk = !f.link.trim() || /^https:\/\/\S{8,}$/.test(f.link.trim());
  if (!d.pode_gerir) return (
    <Cartao titulo="Configuração" icone={Settings2}>
      <p className="text-sm">Link de avaliação: {d.avaliacao_link ? <a className="text-tec hover:underline" href={d.avaliacao_link} target="_blank" rel="noreferrer">{d.avaliacao_link}</a> : 'não configurado'}.
        Canal: {d.avaliacao_canal === 'email' ? 'e-mail' : 'WhatsApp'}. Alerta para notas até {d.avaliacao_nota_alerta}.</p>
      <p className="nota mt-1">Só o gestor altera esta configuração.</p>
    </Cartao>);
  return (
    <Cartao titulo="Configuração" icone={Settings2}>
      <form className="space-y-3" onSubmit={(e) => { e.preventDefault(); void fazer(async () => {
        await api.configurarReputacao(ies!, { avaliacao_link: f.link.trim(), avaliacao_canal: f.canal, avaliacao_texto: f.texto, avaliacao_nota_alerta: f.nota });
        return 'Configuração da reputação salva.'; }); }}>
        <Campo rotulo="Link para avaliar no Google (perfil da empresa)">
          <input className="campo" type="url" placeholder="https://g.page/r/…/review" value={f.link} maxLength={300} onChange={(e) => setF({ ...f, link: e.target.value })} aria-invalid={!linkOk} />
        </Campo>
        {!linkOk && <p className="nota text-erro">O link deve começar com https://.</p>}
        <p className="nota">Copie o link "Pedir avaliações" no painel do Perfil da Empresa no Google. Deixe vazio para pausar os convites.</p>
        <div className="flex flex-wrap items-end gap-3">
          <Campo rotulo="Canal do convite">
            <select className="campo" value={f.canal} onChange={(e) => setF({ ...f, canal: e.target.value as 'whatsapp' | 'email' })}>
              <option value="whatsapp">WhatsApp</option><option value="email">E-mail</option></select>
          </Campo>
          <Campo rotulo="Abrir atendimento para notas até">
            <select className="campo" value={f.nota} onChange={(e) => setF({ ...f, nota: Number(e.target.value) })}>
              {[...Array(10).keys()].map((n) => <option key={n} value={n}>{n}</option>)}</select>
          </Campo>
        </div>
        <Campo rotulo="Texto do convite">
          <textarea className="campo" rows={5} maxLength={1000} value={f.texto} onChange={(e) => setF({ ...f, texto: e.target.value })} />
        </Campo>
        <p className="nota">Variáveis: {'{{nome}}'}, {'{{instituicao}}'}, {'{{link_avaliacao}}'} e {'{{descadastro}}'} (as duas últimas são obrigatórias). O texto é igual para todas as notas.</p>
        {faltam.length > 0 && <p className="nota text-erro">Falta no texto: {faltam.join(' e ')}.</p>}
        <button className="btn btn-peq" disabled={enviando || faltam.length > 0 || !linkOk}>Salvar configuração</button>
      </form>
    </Cartao>
  );
}
