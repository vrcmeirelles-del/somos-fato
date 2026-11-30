import { useState } from 'react';
import { api } from '../lib/api';
import { useCarregar } from '../lib/hooks';
import { dataHora, rotulo } from '../lib/formato';
import { SITUACOES_ESTUDO, textoComunicacaoEstudo, type DadosFluxo, type DisciplinaEstudo } from '../lib/aproveitamento';
import { Aviso, Campo, Chip, Estado } from './ui';

type Props={op:number; fazer:(fn:()=>Promise<string>)=>Promise<void>; enviando:boolean};
type Form={inst:string; curso:string; disciplinas:DisciplinaEstudo[]; parecer:string; dados:DadosFluxo};
export function AproveitamentoNaFicha({op,...props}:Props) { return <Protocolo key={op} op={op} {...props}/>; }
function Protocolo({op,fazer,enviando}:Props) {
 const [recarga,setRecarga]=useState(0);
 const r=useCarregar(()=>api.fluxoAproveitamento(op),[op,recarga]);
 const [ed,setEd]=useState<Form|null>(null);
 const [despacho,setDespacho]=useState(''); const [comprovante,setComprovante]=useState('');
 const [autoridade,setAutoridade]=useState({usuario:'',cargo:'prograd',ato:''});
 const [comunicacao,setComunicacao]=useState('');
 const a=r.dados?.analise; const fluxo=r.dados?.fluxo;
 const f:Form=ed??{inst:a?.instituicao_origem??'',curso:a?.curso_origem??'',disciplinas:a?.disciplinas??[],parecer:a?.parecer??'',dados:fluxo?.dados??{pendencias:[]}};
 const mudar=(nome:keyof DadosFluxo,valor:unknown)=>setEd({...f,dados:{...f.dados,[nome]:valor}});
 const item=(i:number,valor:Partial<DisciplinaEstudo>)=>setEd({...f,disciplinas:f.disciplinas.map((d,j)=>i===j?{...d,...valor}:d)});
 const agir=(acao:string,dados:unknown={})=>void fazer(async()=>{
  await api.movimentarAproveitamento(op,fluxo?.versao??0,acao,dados);
  setEd(null);setRecarga(v=>v+1);setComprovante('');setDespacho('');
  return 'Registro confirmado. Consulte a situação atual e o histórico do protocolo.';
 });
 const cargaAnalise=()=>({...f.dados,instituicao_origem:f.inst,curso_origem:f.curso,disciplinas:f.disciplinas,parecer:f.parecer});
 const campo=(nome:keyof DadosFluxo,titulo:string,tipo='text',desabilitado=false)=><Campo rotulo={titulo}><input className="campo" type={tipo} disabled={desabilitado||enviando} value={String(f.dados[nome]??'')} onChange={e=>mudar(nome,e.target.value)}/></Campo>;
 if(r.carregando||r.erro) return <section className="mt-4" aria-label="Protocolo de aproveitamento"><Estado carregando={r.carregando} erro={r.erro}/>{r.erro&&<button className="btn btn-sec" onClick={()=>void r.recarregar()}>Tentar novamente</button>}</section>;
 if(!r.dados?.aplicavel)return null;
 const p=r.dados.permissoes;const estado=fluxo?.status??'recebido';
 const emAnalise=!fluxo||['recebido','aguardando_documentos','em_analise'].includes(estado);
 const podeEditar=p.triar&&emAnalise;
 const legadoConcluido=!fluxo&&a?.status==='concluida';
 return <section aria-label="Protocolo de aproveitamento de estudos" className="mt-4 space-y-3 rounded-xl border border-linha p-3">
  <div className="flex flex-wrap items-center justify-between gap-2"><h3 className="font-semibold text-marinho">Triagem e aproveitamento de estudos</h3><Chip>{fluxo?`Protocolo #${op} · versão ${fluxo.versao}`:'Sem protocolo'}</Chip></div>
  <button className="btn btn-fantasma btn-peq" disabled={enviando} onClick={()=>{if(ed&&!window.confirm('Descartar alterações locais e carregar a versão atual?'))return;setEd(null);void r.recarregar();}}>Atualizar protocolo</button>
  <Aviso>A coordenação confirma o período. Prazo documental, critérios de enquadramento e condições financeiras dependem dos atos institucionais aplicáveis.</Aviso>
  {fluxo&&<p className="font-medium">{SITUACOES_ESTUDO[estado]??estado}</p>}
  {legadoConcluido?<><p>Resultado anterior preservado: {a.carga_aproveitada} h · período sugerido {a.semestre_sugerido}.</p><p>{a.parecer}</p><ul>{a.disciplinas.map((d,i)=><li key={i}>{d.nome} → {d.equivalente??'—'} · {rotulo(d.situacao)}</li>)}</ul><Aviso>Esta análise foi concluída no fluxo anterior. A revisão exige encaminhamento institucional.</Aviso></>:<>
  <fieldset disabled={!podeEditar||enviando} className="space-y-2"><legend className="font-semibold">Documentação inicial e pendências</legend>
   <p className="nota">Anexe os arquivos na seção Documentos e indique abaixo as versões conferidas.</p>
   <div className="grid gap-2 sm:grid-cols-2">
    <Campo rotulo="Instituição de origem"><input className="campo" value={f.inst} onChange={e=>setEd({...f,inst:e.target.value})}/></Campo>
    <Campo rotulo="Curso de origem"><input className="campo" value={f.curso} onChange={e=>setEd({...f,curso:e.target.value})}/></Campo>
    {campo('periodo_declarado','Período declarado pelo candidato')}{campo('periodo_provisorio','Período provisório, se autorizado')}
    {campo('data_ingresso','Data de ingresso reconhecida pela instituição','date')}{campo('evidencia_ingresso','Evidência da data de ingresso')}
    {campo('historico_ref','Histórico: documento e versão conferida')}{campo('ementas_ref','Ementas: documentos e versões conferidas')}
    {campo('declaracao_integral_ref','Declaração integral de estudos: referência')}
    {campo('limite_documental','Data limite documental validada, se existente','date')}
    {campo('fundamento_prazo','Ato e regra de contagem que fundamentam a data')}
   </div>
   {(f.dados.pendencias??[]).map((pd,i)=><div key={i} className="grid gap-2 rounded border border-linha p-2 sm:grid-cols-2">
    {(['item','motivo','responsavel','solicitado_em','recebido_em'] as const).map(k=><Campo key={k} rotulo={{item:'Documento pendente',motivo:'Motivo',responsavel:'Responsável pela solução',solicitado_em:'Data da solicitação',recebido_em:'Data do recebimento'}[k]}><input className="campo" type={k.endsWith('_em')?'date':'text'} value={pd[k]??''} onChange={e=>mudar('pendencias',(f.dados.pendencias??[]).map((v,j)=>j===i?{...v,[k]:e.target.value}:v))}/></Campo>)}
    <Campo rotulo="Situação do documento"><select className="campo" value={pd.situacao} onChange={e=>mudar('pendencias',(f.dados.pendencias??[]).map((v,j)=>j===i?{...v,situacao:e.target.value}:v))}>{['aberta','recebida','conferida'].map(v=><option key={v} value={v}>{rotulo(v)}</option>)}</select></Campo>
   </div>)}
   <button className="btn btn-sec btn-peq" onClick={()=>mudar('pendencias',[...(f.dados.pendencias??[]),{item:'',motivo:'',situacao:'aberta'}])}>Adicionar pendência</button>
   <button className="btn btn-peq ml-2" onClick={()=>agir(fluxo?'triagem':'abrir',cargaAnalise())}>{fluxo?'Registrar conferência documental':'Abrir protocolo'}</button>
  </fieldset>
  {fluxo&&<>
   <fieldset disabled={!podeEditar||enviando} className="space-y-2"><legend className="font-semibold">Análise curricular</legend>
    {campo('matriz_destino','Matriz de destino e versão')}
    {f.disciplinas.map((d,i)=><div key={i} className="grid gap-2 rounded border border-linha p-2 sm:grid-cols-3">
     <Campo rotulo="Disciplina de origem"><input className="campo" value={d.nome} onChange={e=>item(i,{nome:e.target.value})}/></Campo>
     <Campo rotulo="Carga de origem"><input className="campo" type="number" min={1} max={1000} value={d.carga||''} onChange={e=>item(i,{carga:Number(e.target.value)})}/></Campo>
     <Campo rotulo="Unidade da carga"><select className="campo" value={d.unidade??''} onChange={e=>item(i,{unidade:e.target.value})}><option value="">Selecionar</option><option value="hora_relogio">Hora-relógio</option><option value="hora_aula">Hora-aula</option></select></Campo>
     <Campo rotulo="Nota numérica de origem"><input className="campo" value={d.nota??''} onChange={e=>item(i,{nota:e.target.value})}/></Campo>
     <Campo rotulo="Disciplina equivalente de destino"><input className="campo" value={d.equivalente??''} onChange={e=>item(i,{equivalente:e.target.value})}/></Campo>
     <Campo rotulo="Resultado da análise"><select className="campo" value={d.situacao} onChange={e=>item(i,{situacao:e.target.value})}>{['pendente','aproveitada','parcial','nao_aproveitada'].map(v=><option key={v} value={v}>{rotulo(v)}</option>)}</select></Campo>
     {d.situacao==='parcial'&&<Campo rotulo="Carga aproveitada"><input className="campo" type="number" min={0} max={d.carga} value={d.carga_aproveitada} onChange={e=>item(i,{carga_aproveitada:Number(e.target.value)})}/></Campo>}
     <Campo rotulo="Documento e página da evidência"><input className="campo" value={d.documento_ref??''} onChange={e=>item(i,{documento_ref:e.target.value})}/></Campo>
     <Campo rotulo="Justificativa e critério acadêmico"><textarea className="campo" value={d.justificativa??''} onChange={e=>item(i,{justificativa:e.target.value})}/></Campo>
     <label className="flex items-center gap-2 text-xs"><input type="checkbox" checked={d.origem_concluida??false} onChange={e=>item(i,{origem_concluida:e.target.checked})}/>Conclusão na origem comprovada</label>
     <button className="btn btn-fantasma btn-peq" onClick={()=>setEd({...f,disciplinas:f.disciplinas.filter((_,j)=>i!==j)})}>Remover disciplina</button>
    </div>)}
    <button className="btn btn-sec btn-peq" onClick={()=>setEd({...f,disciplinas:[...f.disciplinas,{nome:'',carga:0,situacao:'pendente',carga_aproveitada:0}]})}>Adicionar disciplina</button>
    <Campo rotulo="Parecer curricular"><textarea className="campo" value={f.parecer} onChange={e=>setEd({...f,parecer:e.target.value})}/></Campo>
    {campo('remanescentes','Componentes remanescentes, pré-requisitos e oferta a conferir')}
    <button className="btn btn-sec btn-peq" onClick={()=>agir('rascunho',cargaAnalise())}>Salvar rascunho da análise</button>
   </fieldset>
   <fieldset disabled={!p.decidir||!emAnalise||enviando} className="space-y-2"><legend className="font-semibold">Decisão da coordenação</legend>
    {campo('periodo_confirmado','Período confirmado pela coordenação','number')}{campo('fundamento_periodo','Fundamento do período e norma acadêmica aplicável')}
    <button className="btn btn-ok btn-peq" onClick={()=>{if(window.confirm('Confirmar o parecer e o período? O resultado ficará disponível ao candidato. Retificações exigem reabertura justificada.'))agir('decidir',cargaAnalise());}}>Confirmar parecer e período</button>
   </fieldset>
   {a?.status==='concluida'&&<Aviso>Período confirmado: {fluxo.dados.periodo_confirmado}º · {a.carga_aproveitada} h aproveitadas. Matriz: {fluxo.dados.matriz_destino}. {a.parecer}</Aviso>}
   <details><summary className="cursor-pointer font-semibold">Enquadramento financeiro</summary><fieldset disabled={!p.financeiro||estado==='concluido'||enviando} className="mt-2 space-y-2">
    {campo('enquadramento_financeiro','Condição validada pela área responsável')}{campo('edital_ref','Edital ou ato institucional aplicável')}
    <button className="btn btn-sec btn-peq" onClick={()=>agir('enquadrar',f.dados)}>Registrar enquadramento</button>
   </fieldset></details>
   {['decidido','aguardando_autorizacao','aguardando_lancamento'].includes(estado)&&<fieldset disabled={!p.triar||enviando} className="space-y-2"><legend className="font-semibold">Conferência para lançamento</legend>
    <Campo rotulo="Classificação documental validada"><select className="campo" value={f.dados.tempestividade??''} onChange={e=>mudar('tempestividade',e.target.value)}><option value="">Aguardando validação institucional</option><option value="tempestivo">Dentro do prazo aplicável</option><option value="intempestivo">Fora do prazo aplicável</option></select></Campo>
    {campo('fundamento_tempestividade','Fundamento e evidência da classificação')}
    <button className="btn btn-sec btn-peq" onClick={()=>agir('classificar',f.dados)}>Registrar classificação</button>
   </fieldset>}
   {estado==='aguardando_autorizacao'&&<fieldset disabled={!p.autorizar||enviando} className="space-y-2"><legend className="font-semibold">Autorização expressa da Pró-Reitoria</legend>
    <Campo rotulo="Despacho para este protocolo e versão do parecer"><textarea className="campo" value={despacho} onChange={e=>setDespacho(e.target.value)}/></Campo>
    <button className="btn btn-sec btn-peq" onClick={()=>agir('autorizar',{ato_autorizacao:despacho})}>Autorizar lançamento desta análise</button>
   </fieldset>}
   {estado==='aguardando_lancamento'&&<fieldset disabled={!p.lancar||enviando} className="space-y-2"><legend className="font-semibold">Registro pela Secretaria</legend><Aviso>Registre o comprovante do lançamento realizado no sistema acadêmico. Esta ação não efetua integração externa.</Aviso>
    <Campo rotulo="Referência do comprovante de lançamento"><input className="campo" value={comprovante} onChange={e=>setComprovante(e.target.value)}/></Campo>
    <button className="btn btn-ok btn-peq" onClick={()=>agir('lancar',{comprovante_lancamento:comprovante})}>Registrar lançamento realizado</button>
   </fieldset>}
   <details><summary className="cursor-pointer font-semibold">Comunicação ao candidato</summary>
    <p className="nota my-2">Texto para revisão e envio manual pelo atendimento. A confirmação registra uma comunicação já realizada.</p>
    <textarea aria-label="Texto da comunicação" className="campo" rows={6} value={comunicacao||textoComunicacaoEstudo(op,fluxo.dados,estado)} onChange={e=>setComunicacao(e.target.value)}/>
    <Campo rotulo="Comprovante ou canal e referência do atendimento"><input className="campo" value={comprovante} onChange={e=>setComprovante(e.target.value)}/></Campo>
    <button className="btn btn-sec btn-peq mt-2" disabled={!p.triar||enviando} onClick={()=>agir('comunicar',{texto:comunicacao||textoComunicacaoEstudo(op,fluxo.dados,estado),comprovante})}>Registrar comunicação realizada</button>
   </details>
   {!emAnalise&&p.decidir&&<button className="btn btn-sec btn-peq" disabled={enviando} onClick={()=>{const motivo=window.prompt('Justificativa da retificação (o parecer anterior será preservado):');if(motivo)agir('reabrir',{motivo});}}>Reabrir para retificação</button>}
   <details><summary className="cursor-pointer font-semibold">Histórico de versões</summary><ol className="mt-2 space-y-1 text-xs">{r.dados.historico.map(h=><li key={h.versao}>Versão {h.versao} · {rotulo(h.acao)} · {h.por} · {dataHora(h.em)} · {SITUACOES_ESTUDO[h.status]??h.status}</li>)}</ol></details>
  </>}
  </>}
  {p.designar&&<details><summary className="cursor-pointer font-semibold">Autoridades institucionais para protocolos fora do prazo</summary>
   <Aviso>Cadastre somente a autoridade formal da Pró-Reitoria de Administração e Finanças ou de Graduação e Ensino, com referência ao ato. A pessoa precisa de acesso ativo à gestão ou reitoria desta instituição.</Aviso>
   <ul className="my-2 text-xs">{r.dados.autoridades.map(v=><li key={v.usuario_id}>{v.nome} · {v.cargo==='proadm'?'Administração e Finanças':'Graduação e Ensino'} · {v.ato} <button className="btn btn-fantasma btn-peq" disabled={enviando} onClick={()=>{const motivo=window.prompt('Ato ou justificativa de revogação:');if(motivo)void fazer(async()=>{await api.designarAutoridadeEstudo(r.dados!.ies_id,v.usuario_id,v.cargo,motivo,true);setRecarga(n=>n+1);return 'Designação revogada.';});}}>Revogar</button></li>)}</ul>
   <div className="grid gap-2 sm:grid-cols-2"><Campo rotulo="Pessoa formalmente designada"><select className="campo" value={autoridade.usuario} onChange={e=>setAutoridade({...autoridade,usuario:e.target.value})}><option value="">Selecionar pessoa da equipe</option>{r.dados.equipe_autorizavel.map(u=><option key={u.id} value={u.id}>{u.nome}</option>)}</select></Campo>
    <Campo rotulo="Pró-Reitoria"><select className="campo" value={autoridade.cargo} onChange={e=>setAutoridade({...autoridade,cargo:e.target.value})}><option value="prograd">Graduação e Ensino</option><option value="proadm">Administração e Finanças</option></select></Campo>
    <Campo rotulo="Ato formal de designação"><input className="campo" value={autoridade.ato} onChange={e=>setAutoridade({...autoridade,ato:e.target.value})}/></Campo>
   </div><button className="btn btn-sec btn-peq mt-2" disabled={enviando} onClick={()=>void fazer(async()=>{await api.designarAutoridadeEstudo(r.dados!.ies_id,autoridade.usuario,autoridade.cargo,autoridade.ato);setRecarga(n=>n+1);return 'Designação registrada com referência ao ato.';})}>Registrar designação formal</button>
  </details>}
  {ed&&<p className="nota" role="status">Há alterações locais ainda não registradas.</p>}
 </section>;
}
