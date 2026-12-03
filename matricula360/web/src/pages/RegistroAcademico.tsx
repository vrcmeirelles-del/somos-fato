import { ClipboardCheck, ExternalLink, FileSearch, X } from 'lucide-react';
import { Fragment, useState } from 'react';
import { useSessao } from '../components/Layout';
import { Aviso, Campo, Cartao, Chip, Estado, Kpi, Mensagem, Titulo, Vazio } from '../components/ui';
import { api } from '../lib/api';
import { dataHora, moeda, rotulo } from '../lib/formato';
import { useAcao, useCarregar } from '../lib/hooks';
import type { ErroApi } from '../lib/supabase';
import type { Dossie, ItemRegistro } from '../lib/tipos';

export const SITUACOES: { chave: string; rotulo: string; proxima?: string; acao?: string }[] = [
  { chave: 'aguardando_registro', rotulo: 'Aguardando registro', proxima: 'registrado', acao: 'Registrei no sistema acadêmico' },
  { chave: 'registrado', rotulo: 'Registrado', proxima: 'contrato_enviado', acao: 'Enviei o contrato' },
  { chave: 'contrato_enviado', rotulo: 'Contrato enviado', proxima: 'contrato_assinado', acao: 'Contrato assinado' },
  { chave: 'contrato_assinado', rotulo: 'Contrato assinado' },
  { chave: 'efetivada', rotulo: 'Matrícula efetivada' },
];
const nomeSit = (s: string) => SITUACOES.find((x) => x.chave === s)?.rotulo ?? s;
const tipoSit = (s: string): 'ok' | 'pend' | 'tec' | undefined => (s === 'efetivada' ? 'ok' : s === 'aguardando_registro' ? 'pend' : 'tec');

// Central administrativa: o candidato chega com venda feita e documentos enviados; a equipe registra no sistema acadêmico,
// formaliza o contrato e efetiva. Cada passo é auditado e devolve o acompanhamento ao agente.
export function RegistroAcademico({ abrirDetalhe }: { abrirDetalhe: (id: number) => void }) {
  const { ies } = useSessao();
  const [filtro, setFiltro] = useState('');
  const [recarga, setRecarga] = useState(0);
  const [aberto, setAberto] = useState<number | null>(null);
  const r = useCarregar(() => api.filaRegistro(ies!, filtro || undefined), [ies, filtro, recarga]);
  const d = r.dados;
  return (
    <>
      <Titulo titulo="Registro acadêmico" subtitulo="Dossiê de cada candidato pronto para o cadastro no sistema acadêmico, envio do contrato e efetivação." />
      {(r.erro as ErroApi | null)?.codigo === 'PGRST202' ? <Vazio texto="Disponível após a migração 37 do banco." /> : <Estado carregando={r.carregando && !d} erro={r.erro} />}
      {d && (
        <div className="space-y-4">
          <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-5">{SITUACOES.map((s) => (
            <button key={s.chave} className="text-left" onClick={() => setFiltro(filtro === s.chave ? '' : s.chave)} aria-pressed={filtro === s.chave}>
              <Kpi rotulo={s.rotulo} valor={String(d.contagem[s.chave] ?? 0)} destaque={filtro === s.chave} /></button>))}</div>
          {d.formalizacao === 'pre_matricula'
            ? <Aviso>Formalização por pré-matrícula: a efetivação exige número de matrícula do sistema acadêmico, contrato assinado e as três validações (documental, financeira e acadêmica).</Aviso>
            : <Aviso>Formalização por contrato online: o aceite no portal já é o contrato. Use esta fila para registrar o número de matrícula do sistema acadêmico.</Aviso>}
          <Cartao titulo={filtro ? `Candidatos: ${nomeSit(filtro)}` : 'Candidatos em formalização'} icone={ClipboardCheck}
            acao={filtro ? <button className="btn btn-fantasma btn-peq" onClick={() => setFiltro('')}>Ver todos</button> : undefined}>
            {!d.itens.length ? <Vazio texto="Nenhum candidato nesta situação." /> : (
              <div className="tabela" tabIndex={0} role="region" aria-label="Fila de registro acadêmico"><table>
                <thead><tr><th>Protocolo</th><th>Candidato</th><th>Curso</th><th>Documentos</th><th>Cadastro</th><th>Situação</th><th></th></tr></thead>
                <tbody>{d.itens.map((i) => <Linha key={i.oportunidade_id} i={i} abrir={() => setAberto(i.oportunidade_id)} />)}</tbody>
              </table></div>)}
          </Cartao>
        </div>)}
      {aberto != null && <PainelDossie op={aberto} fechar={() => setAberto(null)} abrirDetalhe={abrirDetalhe} aoMudar={() => setRecarga((n) => n + 1)} />}
    </>
  );
}

function Linha({ i, abrir }: { i: ItemRegistro; abrir: () => void }) {
  const doc = i.documentos;
  return (
    <tr>
      <td><code>{i.protocolo}</code><span className="nota block">desde {dataHora(i.desde)}</span></td>
      <td>{i.candidato}</td>
      <td>{i.curso}<span className="nota block">{rotulo(i.turno)} · {rotulo(i.modalidade)} · {i.campus} · {i.coorte}</span></td>
      <td>{doc.obrigatorios === 0 ? <Chip>sem exigência</Chip>
        : doc.aprovados === doc.obrigatorios ? <Chip tipo="ok">completa</Chip>
        : doc.enviados === doc.obrigatorios ? <Chip tipo="tec">a conferir</Chip>
        : <Chip tipo="pend">{doc.obrigatorios - doc.enviados} pendente(s)</Chip>}</td>
      <td><Chip tipo={i.cadastro === 'completo' ? 'ok' : 'pend'}>{i.cadastro}</Chip></td>
      <td><Chip tipo={tipoSit(i.situacao)}>{nomeSit(i.situacao)}</Chip>{i.numero_matricula && <span className="nota block">nº {i.numero_matricula}</span>}</td>
      <td><button className="btn btn-sec btn-peq" onClick={abrir}><FileSearch className="h-3.5 w-3.5" aria-hidden />Dossiê</button></td>
    </tr>
  );
}

function PainelDossie({ op, fechar, abrirDetalhe, aoMudar }: { op: number; fechar: () => void; abrirDetalhe: (id: number) => void; aoMudar: () => void }) {
  const [recarga, setRecarga] = useState(0);
  const r = useCarregar(() => api.dossie(op), [op, recarga]);
  const acao = useAcao();
  const [numero, setNumero] = useState('');
  const d = r.dados;
  const sit = d?.etapa === 'confirmado' ? 'efetivada' : d?.registro?.situacao ?? 'aguardando_registro';
  const passo = SITUACOES.find((s) => s.chave === sit);
  const avancar = (para: string) => acao.executar(async () => {
    await api.atualizarRegistro(op, para, para === 'registrado' ? numero : undefined); setRecarga((n) => n + 1); aoMudar(); return `Situação: ${nomeSit(para)}.`; });
  return (
    <div className="fixed inset-0 z-40 flex justify-end bg-black/30" role="dialog" aria-modal="true" aria-label="Dossiê do candidato" onClick={fechar}>
      <div className="h-full w-full max-w-2xl overflow-y-auto bg-white p-5 shadow-xl" onClick={(e) => e.stopPropagation()}>
        <div className="flex items-start justify-between gap-3">
          <h2 className="text-lg font-semibold">Dossiê {d ? `· protocolo ${d.protocolo}` : ''}</h2>
          <button className="btn btn-fantasma btn-peq" onClick={fechar} aria-label="Fechar"><X className="h-4 w-4" aria-hidden /></button>
        </div>
        <Estado carregando={r.carregando && !d} erro={r.erro} />
        <Mensagem m={acao.mensagem} />
        {d && <CorpoDossie d={d} />}
        {d && (
          <section className="mt-4 rounded-xl border border-linha p-3">
            <h3 className="font-medium">Formalização</h3>
            <p className="text-sm">Situação: <Chip tipo={tipoSit(sit)}>{nomeSit(sit)}</Chip>{d.registro?.numero_matricula && <> · nº {d.registro.numero_matricula}</>}
              {d.registro?.atualizado_por && <span className="nota"> · por {d.registro.atualizado_por} em {dataHora(d.registro.atualizado_em)}</span>}</p>
            {d.etapa === 'matricula_comercial' && passo?.proxima && (
              <div className="mt-2 flex flex-wrap items-end gap-2">
                {passo.proxima === 'registrado' && <Campo rotulo="Número de matrícula no sistema acadêmico"><input className="campo" value={numero} maxLength={40} onChange={(e) => setNumero(e.target.value)} /></Campo>}
                <button className="btn btn-peq" disabled={acao.enviando || (passo.proxima === 'registrado' && numero.trim().length < 3)} onClick={() => void avancar(passo.proxima!)}>{passo.acao}</button>
              </div>)}
            {d.etapa === 'matricula_comercial' && (
              <p className="nota mt-2">Validações: documental {d.validacoes.documental ? '✓' : 'pendente'} · financeira {d.validacoes.financeira ? '✓' : 'pendente'} · acadêmica {d.validacoes.academica ? '✓' : 'pendente'}.
                Faça as validações e a efetivação na ficha do candidato.</p>)}
            <button className="btn btn-sec btn-peq mt-2" onClick={() => { fechar(); abrirDetalhe(op); }}><ExternalLink className="h-3.5 w-3.5" aria-hidden />Abrir ficha (validações e efetivação)</button>
          </section>)}
        <p className="nota mt-3">A abertura deste dossiê fica registrada na auditoria.</p>
      </div>
    </div>
  );
}

function Linhas({ itens }: { itens: [string, string | null | undefined][] }) {
  return <dl className="grid grid-cols-[10rem_1fr] gap-x-3 gap-y-1 text-sm">{itens.filter(([, v]) => v).map(([k, v]) => <Fragment key={k}><dt className="text-suave">{k}</dt><dd className="break-words">{v}</dd></Fragment>)}</dl>;
}

function CorpoDossie({ d }: { d: Dossie }) {
  const k = d.cadastro;
  const cpf = k?.cpf ? k.cpf.replace(/(\d{3})(\d{3})(\d{3})(\d{2})/, '$1.$2.$3-$4') : null;
  const cep = k?.cep ? k.cep.replace(/(\d{5})(\d{3})/, '$1-$2') : null;
  return (
    <div className="mt-3 space-y-4">
      <section><h3 className="mb-1 font-medium">Candidato</h3>
        <Linhas itens={[['Nome', d.pessoa.nome], ['E-mail', d.pessoa.email], ['Telefone', d.pessoa.telefone], ['CPF', cpf], ['RG', k?.rg ? `${k.rg}${k.rg_orgao ? ` · ${k.rg_orgao}` : ''}` : null],
          ['Nascimento', k?.nascimento ? new Date(`${k.nascimento}T12:00:00`).toLocaleDateString('pt-BR') : null],
          ['Endereço', k?.logradouro ? `${k.logradouro}, ${k.numero ?? 's/n'}${k.complemento ? ` · ${k.complemento}` : ''} · ${k.bairro ?? ''}` : null],
          ['Cidade', k?.cidade ? `${k.cidade}/${k.uf ?? ''} · CEP ${cep ?? ''}` : null]]} />
        {!k && <p className="nota">O candidato ainda não preencheu o cadastro no portal.</p>}
      </section>
      <section><h3 className="mb-1 font-medium">Curso e condição</h3>
        <Linhas itens={[['Curso', `${d.curso.nome} · ${rotulo(d.curso.turno)} · ${rotulo(d.curso.modalidade)}`], ['Polo/campus', d.curso.campus], ['Ingresso', `${d.coorte} · ${rotulo(d.forma_ingresso)}`],
          ['Mensalidade de tabela', moeda(d.curso.mensalidade_centavos)],
          ['Condição negociada', d.proposta ? `${d.proposta.desconto_pct}% · ${moeda(d.proposta.valor_final_centavos)}${d.proposta.por_agente ? ' · proposta do agente' : ''}${d.proposta.aprovada_por ? ` · aprovada por ${d.proposta.aprovada_por}` : ''}` : 'sem proposta'],
          ['Bolsas', d.bolsas.map((b) => `${b.programa} ${b.percentual}% (${rotulo(b.status)})`).join('; ') || null],
          ['Confirmação no portal', d.aceite ? `${dataHora(d.aceite.aceito_em)}${d.aceite.desistencia_em ? ' · DESISTIU' : ''}` : 'ainda não confirmada'],
          ['Origem do lead', d.origem ? Object.entries(d.origem).filter(([c]) => c !== 'recebido_em').map(([, v]) => v).join(' · ') : null]]} />
      </section>
      <section><h3 className="mb-1 font-medium">Documentos</h3>
        <ul className="space-y-1 text-sm">{d.documentos.map((i) => (
          <li key={i.tipo} className="flex flex-wrap items-center gap-2">{i.descricao}{i.obrigatorio ? '' : ' (opcional)'}
            {i.documento ? <Chip tipo={i.documento.status === 'aprovado' ? 'ok' : i.documento.status === 'recusado' ? 'erro' : 'tec'}>{rotulo(i.documento.status)}</Chip> : <Chip tipo="pend">não enviado</Chip>}</li>))}</ul>
        <p className="nota">Conferência e download dos arquivos na ficha do candidato (download auditado).</p>
      </section>
      {d.historico.length > 0 && <section><h3 className="mb-1 font-medium">Histórico comercial</h3>
        <ul className="space-y-1 text-xs">{d.historico.map((h, n) => <li key={n}><span className="text-suave">{dataHora(h.em)} · {h.autor === 'agente' ? 'agente' : 'equipe'} · {h.direcao === 'entrada' ? 'candidato' : 'instituição'}:</span> {h.resumo}</li>)}</ul></section>}
    </div>
  );
}
