import { useState } from 'react';
import { useSessao } from './Layout';
import { Campo, Cartao, Chip, Estado, Mensagem, Vazio } from './ui';
import { api } from '../lib/api';
import { paraCsv, rotulo } from '../lib/formato';
import { useAcao, useCarregar } from '../lib/hooks';
import type { ErroApi } from '../lib/supabase';
import type { Formulario } from '../lib/tipos';

export function TurmasIngresso({ formularios, versao }: { formularios: Formulario[]; versao: number }) {
  const { ies, estrutura } = useSessao();
  const [coorte, setCoorte] = useState(estrutura?.coortes[0] ?? '');
  const [f, setF] = useState({ nome: '', curso: '', vagas: '' });
  const [links, setLinks] = useState<Record<number, string>>({});
  const [edicao, setEdicao] = useState<Record<number, string>>({});
  const acao = useAcao();
  const [slug,setSlug] = useState('');
  const vitrine = useCarregar(() => ies ? api.configVitrineIngresso(ies) : Promise.resolve(null), [ies]);
  const salvarVitrine = (s: string | null) => void acao.executar(async () => {
    await api.configVitrineIngresso(ies!,{ slug:s }); await vitrine.recarregar(); setSlug('');
    return s ? 'Vitrine ativada. Formulários sem campanha aparecem quando têm turmas disponíveis.' : 'Vitrine desativada. Links de campanha não foram alterados.';
  });
  const t = useCarregar(() => ies && /^\d{4}\.[12]$/.test(coorte) ? api.turmasIngresso(ies, coorte) : Promise.resolve(null), [ies, coorte, versao]);
  const fazer = (fn: () => Promise<string>) => void acao.executar(async () => { const mensagem = await fn(); await t.recarregar(); return mensagem; });
  const semMigracao = (t.erro as ErroApi | null)?.codigo === 'PGRST202';
  return <Cartao titulo="Portal de ingresso: turmas e ofertas">
    <p className="nota mb-3">Uma turma pode receber inscrições de mais de uma campanha sem duplicar suas vagas. Uma candidatura só ocupa vaga quando o ingresso é confirmado.</p>
    <Campo rotulo="Período das ofertas"><input aria-label="Período das ofertas" className="campo max-w-40" placeholder="2027.1" pattern="\d{4}\.[12]" value={coorte} onChange={e => setCoorte(e.target.value)} /></Campo>
    <Mensagem m={acao.mensagem} />
    {vitrine.dados && !vitrine.erro && <div className="mt-3 rounded-lg border border-linha p-3">
      <p className="font-medium">Vitrine pública da instituição</p>
      <p className="nota">Mostra ofertas de formulários ativos sem campanha. Use os links específicos abaixo para atribuir matrículas às campanhas.</p>
      {vitrine.dados.slug && <div className="my-2 flex flex-wrap items-center gap-2">
        <a href={`/ingresso/${vitrine.dados.slug}`} className="text-tec underline" target="_blank" rel="noopener noreferrer">Abrir vitrine</a>
        <button className="btn btn-peq btn-sec" type="button" disabled={acao.enviando} onClick={() => salvarVitrine(null)}>Desativar vitrine</button>
      </div>}
      {!vitrine.dados.slug && <form className="mt-2 flex flex-wrap items-end gap-2" onSubmit={e=>{ e.preventDefault(); salvarVitrine(slug); }}>
        <Campo rotulo="Endereço da vitrine"><input className="campo" required pattern="[a-z0-9][a-z0-9\-]{3,60}" value={slug} onChange={e=>setSlug(e.target.value.toLowerCase())} placeholder="nome-da-faculdade" /></Campo>
        <button className="btn btn-peq" disabled={acao.enviando}>Ativar vitrine</button>
      </form>}
    </div>}
    {semMigracao ? <Vazio texto="Turmas e ofertas ainda não ativadas neste ambiente." /> : <Estado carregando={t.carregando} erro={t.erro} />}
    {!t.carregando && !t.erro && t.dados && <>
      <form className="my-4 flex flex-wrap items-end gap-2" onSubmit={e => { e.preventDefault(); fazer(async () => {
        await api.salvarTurmaIngresso(ies!, { nome: f.nome.trim(), curso: Number(f.curso), vagas: Number(f.vagas), coorte });
        setF({ nome: '', curso: '', vagas: '' }); return 'Turma criada. Vincule a um formulário para abrir a oferta pública.';
      }); }}>
        <Campo rotulo="Curso da turma"><select className="campo" required value={f.curso} onChange={e => setF({ ...f, curso: e.target.value })}>
          <option value="">Selecione…</option>{estrutura?.cursos.map(c => <option value={c.id} key={c.id}>{c.nome} · {rotulo(c.turno)} · {c.campus ?? ''}</option>)}
        </select></Campo>
        <Campo rotulo="Nome da turma"><input className="campo" required minLength={2} maxLength={80} value={f.nome} onChange={e => setF({ ...f, nome: e.target.value })} /></Campo>
        <Campo rotulo="Vagas da turma"><input className="campo w-24" type="number" min={1} max={10000} required value={f.vagas} onChange={e => setF({ ...f, vagas: e.target.value })} /></Campo>
        <button className="btn" disabled={acao.enviando}>Criar turma</button>
      </form>
      {!t.dados.length && <Vazio texto="Nenhuma turma de ingresso neste período." />}
      {t.dados.map(x => <article key={x.id} className="my-2 rounded-lg border border-linha p-3">
        <div className="flex flex-wrap items-center gap-2"><h3 className="font-semibold">{x.curso} · {x.nome}</h3><Chip>{x.aberta ? 'Aceita candidaturas' : 'Captação fechada'}</Chip>
          <Chip tipo={x.ocupadas === x.vagas ? 'pend' : 'tec'}>{x.ocupadas} / {x.vagas} confirmadas</Chip></div>
        <p className="nota">{x.campus} · {rotulo(x.turno)} · {rotulo(x.modalidade)}</p>
        <p className="mt-1 text-sm">{Object.entries(x.etapas).map(([k, n]) => `${rotulo(k)}: ${n}`).join(' · ') || 'Sem candidaturas'}</p>
        <p className="nota">{x.campanhas.length ? x.campanhas.map(c => `${c.nome}: ${c.confirmados}`).join(' · ') : 'Sem ingresso confirmado para atribuir a campanha.'}</p>
        <div className="mt-2 flex flex-wrap items-end gap-2">
          <Campo rotulo="Páginas de campanha"><select className="campo" value={links[x.id] ?? ''} onChange={e => setLinks({ ...links, [x.id]: e.target.value })}>
            <option value="">Selecione…</option>{formularios.filter(f => f.coorte === x.coorte && f.cursos.includes(x.curso_id) && !x.formularios.includes(f.id)).map(f => <option key={f.id} value={f.id}>{f.titulo}</option>)}
          </select></Campo>
          <button className="btn btn-sec btn-peq" disabled={!links[x.id] || acao.enviando} onClick={() => fazer(async () => { await api.vincularTurmaFormulario(ies!, Number(links[x.id]), x.id);
            setLinks(l => ({ ...l, [x.id]: '' })); return 'Oferta vinculada ao formulário.'; })}>Vincular oferta</button>
          <button className="btn btn-sec btn-peq" disabled={acao.enviando} onClick={() => fazer(async () => {
            await api.salvarTurmaIngresso(ies!, { id: x.id, curso: x.curso_id, coorte: x.coorte, nome: x.nome, vagas: x.vagas, aberta: !x.aberta });
            return x.aberta ? 'Novas candidaturas fechadas. As existentes permanecem acessíveis.' : 'Novas candidaturas abertas.';
          })}>{x.aberta ? 'Fechar captação' : 'Reabrir captação'}</button>
          <Campo rotulo="Capacidade"><input aria-label={`Vagas de ${x.nome}`} type="number" min={Math.max(1,x.ocupadas)} max={10000} className="campo w-24"
            value={edicao[x.id] ?? x.vagas} onChange={e => setEdicao(p => ({...p,[x.id]:e.target.value}))} /></Campo>
          <button className="btn btn-sec btn-peq" disabled={acao.enviando || !edicao[x.id] || Number(edicao[x.id]) < Math.max(1,x.ocupadas) || Number(edicao[x.id]) > 10000} onClick={() => fazer(async () => {
            await api.salvarTurmaIngresso(ies!, { id:x.id, curso:x.curso_id, coorte:x.coorte,nome:x.nome,vagas:Number(edicao[x.id]),aberta:x.aberta });
            return 'Capacidade atualizada.';
          })}>Salvar vagas</button>
        </div>
        <ul className="mt-2 space-y-1 text-sm">
          {formularios.filter(f => x.formularios.includes(f.id)).map(f => <li key={f.id}>
            {f.ativo && x.aberta && x.ocupadas < x.vagas ? <a className="text-tec underline" href={`/f/${f.slug}?turma=${x.id}`} target="_blank" rel="noopener noreferrer">{f.titulo}: abrir link da turma</a>
              : <span>{f.titulo}: indisponível para novas candidaturas</span>}
          </li>)}
        </ul>
      </article>)}
      {!!t.dados.length && <button className="btn btn-sec mt-2" disabled={acao.enviando} onClick={() => void acao.executar(async () => {
        const itens = await api.exportarIngressosTurmas(ies!, coorte);
        if (!itens.length) return 'Ainda não há ingressos para exportar neste período.';
        const csv = paraCsv(itens.map(x => ({...x})), [['chave','Chave'],['turma_id','Turma'],['curso_id','Curso'],['periodo','Período'],['confirmado_em','Confirmação'],['cancelado_em','Cancelamento']]);
        const url = URL.createObjectURL(new Blob([csv], {type:'text/csv;charset=utf-8'}));
        const a = document.createElement('a'); a.href=url; a.download=`ingressos-turmas-${coorte}.csv`; a.click(); setTimeout(() => URL.revokeObjectURL(url),1000);
        return `${itens.length} registro(s) exportado(s). O arquivo não envia dados ao sistema acadêmico.`;
      })}>Exportar ingressos e cancelamentos</button>}
    </>}
  </Cartao>;
}
