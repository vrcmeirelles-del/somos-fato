import { BadgeCheck, Copy, Download, HandCoins, Link2, Loader2, LogOut, Scale, Settings, ShieldCheck, Store, UserPlus, Users, Wallet } from 'lucide-react';
import { useMemo, useState } from 'react';
import { useNavigate, useParams } from 'react-router-dom';
import { DoisFatores } from '../components/DoisFatores';
import { useSessao } from '../components/Layout';
import { Aviso, Campo, Cartao, Chip, Detalhes, Estado, Kpi, Mensagem, Titulo, Vazio } from '../components/ui';
import { api, publico } from '../lib/api';
import { conferirPagamento, csvComissoes, etapaVendedor, linkDoVendedor, situacaoComissao } from '../lib/comissoes';
import { baixarTexto } from '../lib/contrato';
import { centavos, dataHora, moeda, rotulo } from '../lib/formato';
import { useAcao, useCarregar } from '../lib/hooks';
import { origemDaUrl } from '../lib/origem';
import type { ErroApi } from '../lib/supabase';
import type { CategoriaComissao, Eu, PainelComissoes, PainelVendedor, ValoresComissao } from '../lib/tipos';
import { FormInscricao, InscricaoConcluida, Moldura } from './Publico';
import { NovaSenha } from './RedefinirSenha';

type Fazer = (fn: () => Promise<string>) => Promise<void>;
const CATEGORIAS: CategoriaComissao[] = ['pos', 'graduacao_presencial', 'graduacao_ead'];
const DOC: Record<string, 'ok' | 'pend' | 'erro' | 'tec' | undefined> = { aprovado: 'ok', enviado: 'tec', recusado: 'erro', pendente: 'pend' };
const ATRIB: Record<string, { texto: string; tipo?: 'ok' | 'pend' | 'erro' | 'tec' }> = {
  atribuida: { texto: 'seu', tipo: 'ok' }, disputa: { texto: 'em análise pelo gestor', tipo: 'pend' }, recusada: { texto: 'não atribuído', tipo: 'erro' } };
const copiar = (t: string) => void navigator.clipboard?.writeText(t);
const valorOuNd = (v: number | null | undefined) => (v == null ? 'não definido' : moeda(v));

// ---------------------------------------------------------------- link pessoal do vendedor (público, /m/:codigo)
export function LinkVendedorPublico() {
  const { codigo = '' } = useParams();
  const f = useCarregar(async () => { await publico.iniciar(); return publico.vendedor(codigo); }, [codigo]);
  const [fim, setFim] = useState<{ mensagem: string; portal?: string } | null>(null);
  const d = f.dados;
  if (f.erro) return <Moldura><p role="alert" className="text-erro">{f.erro.message}</p></Moldura>;
  if (!d) return <Moldura><p className="flex items-center gap-2 text-suave"><Loader2 className="h-4 w-4 animate-spin" aria-hidden />Carregando…</p></Moldura>;
  return (
    <Moldura instituicao={d.instituicao}>
      {fim ? <InscricaoConcluida fim={fim} /> : (<>
        <h1 className="text-2xl font-semibold text-marinho">Inscrição · {d.coorte}</h1>
        <p className="mt-1 text-suave">Atendimento de {d.vendedor}, representante da instituição. Depois da inscrição, a equipe da instituição entra em contato.</p>
        <FormInscricao slug={codigo} d={{ ...d, descricao: null }} origem={origemDaUrl()} aoConcluir={setFim}
          enviar={(corpo) => publico.inscreverVendedor(codigo, corpo)} />
      </>)}
    </Moldura>
  );
}

// ---------------------------------------------------------------- área do vendedor externo (sem o menu da equipe)
export function AreaVendedor({ eu }: { eu: Eu }) {
  const navegar = useNavigate();
  const iesVendedor = [...new Map(eu.escopos.filter((e) => e.papel === 'vendedor_externo').map((e) => [e.ies_id, e.ies_nome])).entries()];
  const [ies, setIes] = useState<number>(iesVendedor[0]?.[0] ?? 0);
  const [recarga, setRecarga] = useState(0);
  const r = useCarregar(() => api.vendedorPainel(ies || undefined), [ies, recarga]);
  const acao = useAcao();
  const fazer: Fazer = (fn) => acao.executar(async () => { const t = await fn(); setRecarga((n) => n + 1); return t; });
  const d = r.dados;
  async function sair() { await api.sair(); navegar('/login'); }
  return (
    <div className="min-h-screen bg-fundo">
      <header className="bg-marinho px-4 py-3 text-white">
        <div className="mx-auto flex max-w-5xl flex-wrap items-center gap-3">
          <Store className="h-5 w-5" aria-hidden /><span className="font-semibold">Matrícula 360° · Vendedor externo</span>
          {iesVendedor.length > 1 && (
            <label className="text-sm"><span className="sr-only">Instituição</span>
              <select className="campo h-8 py-0 text-texto" value={ies} onChange={(e) => setIes(Number(e.target.value))}>
                {iesVendedor.map(([id, nome]) => <option key={id} value={id}>{nome}</option>)}</select></label>)}
          <span className="ml-auto text-sm">{eu.usuario.nome}</span>
          <button type="button" className="btn btn-sec btn-peq" onClick={() => void sair()}><LogOut className="h-3.5 w-3.5" aria-hidden />Sair</button>
        </div>
      </header>
      <main className="mx-auto max-w-5xl space-y-4 px-4 py-6">
        <Titulo titulo="Minhas matrículas e comissões" subtitulo={d ? d.instituicao : undefined} />
        {(r.erro as ErroApi | null)?.codigo === 'PGRST202' ? <Vazio texto="Disponível após a migração 48 do banco." /> : <Estado carregando={r.carregando && !d} erro={r.erro} />}
        <Mensagem m={acao.mensagem} />
        {d && <PainelDoVendedor d={d} fazer={fazer} enviando={acao.enviando} />}
        <MinhaConta />
      </main>
    </div>
  );
}

function PainelDoVendedor({ d, fazer, enviando }: { d: PainelVendedor; fazer: Fazer; enviando: boolean }) {
  const link = linkDoVendedor(location.origin, d.vendedor.codigo);
  return (
    <>
      <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <Kpi rotulo="Matrículas efetivadas" valor={String(d.totais.matriculas)} icone={BadgeCheck} detalhe={`${d.alunos.length} candidato(s) trazidos`} />
        <Kpi rotulo="Em carência" valor={moeda(d.totais.carencia)} icone={Scale} detalhe={`${d.dias_carencia} dias do prazo de arrependimento`} />
        <Kpi rotulo="A receber" valor={moeda(d.totais.a_pagar)} icone={Wallet} destaque={d.totais.a_pagar > 0} detalhe="já com estornos descontados" />
        <Kpi rotulo="Recebido" valor={moeda(d.totais.pago)} icone={HandCoins} />
      </div>
      <Cartao titulo="Meu link de matrícula" icone={Link2}>
        {d.link_ativo ? (<>
          <p className="break-all rounded-lg bg-fundo p-2 text-sm">{link}</p>
          <button className="btn btn-sec btn-peq mt-2" onClick={() => copiar(link)}><Copy className="h-3.5 w-3.5" aria-hidden />Copiar link</button>
          <p className="nota mt-2">Envie ao candidato. Quem se inscreve por ele fica vinculado a você. Comissão por matrícula efetivada: pós {valorOuNd(d.valores.pos)},
            graduação presencial {valorOuNd(d.valores.graduacao_presencial)}, EAD e semipresencial {valorOuNd(d.valores.graduacao_ead)}.</p>
        </>) : <Aviso>{d.vendedor.ativo ? 'O link ainda não foi liberado pela instituição.' : 'Seu cadastro de vendedor está suspenso. Fale com a instituição.'}</Aviso>}
      </Cartao>
      {d.link_ativo && <CadastrarCandidato d={d} fazer={fazer} enviando={enviando} />}
      <Cartao titulo="Meus candidatos" icone={Users}>
        {d.alunos.length === 0 ? <Vazio texto="Nenhum candidato ainda." detalhe="Compartilhe o seu link ou cadastre o candidato aqui." /> : (
          <ul className="divide-y divide-linha">{d.alunos.map((a) => (
            <li key={a.oportunidade_id} className="py-2 text-sm">
              <p className="font-semibold">{a.nome} <Chip tipo={ATRIB[a.atribuicao]?.tipo}>{ATRIB[a.atribuicao]?.texto}</Chip></p>
              <p className="text-suave">{a.curso} · {a.coorte} · {etapaVendedor(a.etapa)} · desde {dataHora(a.criado_em)}</p>
              {a.documentos.length > 0 && <p className="mt-1 flex flex-wrap gap-1">{a.documentos.map((x) => <Chip key={x.descricao} tipo={DOC[x.situacao]}>{x.descricao}: {rotulo(x.situacao)}</Chip>)}</p>}
              {a.comissao && <p className="mt-1">Comissão {moeda(a.comissao.valor_centavos)} · <Chip tipo={situacaoComissao(a.comissao.situacao).tipo}>{situacaoComissao(a.comissao.situacao).texto}</Chip>
                {a.comissao.situacao === 'carencia' && <span className="nota"> até {dataHora(a.comissao.liberada_em)}</span>}</p>}
            </li>))}</ul>)}
      </Cartao>
      <Cartao titulo="Extrato de comissões" icone={Wallet}>
        {d.extrato.length === 0 ? <Vazio texto="Sem lançamentos." detalhe="A comissão entra quando a matrícula é efetivada (documentação validada)." /> : (
          <div className="overflow-x-auto"><table className="tabela"><thead><tr><th scope="col">Aluno</th><th scope="col">Categoria</th><th scope="col">Valor</th><th scope="col">Situação</th><th scope="col">Pagamento</th></tr></thead>
            <tbody>{d.extrato.map((x) => { const s = situacaoComissao(x.situacao, x.tipo); return (
              <tr key={x.id}><td>{x.aluno ?? '—'}{x.motivo && <span className="nota block">{x.motivo}</span>}</td><td>{rotulo(x.categoria)}</td>
                <td className={x.valor_centavos < 0 ? 'text-erro' : ''}>{moeda(x.valor_centavos)}</td><td><Chip tipo={s.tipo}>{s.texto}</Chip></td>
                <td>{x.paga_em ? `${new Date(x.paga_em + 'T12:00:00').toLocaleDateString('pt-BR')} · ${x.pagamento_ref}` : '—'}</td></tr>); })}</tbody></table></div>)}
      </Cartao>
    </>
  );
}

function CadastrarCandidato({ d, fazer, enviando }: { d: PainelVendedor; fazer: Fazer; enviando: boolean }) {
  const vazio = { nome: '', email: '', telefone: '', curso_id: '', autorizado_pelo_candidato: false };
  const [f, setF] = useState(vazio);
  const [portal, setPortal] = useState<string | null>(null);
  return (
    <Cartao titulo="Cadastrar candidato" icone={UserPlus}>
      <Detalhes titulo="Preencher pelo candidato que está com você">
        <form className="grid gap-2 sm:grid-cols-2" onSubmit={(e) => { e.preventDefault(); void fazer(async () => {
          const r = await api.vendedorCadastrar(d.ies_id, { ...f, curso_id: Number(f.curso_id) });
          setPortal(r.portal ? `${location.origin}/portal#${r.portal}` : null); setF(vazio); return r.mensagem; }); }}>
          <Campo rotulo="Nome completo"><input className="campo" required minLength={3} maxLength={120} value={f.nome} onChange={(e) => setF({ ...f, nome: e.target.value })} /></Campo>
          <Campo rotulo="E-mail do candidato"><input className="campo" type="email" required value={f.email} onChange={(e) => setF({ ...f, email: e.target.value })} /></Campo>
          <Campo rotulo="Celular (opcional)"><input className="campo" inputMode="tel" value={f.telefone} onChange={(e) => setF({ ...f, telefone: e.target.value })} /></Campo>
          <Campo rotulo="Curso"><select className="campo" required value={f.curso_id} onChange={(e) => setF({ ...f, curso_id: e.target.value })}>
            <option value="">Selecione…</option>{d.cursos.map((c) => <option key={c.id} value={c.id}>{c.nome} · {rotulo(c.modalidade)}</option>)}</select></Campo>
          <label className="flex items-start gap-2 text-sm sm:col-span-2"><input type="checkbox" required checked={f.autorizado_pelo_candidato}
            onChange={(e) => setF({ ...f, autorizado_pelo_candidato: e.target.checked })} />O candidato me autorizou a fazer este cadastro e sabe que a instituição vai entrar em contato.</label>
          <div className="sm:col-span-2"><button className="btn btn-peq" disabled={enviando}>Cadastrar</button></div>
        </form>
        <p className="nota mt-1">Prefira que o próprio candidato preencha pelo seu link: ele aceita o termo de consentimento por conta própria.</p>
      </Detalhes>
      {portal && (
        <div className="mt-3 rounded-lg border border-linha bg-fundo p-3 text-sm" role="status">
          <p className="font-semibold">Entregue este link ao candidato agora. Ele não será exibido de novo.</p>
          <p className="mt-1 break-all text-xs">{portal}</p>
          <button className="btn btn-sec btn-peq mt-2" onClick={() => copiar(portal)}><Copy className="h-3.5 w-3.5" aria-hidden />Copiar</button>
          <p className="nota mt-1">O portal é do candidato: é por ele que envia documentos e confirma os dados. Não o use no lugar dele.</p>
        </div>)}
    </Cartao>
  );
}

function MinhaConta() {
  const [recarga, setRecarga] = useState(0);
  const [cadastrando, setCadastrando] = useState(false);
  const [trocando, setTrocando] = useState(false);
  const [trocou, setTrocou] = useState(false);
  const f = useCarregar(() => api.fatores().catch(() => []), [recarga]);
  const verificado = (f.dados ?? []).some((x) => x.status === 'verified');
  return (
    <Cartao titulo="Minha conta" icone={ShieldCheck}>
      <p className="text-sm">{verificado ? <>Verificação em duas etapas ativa <Chip tipo="ok">protegida</Chip></> : <>Sem verificação em duas etapas <Chip tipo="pend">só senha</Chip></>}</p>
      {!verificado && !cadastrando && <button className="btn btn-peq mt-2" onClick={() => setCadastrando(true)}>Ativar verificação em duas etapas</button>}
      {cadastrando && <div className="mt-3 max-w-md"><DoisFatores modo="cadastro" aoConcluir={() => { setCadastrando(false); setRecarga((n) => n + 1); }} aoSair={() => setCadastrando(false)} /></div>}
      {!trocando && !trocou && <button className={`btn btn-fantasma btn-peq mt-2 ${!verificado && !cadastrando ? "ml-2" : ""}`} onClick={() => setTrocando(true)}>Trocar senha</button>}
      {trocou && <p role="status" className="mt-2 text-sm text-ok">Senha alterada.</p>}
      {trocando && <div className="mt-3 max-w-md"><NovaSenha rotulo="Trocar senha" aoConcluir={() => { setTrocando(false); setTrocou(true); }} /></div>}
    </Cartao>
  );
}

// ---------------------------------------------------------------- equipe: vendedores e comissões (gestor, financeiro, reitoria)
export function Comissoes() {
  const { ies } = useSessao();
  const [filtro, setFiltro] = useState<{ situacao: string; vendedor_id: string }>({ situacao: '', vendedor_id: '' });
  const [recarga, setRecarga] = useState(0);
  const r = useCarregar(() => api.comissoes(ies!, filtro), [ies, filtro, recarga]);
  const acao = useAcao();
  const fazer: Fazer = (fn) => acao.executar(async () => { const t = await fn(); setRecarga((n) => n + 1); return t; });
  const d = r.dados;
  return (
    <>
      <Titulo titulo="Vendedores e comissões" subtitulo="Link pessoal do vendedor externo, atribuição de candidatos e comissão de valor fixo por matrícula efetivada. O pagamento acontece fora do sistema." />
      {(r.erro as ErroApi | null)?.codigo === 'PGRST202' ? <Vazio texto="Disponível após a migração 48 do banco." /> : <Estado carregando={r.carregando && !d} erro={r.erro} />}
      <Mensagem m={acao.mensagem} />
      {d && (
        <div className="space-y-4">
          <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
            <Kpi rotulo="Em carência" valor={moeda(d.resumo.carencia)} icone={Scale} detalhe={`${d.config.dias_carencia} dias após a efetivação`} />
            <Kpi rotulo="A pagar" valor={moeda(d.resumo.a_pagar)} icone={Wallet} destaque={d.resumo.a_pagar > 0} detalhe="estornos já descontados" />
            <Kpi rotulo="Pago" valor={moeda(d.resumo.pago)} icone={HandCoins} />
            <Kpi rotulo="Disputas" valor={String(d.resumo.disputas)} icone={Users} destaque={d.resumo.disputas > 0} detalhe="aguardam decisão do gestor" />
          </div>
          {d.pode_configurar && <Configuracao ies={ies!} d={d} fazer={fazer} enviando={acao.enviando} />}
          {!d.pode_configurar && <Cartao titulo="Regras vigentes" icone={Settings}><Regras d={d} /></Cartao>}
          <Vendedores ies={ies!} d={d} fazer={fazer} enviando={acao.enviando} />
          {d.disputas.length > 0 && <Disputas d={d} fazer={fazer} enviando={acao.enviando} />}
          <Lancamentos ies={ies!} d={d} filtro={filtro} setFiltro={setFiltro} fazer={fazer} enviando={acao.enviando} />
        </div>)}
    </>
  );
}

function Regras({ d }: { d: PainelComissoes }) {
  return (
    <p className="text-sm">{d.config.ativo ? <Chip tipo="ok">link ligado</Chip> : <Chip>desligado</Chip>} Pós {valorOuNd(d.valores.pos)} · graduação presencial {valorOuNd(d.valores.graduacao_presencial)} ·
      EAD e semipresencial {valorOuNd(d.valores.graduacao_ead)}. Carência de {d.config.dias_carencia} dias; estorno se desfeita em até {d.config.dias_estorno} dias
      da efetivação; candidato em atendimento nos últimos {d.config.dias_disputa} dias vai para disputa.</p>
  );
}

function Configuracao({ ies, d, fazer, enviando }: { ies: number; d: PainelComissoes; fazer: Fazer; enviando: boolean }) {
  const reais = (v: number | null) => (v == null ? '' : (v / 100).toFixed(2).replace('.', ','));
  const [f, setF] = useState({ formulario_id: String(d.config.formulario_id ?? ''), dias_disputa: String(d.config.dias_disputa), vigente_desde: '',
    valores: Object.fromEntries(CATEGORIAS.map((c) => [c, reais(d.valores[c])])) as Record<CategoriaComissao, string>, declaracao: false });
  const salvar = (ativo?: boolean) => fazer(async () => {
    const valores = Object.fromEntries(CATEGORIAS.filter((c) => f.valores[c].trim() !== '').map((c) => [c, centavos(f.valores[c])])) as Partial<ValoresComissao>;
    const r = await api.configurarComissoes(ies, { valores, formulario_id: f.formulario_id ? Number(f.formulario_id) : null, dias_disputa: Number(f.dias_disputa),
      ...(f.vigente_desde ? { vigente_desde: f.vigente_desde } : {}), ...(f.declaracao ? { declaracao_contrato: true } : {}), ...(ativo != null ? { ativo } : {}) });
    return r.ativo ? 'Configuração salva. Link dos vendedores ligado.' : 'Configuração salva. Link dos vendedores desligado.'; });
  return (
    <Cartao titulo="Configuração" icone={Settings} acao={d.config.ativo ? <Chip tipo="ok">ligado</Chip> : <Chip>desligado</Chip>}>
      <Regras d={d} />
      <Detalhes titulo="Alterar tabela e regras">
        <form className="grid gap-2 sm:grid-cols-3" onSubmit={(e) => { e.preventDefault(); void salvar(); }}>
          {CATEGORIAS.map((c) => <Campo key={c} rotulo={`${c === 'graduacao_ead' ? 'EAD e semipresencial' : rotulo(c)} (R$)`}>
            <input className="campo" inputMode="decimal" value={f.valores[c]} onChange={(e) => setF({ ...f, valores: { ...f.valores, [c]: e.target.value } })} /></Campo>)}
          <Campo rotulo="Vigência dos valores novos"><input className="campo" type="date" value={f.vigente_desde} onChange={(e) => setF({ ...f, vigente_desde: e.target.value })} /></Campo>
          <Campo rotulo="Formulário de base (cursos, período, termo)"><select className="campo" value={f.formulario_id} onChange={(e) => setF({ ...f, formulario_id: e.target.value })}>
            <option value="">Selecione…</option>{d.formularios.map((x) => <option key={x.id} value={x.id}>{x.titulo} · {x.coorte}</option>)}</select></Campo>
          <Campo rotulo="Janela de disputa (dias)"><input className="campo" type="number" min={0} max={365} value={f.dias_disputa} onChange={(e) => setF({ ...f, dias_disputa: e.target.value })} /></Campo>
          {!d.config.contrato_declarado_em && <label className="flex items-start gap-2 text-sm sm:col-span-3"><input type="checkbox" checked={f.declaracao} onChange={(e) => setF({ ...f, declaracao: e.target.checked })} />
            Declaro que a relação com os vendedores externos está formalizada em contrato (representação comercial ou prestação de serviço), com emissão de NF ou RPA.</label>}
          <div className="flex flex-wrap gap-2 sm:col-span-3">
            <button className="btn btn-sec btn-peq" disabled={enviando}>Salvar</button>
            {d.config.ativo ? <button type="button" className="btn btn-fantasma btn-peq" disabled={enviando} onClick={() => void salvar(false)}>Desligar o link</button>
              : <button type="button" className="btn btn-peq" disabled={enviando} onClick={() => void salvar(true)}>Salvar e ligar o link</button>}
          </div>
        </form>
        {d.config.contrato_declarado_em && <p className="nota mt-1">Contrato declarado por {d.config.contrato_declarado_por} em {dataHora(d.config.contrato_declarado_em)}.</p>}
        <Aviso>[Não verificado] Valide com o jurídico o enquadramento (Lei 4.886/1965 ou prestação de serviço), a emissão de NF/RPA e o risco de vínculo de emprego. Comissão não pode estimular matrícula inadequada (Playbook §28).</Aviso>
        {d.tabela.length > 0 && <ul className="mt-2 text-xs text-suave">{d.tabela.map((t, i) => <li key={i}>{rotulo(t.categoria)}: {moeda(t.valor_centavos)} desde {new Date(t.vigente_desde + 'T12:00:00').toLocaleDateString('pt-BR')}{t.criado_por ? ` · ${t.criado_por}` : ''}</li>)}</ul>}
      </Detalhes>
    </Cartao>
  );
}

function Vendedores({ ies, d, fazer, enviando }: { ies: number; d: PainelComissoes; fazer: Fazer; enviando: boolean }) {
  return (
    <Cartao titulo="Vendedores" icone={Store}>
      {d.vendedores.length === 0 ? <Vazio texto="Nenhum vendedor ainda." detalhe="Convide em Implantação, com o perfil Vendedor externo. O link pessoal aparece aqui depois do primeiro acesso da pessoa." /> : (
        <div className="overflow-x-auto"><table className="tabela"><thead><tr><th scope="col">Vendedor</th><th scope="col">Link</th><th scope="col">Cadastros</th><th scope="col">Efetivadas</th>
          <th scope="col">Carência</th><th scope="col">A pagar</th><th scope="col">Pago</th>{d.pode_configurar && <th scope="col">Ações</th>}</tr></thead>
          <tbody>{d.vendedores.map((v) => (
            <tr key={v.id}>
              <td>{v.nome}{v.regiao && <span className="nota block">{v.regiao}</span>}{!v.ativo && <Chip tipo="erro">suspenso</Chip>}
                {v.com_login && !v.acesso_ativo && <Chip tipo="pend">acesso revogado</Chip>}{!v.com_login && <Chip>fictício</Chip>}</td>
              <td><button className="btn btn-fantasma btn-peq" title={linkDoVendedor(location.origin, v.codigo)} onClick={() => copiar(linkDoVendedor(location.origin, v.codigo))}>
                <Copy className="h-3 w-3" aria-hidden />/m/{v.codigo}</button></td>
              <td>{v.cadastros}</td><td>{v.matriculas}</td><td>{moeda(v.carencia)}</td><td>{moeda(v.a_pagar)}</td><td>{moeda(v.pago)}</td>
              {d.pode_configurar && <td className="whitespace-nowrap">
                <button className="btn btn-fantasma btn-peq" disabled={enviando} onClick={() => void fazer(async () => {
                  await api.atualizarVendedor(ies, v.id, { ativo: !v.ativo }); return v.ativo ? `${v.nome}: suspenso (o link para de funcionar).` : `${v.nome}: reativado.`; })}>
                  {v.ativo ? 'Suspender' : 'Reativar'}</button>
                <button className="btn btn-fantasma btn-peq" disabled={enviando} onClick={() => {
                  if (window.confirm('Gerar um novo código? O link antigo deixa de funcionar.')) void fazer(async () => { await api.atualizarVendedor(ies, v.id, { novo_codigo: true }); return 'Novo link gerado.'; }); }}>Novo link</button>
              </td>}
            </tr>))}</tbody></table></div>)}
    </Cartao>
  );
}

function Disputas({ d, fazer, enviando }: { d: PainelComissoes; fazer: Fazer; enviando: boolean }) {
  const [motivo, setMotivo] = useState<Record<number, string>>({});
  return (
    <Cartao titulo="Disputas de atribuição" icone={Scale}>
      <p className="nota">Candidato que já estava em atendimento só gera comissão se o gestor atribuir ao vendedor.</p>
      <ul className="mt-2 divide-y divide-linha">{d.disputas.map((x) => (
        <li key={x.oportunidade_id} className="py-2 text-sm">
          <p className="font-semibold">{x.aluno} · {x.curso} <Chip>{rotulo(x.etapa)}</Chip></p>
          <p className="text-suave">Vendedor: {x.vendedor} ({rotulo(x.origem)}, {dataHora(x.criado_em)}) · na base desde {dataHora(x.oportunidade_criada_em)}{x.responsavel ? ` com ${x.responsavel}` : ''}</p>
          {x.motivo && <p className="nota">{x.motivo}</p>}
          {d.pode_decidir && <div className="mt-1 flex flex-wrap items-end gap-2">
            <Campo rotulo="Motivo da decisão"><input className="campo" value={motivo[x.oportunidade_id] ?? ''} onChange={(e) => setMotivo({ ...motivo, [x.oportunidade_id]: e.target.value })} /></Campo>
            <button className="btn btn-peq" disabled={enviando} onClick={() => void fazer(async () => {
              const r = await api.decidirVenda(x.oportunidade_id, true, motivo[x.oportunidade_id] ?? ''); return r.comissao_id ? 'Atribuído ao vendedor; comissão lançada.' : 'Atribuído ao vendedor.'; })}>Atribuir ao vendedor</button>
            <button className="btn btn-sec btn-peq" disabled={enviando} onClick={() => void fazer(async () => {
              await api.decidirVenda(x.oportunidade_id, false, motivo[x.oportunidade_id] ?? ''); return 'Atribuição recusada.'; })}>Recusar</button>
          </div>}
        </li>))}</ul>
    </Cartao>
  );
}

function Lancamentos({ ies, d, filtro, setFiltro, fazer, enviando }: { ies: number; d: PainelComissoes; filtro: { situacao: string; vendedor_id: string };
  setFiltro: (f: { situacao: string; vendedor_id: string }) => void; fazer: Fazer; enviando: boolean }) {
  const [sel, setSel] = useState<number[]>([]);
  const [pg, setPg] = useState({ data: new Date().toISOString().slice(0, 10), referencia: '' });
  const conf = useMemo(() => conferirPagamento(d.lancamentos, sel), [d.lancamentos, sel]);
  const alternar = (id: number) => setSel((s) => (s.includes(id) ? s.filter((x) => x !== id) : [...s, id]));
  return (
    <Cartao titulo="Lançamentos" icone={Wallet} acao={d.lancamentos.length > 0 ? (
      <button className="btn btn-sec btn-peq" onClick={() => baixarTexto(`comissoes-${new Date().toISOString().slice(0, 10)}.csv`, 'text/csv;charset=utf-8', csvComissoes(d.lancamentos))}>
        <Download className="h-3.5 w-3.5" aria-hidden />Exportar CSV</button>) : undefined}>
      <div className="flex flex-wrap gap-2">
        <Campo rotulo="Situação"><select className="campo" value={filtro.situacao} onChange={(e) => { setSel([]); setFiltro({ ...filtro, situacao: e.target.value }); }}>
          <option value="">Todas</option>{['carencia', 'a_pagar', 'paga', 'cancelada'].map((s) => <option key={s} value={s}>{rotulo(s)}</option>)}</select></Campo>
        <Campo rotulo="Vendedor"><select className="campo" value={filtro.vendedor_id} onChange={(e) => { setSel([]); setFiltro({ ...filtro, vendedor_id: e.target.value }); }}>
          <option value="">Todos</option>{d.vendedores.map((v) => <option key={v.id} value={v.id}>{v.nome}</option>)}</select></Campo>
      </div>
      {d.lancamentos.length === 0 ? <Vazio texto="Sem lançamentos no filtro." /> : (
        <div className="mt-2 overflow-x-auto"><table className="tabela"><thead><tr>{d.pode_pagar && <th scope="col"><span className="sr-only">Selecionar</span></th>}
          <th scope="col">Vendedor</th><th scope="col">Aluno</th><th scope="col">Categoria</th><th scope="col">Valor</th><th scope="col">Situação</th><th scope="col">Efetivada</th><th scope="col">Pagamento</th>
          {d.pode_configurar && <th scope="col"><span className="sr-only">Ações</span></th>}</tr></thead>
          <tbody>{d.lancamentos.map((x) => { const s = situacaoComissao(x.situacao, x.tipo); return (
            <tr key={x.id}>
              {d.pode_pagar && <td>{x.situacao === 'a_pagar' && <input type="checkbox" aria-label={`Selecionar lançamento ${x.id}`} checked={sel.includes(x.id)} onChange={() => alternar(x.id)} />}</td>}
              <td>{x.vendedor}</td><td>{x.aluno ?? '—'}{x.curso && <span className="nota block">{x.curso}</span>}{x.motivo && <span className="nota block">{x.motivo}</span>}</td>
              <td>{rotulo(x.categoria)}</td><td className={x.valor_centavos < 0 ? 'text-erro' : ''}>{moeda(x.valor_centavos)}</td>
              <td><Chip tipo={s.tipo}>{s.texto}</Chip></td><td>{dataHora(x.efetivada_em)}</td>
              <td>{x.paga_em ? `${new Date(x.paga_em + 'T12:00:00').toLocaleDateString('pt-BR')} · ${x.pagamento_ref}` : '—'}</td>
              {d.pode_configurar && <td>{['carencia', 'a_pagar'].includes(x.situacao) && <button className="btn btn-fantasma btn-peq" disabled={enviando} onClick={() => {
                const m = window.prompt('Motivo do cancelamento deste lançamento:'); if (m) void fazer(async () => { await api.cancelarComissao(x.id, m); return 'Lançamento cancelado.'; }); }}>Cancelar</button>}</td>}
            </tr>); })}</tbody></table></div>)}
      {d.pode_pagar && sel.length > 0 && (
        <form className="mt-3 flex flex-wrap items-end gap-2 rounded-lg bg-fundo p-3" onSubmit={(e) => { e.preventDefault(); if (conf.ok) void fazer(async () => {
          const r = await api.pagarComissoes(ies, sel, pg.data, pg.referencia); setSel([]); setPg({ ...pg, referencia: '' });
          return `${r.pagos} lançamento(s) pagos: ${moeda(r.total_centavos)}.`; }); }}>
          <p className="w-full text-sm">Selecionados: {sel.length} · total {moeda(conf.total)}{conf.motivo && <span className="text-erro"> · {conf.motivo}</span>}</p>
          <Campo rotulo="Data do pagamento"><input className="campo" type="date" required max={new Date().toISOString().slice(0, 10)} value={pg.data} onChange={(e) => setPg({ ...pg, data: e.target.value })} /></Campo>
          <Campo rotulo="Referência (NF, RPA ou comprovante)"><input className="campo" required minLength={3} maxLength={120} value={pg.referencia} onChange={(e) => setPg({ ...pg, referencia: e.target.value })} /></Campo>
          <button className="btn btn-peq" disabled={enviando || !conf.ok}>Registrar pagamento</button>
        </form>)}
    </Cartao>
  );
}
