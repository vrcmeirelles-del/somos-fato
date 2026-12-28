// Chamadas tipadas às RPCs. Cada função corresponde a uma RPC homologada no Supabase.
import { criarCliente, type Cliente, type Config, ErroApi } from './supabase';
import type {
  AcessosIes, Bi, Detalhe, Estrutura, Eu, EventoAuditoria, Fila, IesMaster, ItemOportunidade, Pagina, Pendencia, PropostaLista,
  ResultadoMaim, StatusProposta, Etapa, Dimensao, Canal, Papel, Central, ItemAgenda, Permissoes, Exportacao, Planejamento, RegistroConcorrencia, Campanhas, Funis, FunilOportunidade, VersaoFunil, Performance, Recuperacao, Recuperavel, Academia, Relacionamento, Formulario, SolicitacaoTitular, DocumentosOp, Evento, Seletivo, Comunicacao, FormularioPublico, PortalDados, ItemChecklist, PortalSeletivo, PortalMatricula, Bolsas, PortalBolsas, Rematricula, PortalRematricula, Casos, Campo, LeadCampo, Pesquisas, PortalPesquisa, CriterioBanca, Banca, Aproveitamento, DisciplinaAproveitamento, Conversas, Financeiro, Polos, Egressos, Automacoes, BiExecutivo, Implantacao, Convite, ConvitePublico, DadosAceite, CodigoAceite, ComprovanteAceite, Agente, FilaRegistro, Dossie, PortalCadastro, Paginas, PaginaPublica, Segmentos, PreviaSegmento, FiltroSegmento, Disparo, Fluxo, Envios, Marketing, ResultadoImportacao, DescadastroPublico, Scripts, Reputacao, Coach, CoachResumo, Videos, VideosOp, EnvioVideo, VideoPublico,
  PainelWa, ConversaWa, AlunosVertice, PainelVendedor, PainelComissoes, LinkVendedor,
} from './tipos';

let cliente: Cliente | null = null;
let configuracao: Config | null = null;

export async function iniciar(): Promise<Config> {
  if (configuracao) return configuracao;
  const r = await fetch('/config.json');
  const cfg = (r.ok && (r.headers.get('content-type') || '').includes('json')
    ? await r.json().catch(() => null)
    : null) as Config | null;
  if (!cfg) throw new ErroApi('Configuração do sistema ausente (config.json). Verifique a publicação.', 500);
  if (cfg.modo !== 'supabase' || !cfg.supabase_url || !cfg.supabase_chave_publicavel) {
    throw new ErroApi('Esta interface exige o modo Supabase (M360_SUPABASE_URL e M360_SUPABASE_CHAVE_PUBLICAVEL).', 500);
  }
  cliente = criarCliente(cfg.supabase_url, cfg.supabase_chave_publicavel);
  configuracao = cfg;
  return cfg;
}
// Sem internet (modo feira), a casca da aplicação usa a última leitura de perfil e estrutura desta aba.
// Só falha de rede usa o cache; erro do banco (permissão, 2FA) nunca é mascarado.
async function comCache<T>(chave: string, fn: () => Promise<T>): Promise<T> {
  try {
    const v = await fn();
    try { sessionStorage.setItem(chave, JSON.stringify(v)); } catch { /* sem storage */ }
    return v;
  } catch (e) {
    if (e instanceof ErroApi) throw e;
    try { const v = sessionStorage.getItem(chave); if (v) return JSON.parse(v) as T; } catch { /* sem storage */ }
    throw e;
  }
}

function c(): Cliente {
  if (!cliente) throw new ErroApi('Cliente não iniciado', 500);
  return cliente;
}
// O banco tem a migração 10 (CRM avançado)? Sonda barata, memorizada por IES. Sem ela, a interface usa o modo básico.
const sondas = new Map<number, Promise<boolean>>();
export function temCrmAvancado(ies: number): Promise<boolean> {
  if (!sondas.has(ies)) {
    sondas.set(ies, c().rpc('rpc_listar_oportunidades', { p_ies: ies, p_pagina: 1, p_por_pagina: 1, p_busca: 'sonda' })
      .then(() => true)
      .catch((e: ErroApi) => { if (e.codigo === 'PGRST202' || e.status === 404) return false; sondas.delete(ies); throw e; }));
  }
  return sondas.get(ies)!;
}
const chave = () => (crypto.randomUUID ? crypto.randomUUID() : `${Date.now()}-${Math.random().toString(36).slice(2)}`);

export const api = {
  entrar: (email: string, senha: string) => c().entrar(email, senha),
  sair: () => { try { Object.keys(sessionStorage).filter((k) => k.startsWith('m360_cache_')).forEach((k) => sessionStorage.removeItem(k)); } catch { /* sem storage */ } return c().sair(); },
  eu: () => comCache('m360_cache_eu', () => c().rpc<Eu>('rpc_me')),
  segurancaConta: () => c().rpc<{ aal: string; tem_fator: boolean; exigido: boolean; ok: boolean; ies_que_exigem: string[] }>('rpc_seguranca_conta'),
  fatores: () => c().fatores(),
  cadastrarTotp: () => c().cadastrarTotp(),
  verificarTotp: (fator: string, codigo: string) => c().verificarTotp(fator, codigo),
  removerFator: (fator: string) => c().removerFator(fator),
  pedirRedefinicao: (email: string) => c().pedirRedefinicao(email, `${location.origin}/redefinir-senha`),
  assumirRecuperacao: (fragmento: string) => c().assumirRecuperacao(fragmento),
  alterarSenha: (nova: string) => c().alterarSenha(nova),
  situacao2fa: (ies: number) => c().rpc<{ exigir_2fa: boolean; equipe: { nome: string; com_fator: boolean }[] }>('rpc_situacao_2fa', { p_ies: ies }),
  configurar2fa: (ies: number, exigir: boolean) => c().rpc<{ exigir_2fa: boolean; usuarios_sem_fator: number }>('rpc_configurar_2fa', { p_ies: ies, p_exigir: exigir }),
  estrutura: (ies: number) => comCache(`m360_cache_estrutura_${ies}`, () => c().rpc<Estrutura>('rpc_estrutura', { p_ies: ies })),
  central: (ies: number, coorte: string, filtros: Record<string, string>) =>
    c().rpc<Central>('rpc_central', { p_ies: ies, p_coorte: coorte, p_filtros: Object.fromEntries(Object.entries(filtros).filter(([, v]) => v)) }),
  metas: (ies: number, coorte: string) => c().rpc<{ curso_id: number; meta: number }[]>('rpc_metas', { p_ies: ies, p_coorte: coorte }),
  bi: (ies: number, coorte: string, agrupar = 'curso') => c().rpc<Bi>('rpc_bi', { p_ies: ies, p_coorte: coorte, p_agrupar: agrupar }),
  fila: (ies: number) => c().rpc<Fila>('rpc_fila', { p_ies: ies }),
  cicloMaim: (ies: number) => c().rpc<ResultadoMaim>('rpc_ciclo_maim', { p_ies: ies }),
  concluirTarefa: (tarefa: number, resultado: string) => c().rpc<{ id: number; status: string; motivo: string | null }>('rpc_concluir_tarefa', { p_tarefa: tarefa, p_resultado: resultado }),
  dispararTarefa: (tarefa: number) => c().rpc<{ enviado: false; motivo: string; elegivel: boolean }>('rpc_disparar_tarefa', { p_tarefa: tarefa }),
  // Parâmetros novos (migração 10) só são enviados quando usados: a chamada básica funciona também no banco anterior.
  oportunidades: (ies: number, f: { etapa?: Etapa; coorte?: string; curso?: number; pagina?: number; porPagina?: number;
    busca?: string; forma?: string; somenteMeus?: boolean; slaAtrasado?: boolean }) =>
    c().rpc<Pagina<ItemOportunidade>>('rpc_listar_oportunidades', {
      p_ies: ies, p_etapa: f.etapa ?? null, p_coorte: f.coorte ?? null, p_pagina: f.pagina ?? 1, p_por_pagina: f.porPagina ?? 25, p_curso: f.curso ?? null,
      ...(f.busca ? { p_busca: f.busca } : {}), ...(f.forma ? { p_forma: f.forma } : {}),
      ...(f.somenteMeus ? { p_somente_meus: true } : {}), ...(f.slaAtrasado ? { p_sla_atrasado: true } : {}) }),
  criarOportunidade: (ies: number, dados: Record<string, unknown>) =>
    c().rpc<{ id: number; duplicada: boolean; versao: number; etapa: Etapa; repeticao?: boolean }>('rpc_criar_oportunidade', { p_ies: ies, p_dados: dados, p_chave: chave() }),
  detalhe: (op: number) => c().rpc<Detalhe>('rpc_detalhe', { p_op: op }),
  moverEtapa: (op: number, para: Etapa, versao: number, motivo?: string) =>
    c().rpc<{ id: number; etapa: Etapa; versao: number }>('rpc_mover_etapa', { p_op: op, p_para: para, p_versao: versao, p_motivo: motivo ?? null, p_chave: chave() }),
  validar: (op: number, dimensao: Dimensao, resultado: string, evidencia: string, versao: number) =>
    c().rpc<{ versao: number }>('rpc_validar', { p_op: op, p_dimensao: dimensao, p_resultado: resultado, p_evidencia: evidencia, p_versao: versao }),
  confirmar: (op: number, versao: number) => c().rpc<{ versao: number }>('rpc_confirmar', { p_op: op, p_versao: versao }),
  cancelar: (op: number, versao: number, motivo: string) => c().rpc<{ versao: number }>('rpc_cancelar', { p_op: op, p_versao: versao, p_motivo: motivo }),
  criarProposta: (op: number, desconto: number, validadeDias: number) =>
    c().rpc<{ id: number; status: StatusProposta; valor_final_centavos: number; limite_pct: number }>('rpc_criar_proposta', { p_op: op, p_desconto: desconto, p_validade_dias: validadeDias }),
  decidirProposta: (proposta: number, decisao: 'aprovar' | 'rejeitar') => c().rpc<{ id: number; status: StatusProposta }>('rpc_decidir_proposta', { p_proposta: proposta, p_decisao: decisao }),
  aceitarProposta: (proposta: number) => c().rpc<{ id: number; status: StatusProposta }>('rpc_aceitar_proposta', { p_proposta: proposta }),
  propostas: (ies: number, status: StatusProposta) => c().rpc<PropostaLista[]>('rpc_listar_propostas', { p_ies: ies, p_status: status }),
  optout: (op: number, canal: Canal) => c().rpc<{ canal: Canal; tarefas_suprimidas: number }>('rpc_optout', { p_op: op, p_canal: canal }),
  anonimizar: (op: number) => c().rpc<{ anonimizada: true }>('rpc_anonimizar', { p_op: op }),
  registrarInteracao: (op: number, tipo: string, resumo: string) => c().rpc<{ id: number }>('rpc_registrar_interacao', { p_op: op, p_tipo: tipo, p_resumo: resumo }),
  registrarObjecao: (op: number, categoria: string, descricao: string) => c().rpc<{ id: number }>('rpc_registrar_objecao', { p_op: op, p_categoria: categoria, p_descricao: descricao }),
  tratarObjecao: (objecao: number, status: string, tratamento: string) => c().rpc('rpc_tratar_objecao', { p_objecao: objecao, p_status: status, p_tratamento: tratamento }),
  agendar: (op: number, quando: string, descricao: string, canal?: string) => c().rpc<{ id: number }>('rpc_agendar', { p_op: op, p_quando: quando, p_descricao: descricao, p_canal: canal ?? null }),
  agenda: (ies: number, de: string, ate: string) => c().rpc<ItemAgenda[]>('rpc_agenda', { p_ies: ies, p_de: de, p_ate: ate }),
  reatribuir: (op: number, responsavel: string, motivo: string) => c().rpc<{ tarefas_transferidas: number }>('rpc_reatribuir', { p_op: op, p_responsavel: responsavel, p_motivo: motivo }),
  atendentes: (ies: number, curso?: number) => c().rpc<{ id: string; nome: string }[]>('rpc_atendentes', { p_ies: ies, p_curso: curso ?? null }),
  permissoes: (ies: number) => c().rpc<Permissoes>('rpc_permissoes', { p_ies: ies }),
  exportar: (ies: number, coorte?: string, curso?: number) =>
    c().rpc<Exportacao>('rpc_exportar_oportunidades', { p_ies: ies, p_coorte: coorte || null, p_curso: curso ?? null }),
  planejamento: (ies: number, coorte: string) => c().rpc<Planejamento>('rpc_planejamento', { p_ies: ies, p_coorte: coorte }),
  salvarPlano: (ies: number, dados: Record<string, unknown>, id?: number, versao?: number) =>
    c().rpc<{ id: number; versao: number }>('rpc_salvar_plano', { p_ies: ies, p_dados: dados, p_id: id ?? null, p_versao: versao ?? null }),
  planoStatus: (plano: number, acao: string, justificativa?: string) => c().rpc<{ status: string }>('rpc_plano_status', { p_plano: plano, p_acao: acao, p_justificativa: justificativa ?? null }),
  salvarObjetivo: (plano: number, dados: Record<string, unknown>, id?: number) => c().rpc<{ id: number }>('rpc_salvar_objetivo', { p_plano: plano, p_dados: dados, p_id: id ?? null }),
  salvarAcao: (plano: number, dados: Record<string, unknown>, id?: number) => c().rpc<{ id: number }>('rpc_salvar_acao', { p_plano: plano, p_dados: dados, p_id: id ?? null }),
  concorrencia: (ies: number) => c().rpc<RegistroConcorrencia[]>('rpc_concorrencia', { p_ies: ies }),
  registrarConcorrencia: (ies: number, dados: Record<string, unknown>) => c().rpc<{ id: number }>('rpc_registrar_concorrencia', { p_ies: ies, p_dados: dados }),
  revisarConcorrencia: (id: number) => c().rpc('rpc_revisar_concorrencia', { p_id: id }),
  campanhas: (ies: number, coorte: string) => c().rpc<Campanhas>('rpc_campanhas', { p_ies: ies, p_coorte: coorte }),
  salvarCampanha: (ies: number, dados: Record<string, unknown>, id?: number, versao?: number) =>
    c().rpc<{ id: number; versao: number }>('rpc_salvar_campanha', { p_ies: ies, p_dados: dados, p_id: id ?? null, p_versao: versao ?? null }),
  lancarCusto: (campanha: number, data: string, valor: number, descricao: string) =>
    c().rpc<{ id: number; repeticao: boolean }>('rpc_lancar_custo', { p_campanha: campanha, p_data: data, p_valor_centavos: valor, p_descricao: descricao, p_chave: chave() }),
  estornarCusto: (custo: number, motivo: string) => c().rpc('rpc_estornar_custo', { p_custo: custo, p_motivo: motivo }),
  funis: (ies: number) => c().rpc<Funis>('rpc_funis', { p_ies: ies }),
  funilOportunidade: (op: number) => c().rpc<FunilOportunidade>('rpc_funil_oportunidade', { p_op: op }),
  salvarFunil: (ies: number, dados: Record<string, unknown>, id?: number) => c().rpc<{ id: number; versao_id?: number }>('rpc_salvar_funil', { p_ies: ies, p_dados: dados, p_id: id ?? null }),
  novaVersao: (funil: number) => c().rpc<{ versao_id: number; versao: number }>('rpc_nova_versao', { p_funil: funil }),
  salvarVersao: (versao: number, dados: Record<string, unknown>) => c().rpc<VersaoFunil>('rpc_salvar_versao', { p_versao: versao, p_dados: dados }),
  publicarVersao: (versao: number) => c().rpc<{ versao: number; arquivada: number | null }>('rpc_publicar_versao', { p_versao: versao }),
  moverSubetapa: (op: number, ordem: number, versao: number) => c().rpc<{ versao: number }>('rpc_mover_subetapa', { p_op: op, p_ordem: ordem, p_versao: versao }),
  performance: (ies: number, coorte: string, filtros: Record<string, string>) =>
    c().rpc<Performance>('rpc_performance', { p_ies: ies, p_coorte: coorte, p_filtros: Object.fromEntries(Object.entries(filtros).filter(([k, v]) => v && k !== 'campanha_id')) }),
  recuperacao: (ies: number) => c().rpc<Recuperacao>('rpc_recuperacao', { p_ies: ies }),
  recuperaveis: (ies: number, carencia: number, motivo?: string, curso?: number) =>
    c().rpc<Recuperavel[]>('rpc_recuperaveis', { p_ies: ies, p_carencia: carencia, p_motivo: motivo || null, p_curso: curso ?? null }),
  salvarProtocolo: (ies: number, dados: Record<string, unknown>, id?: number) => c().rpc<{ id: number }>('rpc_salvar_protocolo', { p_ies: ies, p_dados: dados, p_id: id ?? null }),
  selecionarRecuperacao: (protocolo: number, ops: number[]) =>
    c().rpc<{ selecionadas: number; recusadas: { id: number; motivo: string }[] }>('rpc_selecionar_recuperacao', { p_protocolo: protocolo, p_ops: ops, p_atribuir: null }),
  tratarRecuperacao: (item: number, acao: string, observacao?: string) =>
    c().rpc<{ oportunidade: number | null }>('rpc_tratar_recuperacao', { p_item: item, p_acao: acao, p_observacao: observacao ?? null }),
  salvarSprint: (ies: number, dados: Record<string, unknown>, id?: number) => c().rpc<{ id: number }>('rpc_salvar_sprint', { p_ies: ies, p_dados: dados, p_id: id ?? null }),
  salvarItemSprint: (sprint: number, dados: Record<string, unknown>, id?: number) => c().rpc<{ id: number }>('rpc_salvar_item_sprint', { p_sprint: sprint, p_dados: dados, p_id: id ?? null }),
  academia: (ies: number) => c().rpc<Academia>('rpc_academia', { p_ies: ies }),
  concluirModulo: (modulo: number) => c().rpc('rpc_concluir_modulo', { p_modulo: modulo }),
  salvarAvaliacao: (ies: number, dados: Record<string, unknown>, finalizar: boolean, id?: number) =>
    c().rpc<{ id: number; status: string; consolidado: number | null }>('rpc_salvar_avaliacao', { p_ies: ies, p_dados: dados, p_id: id ?? null, p_finalizar: finalizar }),
  salvarPdi: (ies: number, dados: Record<string, unknown>, id?: number) => c().rpc<{ id: number }>('rpc_salvar_pdi', { p_ies: ies, p_dados: dados, p_id: id ?? null }),
  salvarRubrica: (ies: number, acao: string, rubrica: number, criterios?: unknown[]) =>
    c().rpc<{ id: number }>('rpc_salvar_rubrica', { p_ies: ies, p_acao: acao, p_rubrica: rubrica, p_criterios: criterios ?? null }),
  salvarCenario: (ies: number, dados: Record<string, unknown>) => c().rpc<{ id: number }>('rpc_salvar_cenario', { p_ies: ies, p_dados: dados }),
  relacionamento: (ies: number, coorte: string) => c().rpc<Relacionamento>('rpc_relacionamento', { p_ies: ies, p_coorte: coorte }),
  registrarVinculo: (op: number, marco: string, situacao: string, data: string, observacao?: string) =>
    c().rpc('rpc_registrar_vinculo', { p_op: op, p_marco: marco, p_situacao: situacao, p_data: data, p_observacao: observacao ?? null }),
  onboardingItem: (op: number, item: string, concluido: boolean) => c().rpc('rpc_onboarding_item', { p_op: op, p_item: item, p_concluido: concluido }),
  configurarRelacionamento: (ies: number, onboarding: string[] | null, programa: string | null) =>
    c().rpc('rpc_configurar_relacionamento', { p_ies: ies, p_onboarding: onboarding, p_programa: programa }),
  salvarEmbaixador: (op: number, aceite: string, status = 'ativo') => c().rpc<{ id: number }>('rpc_salvar_embaixador', { p_op: op, p_aceite_em: aceite, p_status: status }),
  criarIndicacao: (ies: number, dados: Record<string, unknown>) => c().rpc<{ codigo: string }>('rpc_criar_indicacao', { p_ies: ies, p_dados: dados }),
  indicacoes: (ies: number) => c().rpc<{ id: number; codigo: string; indicador_tipo: string; indicador_nome: string; leads: number }[]>('rpc_indicacoes', { p_ies: ies }),
  // P4: captação digital, portal, documentos, eventos, seletivo, matrícula online, comunicação e integrações
  formularios: (ies: number) => c().rpc<Formulario[]>('rpc_formularios', { p_ies: ies }),
  salvarFormulario: (ies: number, dados: Record<string, unknown>, id?: number) => c().rpc<{ id: number }>('rpc_salvar_formulario', { p_ies: ies, p_dados: dados, p_id: id ?? null }),
  vincularEventoFormulario: (form: number, evento: number | null) => c().rpc('rpc_vincular_evento_formulario', { p_formulario: form, p_evento: evento }),
  gerarAcessoPortal: (op: number) => c().rpc<{ token: string; validade_dias: number }>('rpc_gerar_acesso_portal', { p_op: op }),
  solicitacoesTitular: (ies: number) => c().rpc<SolicitacaoTitular[]>('rpc_solicitacoes_titular', { p_ies: ies }),
  tratarSolicitacao: (id: number, status: string, resposta: string) => c().rpc('rpc_tratar_solicitacao', { p_id: id, p_status: status, p_resposta: resposta }),
  documentos: (op: number) => c().rpc<DocumentosOp>('rpc_documentos', { p_op: op }),
  bolsas: (ies: number, op?: number) => c().rpc<Bolsas>('rpc_bolsas', { p_ies: ies, p_op: op ?? null }),
  salvarProgramaBolsa: (ies: number, dados: Record<string, unknown>, id?: number) => c().rpc<{ id: number }>('rpc_salvar_programa_bolsa', { p_ies: ies, p_dados: dados, p_id: id ?? null }),
  solicitarBolsa: (op: number, programa: number, percentual: number, obs?: string) => c().rpc('rpc_solicitar_bolsa', { p_op: op, p_programa: programa, p_percentual: percentual, p_observacao: obs ?? null }),
  decidirBolsa: (id: number, status: string, justificativa: string, percentual?: number) => c().rpc('rpc_decidir_bolsa', { p_id: id, p_status: status, p_justificativa: justificativa, p_percentual: percentual ?? null }),
  etapaBolsa: (id: number, etapa: string) => c().rpc('rpc_etapa_bolsa', { p_id: id, p_etapa: etapa }),
  cancelarBolsa: (id: number, motivo: string) => c().rpc('rpc_cancelar_bolsa', { p_id: id, p_motivo: motivo }),
  rematricula: (ies: number) => c().rpc<Rematricula>('rpc_rematricula', { p_ies: ies }),
  salvarCampanhaRematricula: (ies: number, dados: Record<string, unknown>, id?: number) => c().rpc<{ id: number }>('rpc_salvar_campanha_rematricula', { p_ies: ies, p_dados: dados, p_id: id ?? null }),
  statusCampanhaRematricula: (id: number, status: string) => c().rpc<{ novos_elegiveis: number }>('rpc_status_campanha_rematricula', { p_id: id, p_status: status }),
  tratarRematricula: (id: number, acao: string, motivo?: string, categoria?: string) => c().rpc('rpc_tratar_rematricula', { p_id: id, p_acao: acao, p_motivo: motivo ?? null, p_categoria: categoria ?? null }),
  casos: (ies: number, op?: number) => c().rpc<Casos>('rpc_casos', { p_ies: ies, p_op: op ?? null }),
  abrirCaso: (op: number, motivo: string, descricao: string, prioridade: string) => c().rpc<{ id: number; responsavel: string | null }>('rpc_abrir_caso', { p_op: op, p_motivo: motivo, p_descricao: descricao, p_prioridade: prioridade }),
  atenderCaso: (id: number, acao: string, texto?: string, agendado?: string, responsavel?: string) =>
    c().rpc('rpc_atender_caso', { p_id: id, p_acao: acao, p_texto: texto ?? null, p_agendado_para: agendado ?? null, p_responsavel: responsavel ?? null }),
  salvarTrilha: (ies: number, motivo: string, dados: Record<string, unknown>) => c().rpc('rpc_salvar_trilha', { p_ies: ies, p_motivo: motivo, p_dados: dados }),
  campo: (ies: number) => c().rpc<Campo>('rpc_campo', { p_ies: ies }),
  salvarEscola: (ies: number, dados: Record<string, unknown>, id?: number) => c().rpc<{ id: number }>('rpc_salvar_escola', { p_ies: ies, p_dados: dados, p_id: id ?? null }),
  salvarVisita: (ies: number, dados: Record<string, unknown>, id?: number) => c().rpc<{ id: number; codigo: string }>('rpc_salvar_visita', { p_ies: ies, p_dados: dados, p_id: id ?? null }),
  captarCampo: (visita: number, leads: LeadCampo[]) => c().rpc<{ recebidos: number; ja_sincronizados: number; contatos_existentes: number; rejeitados: { id_local: string; nome: string; motivo: string }[] }>('rpc_captar_campo', { p_visita: visita, p_leads: leads }),
  pesquisas: (ies: number) => c().rpc<Pesquisas>('rpc_pesquisas', { p_ies: ies }),
  salvarPesquisa: (ies: number, dados: Record<string, unknown>, id?: number) => c().rpc<{ id: number }>('rpc_salvar_pesquisa', { p_ies: ies, p_dados: dados, p_id: id ?? null }),
  configurarBanca: (processo: number, rubrica: CriterioBanca[], minimos: number, divergencia?: number) =>
    c().rpc('rpc_configurar_banca', { p_processo: processo, p_rubrica: rubrica, p_minimos: minimos, p_divergencia: divergencia ?? null }),
  banca: (candidatura: number) => c().rpc<Banca>('rpc_banca', { p_candidatura: candidatura }),
  avaliarBanca: (candidatura: number, notas: Record<string, number>, parecer: string) => c().rpc('rpc_avaliar_banca', { p_candidatura: candidatura, p_notas: notas, p_parecer: parecer }),
  aproveitamento: (op: number) => c().rpc<Aproveitamento>('rpc_aproveitamento', { p_op: op }),
  salvarAproveitamento: (op: number, dados: Record<string, unknown>, concluir = false) => c().rpc<{ carga_aproveitada: number; status: string }>('rpc_salvar_aproveitamento', { p_op: op, p_dados: dados, p_concluir: concluir }),
  conversas: (ies: number) => c().rpc<Conversas>('rpc_conversas', { p_ies: ies }),
  registrarRecebida: (op: number, tipo: string, texto: string, quando?: string) => c().rpc('rpc_registrar_recebida', { p_op: op, p_tipo: tipo, p_texto: texto, p_recebida_em: quando ?? null }),
  financeiro: (ies: number, dias = 30) => c().rpc<Financeiro>('rpc_financeiro', { p_ies: ies, p_dias: dias }),
  importarPendencias: (ies: number, linhas: Record<string, string>[]) => c().rpc<{ importadas: number; rejeitadas: { linha: number; motivo: string }[] }>('rpc_importar_pendencias', { p_ies: ies, p_linhas: linhas }),
  negociarPendencia: (id: number, situacao: string, acordo: string) => c().rpc('rpc_negociar_pendencia', { p_id: id, p_situacao: situacao, p_acordo: acordo }),
  bloquearInadimplentes: (campanha: number, dias: number) => c().rpc<{ bloqueadas: number }>('rpc_bloquear_inadimplentes', { p_campanha: campanha, p_dias: dias }),
  polos: (ies: number, coorte?: string) => c().rpc<Polos>('rpc_polos', { p_ies: ies, p_coorte: coorte ?? null }),
  salvarPolo: (ies: number, campus: number, dados: Record<string, unknown>) => c().rpc('rpc_salvar_polo', { p_ies: ies, p_campus: campus, p_dados: dados }),
  egressos: (ies: number) => c().rpc<Egressos>('rpc_egressos', { p_ies: ies }),
  registrarEgresso: (op: number, conclusao: string, consentimento: boolean, interesses: string[], obs?: string) =>
    c().rpc('rpc_registrar_egresso', { p_op: op, p_conclusao: conclusao, p_consentimento: consentimento, p_interesses: interesses, p_observacao: obs ?? null }),
  ofertarEgresso: (egresso: number, curso: number, coorte: string, forma: string) => c().rpc<{ id: number; duplicada: boolean }>('rpc_ofertar_egresso', { p_egresso: egresso, p_curso: curso, p_coorte: coorte, p_forma: forma }),
  automacoes: (ies: number) => c().rpc<Automacoes>('rpc_automacoes', { p_ies: ies }),
  configurarAutomacao: (ies: number, codigo: string, ativa: boolean, parametros?: Record<string, number>) =>
    c().rpc('rpc_configurar_automacao', { p_ies: ies, p_codigo: codigo, p_ativa: ativa, p_parametros: parametros ?? null }),
  executarAutomacoes: (ies: number) => c().rpc<Record<string, Record<string, unknown>>>('rpc_executar_automacoes', { p_ies: ies }),
  biExecutivo: (coorte: string, ies?: number[]) => c().rpc<BiExecutivo>('rpc_bi_executivo', { p_coorte: coorte, p_ies: ies ?? null }),
  implantacao: (ies: number) => c().rpc<Implantacao>('rpc_implantacao', { p_ies: ies }),
  // migração 40: scripts de objeção
  scripts: (ies: number, categoria?: string) => c().rpc<Scripts>('rpc_scripts', { p_ies: ies, p_categoria: categoria ?? null }),
  salvarScript: (ies: number, dados: Record<string, unknown>, id?: number) => c().rpc<{ id: number }>('rpc_salvar_script', { p_ies: ies, p_dados: dados, p_id: id ?? null }),
  aprovarScripts: (ies: number, ids?: number[], aprovar = true) => c().rpc<{ atualizados: number }>('rpc_aprovar_scripts', { p_ies: ies, p_ids: ids ?? null, p_aprovar: aprovar }),
  usarScript: (op: number, script: number) => c().rpc<{ uso_id: number; objecao_id: number; texto: string }>('rpc_usar_script', { p_op: op, p_script: script }),
  // migração 44: coach ao vivo
  coach: (op: number, mensagem: string, canal = 'whatsapp', categoria?: string) => c().rpc<Coach>('rpc_coach', { p_op: op, p_mensagem: mensagem, p_canal: canal, p_categoria: categoria ?? null }),
  coachUsar: (sugestao: number, script: number) => c().rpc<{ uso_id: number; objecao_id: number; texto: string; sugestao_id: number }>('rpc_coach_usar', { p_sugestao: sugestao, p_script: script }),
  coachResumo: (ies: number, dias = 30) => c().rpc<CoachResumo>('rpc_coach_resumo', { p_ies: ies, p_dias: dias }),
  coachTermo: (ies: number, categoria: string, termo: string, peso: number | null) => c().rpc<{ id?: number; termo: string; peso?: number; removido?: boolean }>('rpc_coach_termo', { p_ies: ies, p_categoria: categoria, p_termo: termo, p_peso: peso }),
  // migração 45: vídeos para o candidato
  videos: (ies: number) => c().rpc<Videos>('rpc_videos', { p_ies: ies }),
  salvarVideo: (ies: number, dados: Record<string, unknown>, id?: number) => c().rpc<{ id: number }>('rpc_salvar_video', { p_ies: ies, p_dados: dados, p_id: id ?? null }),
  aprovarVideo: (id: number, aprovar = true) => c().rpc<{ id: number; aprovado: boolean }>('rpc_aprovar_video', { p_id: id, p_aprovar: aprovar }),
  configurarVideos: (ies: number, endereco: string | null, rastreado: boolean) => c().rpc<{ endereco_publico: string | null }>('rpc_configurar_videos', { p_ies: ies, p_endereco_publico: endereco, p_link_rastreado: rastreado }),
  videosOp: (op: number) => c().rpc<VideosOp>('rpc_videos_op', { p_op: op }),
  enviarVideo: (op: number, video: number, canal: 'whatsapp' | 'email' | 'manual') => c().rpc<EnvioVideo>('rpc_enviar_video', { p_op: op, p_video: video, p_canal: canal }),
  // migração 48: vendedor externo e comissões
  vendedorPainel: (ies?: number) => c().rpc<PainelVendedor>('rpc_vendedor_painel', { p_ies: ies ?? null }),
  vendedorCadastrar: (ies: number, dados: Record<string, unknown>) => c().rpc<{ situacao: 'atribuida' | 'disputa' | 'ja_atribuida'; portal: string | null; mensagem: string; aviso: string | null }>('rpc_vendedor_cadastrar', { p_ies: ies, p_dados: dados }),
  comissoes: (ies: number, filtro: Record<string, unknown> = {}) => c().rpc<PainelComissoes>('rpc_comissoes', { p_ies: ies, p_filtro: filtro }),
  configurarComissoes: (ies: number, dados: Record<string, unknown>) => c().rpc<{ ativo: boolean }>('rpc_comissoes_configurar', { p_ies: ies, p_dados: dados }),
  atualizarVendedor: (ies: number, vendedor: number, dados: Record<string, unknown>) => c().rpc<{ id: number; ativo: boolean; codigo: string }>('rpc_vendedor_atualizar', { p_ies: ies, p_vendedor: vendedor, p_dados: dados }),
  decidirVenda: (op: number, atribuir: boolean, motivo: string) => c().rpc<{ situacao: string; comissao_id: number | null }>('rpc_venda_decidir', { p_op: op, p_atribuir: atribuir, p_motivo: motivo }),
  pagarComissoes: (ies: number, ids: number[], data: string, referencia: string) => c().rpc<{ pagos: number; total_centavos: number }>('rpc_comissoes_pagar', { p_ies: ies, p_ids: ids, p_data: data, p_referencia: referencia }),
  cancelarComissao: (id: number, motivo: string) => c().rpc<{ id: number }>('rpc_comissao_cancelar', { p_id: id, p_motivo: motivo }),
  // migração 47: ponte de alunos com a Vértice
  alunosVertice: (ies: number, filtro = 'todos') => c().rpc<AlunosVertice>('rpc_vertice_alunos', { p_ies: ies, p_filtro: filtro }),
  configurarAlunosVertice: (ies: number, dados: Record<string, unknown>) => c().rpc<{ ativo: boolean; cursos: number; incluidos: number }>('rpc_vertice_alunos_configurar', { p_ies: ies, p_dados: dados }),
  reenviarAlunosVertice: (ies: number, ops: number[]) => c().rpc<{ reenviados: number }>('rpc_vertice_alunos_reenviar', { p_ies: ies, p_ops: ops }),
  // migração 46: atendimento WhatsApp nativo
  waPainel: (ies: number, filtro = 'fila') => c().rpc<PainelWa>('rpc_wa_painel', { p_ies: ies, p_filtro: filtro }),
  waConversa: (id: number) => c().rpc<ConversaWa>('rpc_wa_conversa', { p_id: id }),
  waAssumir: (id: number) => c().rpc<ConversaWa>('rpc_wa_assumir', { p_id: id }),
  waResponder: (id: number, texto: string) => c().rpc<{ mensagem_id: number; status: string }>('rpc_wa_responder', { p_id: id, p_texto: texto }),
  waEnviarVideo: (id: number, video: number) => c().rpc<EnvioVideo & { mensagem_id: number }>('rpc_wa_enviar_video', { p_id: id, p_video: video }),
  waTransferir: (id: number, usuario: string) => c().rpc<ConversaWa>('rpc_wa_transferir', { p_id: id, p_usuario: usuario }),
  waEquipe: (id: number) => c().rpc<{ id: string; nome: string }[]>('rpc_wa_equipe', { p_id: id }),
  waDevolver: (id: number) => c().rpc<ConversaWa>('rpc_wa_devolver', { p_id: id }),
  waEncerrar: (id: number) => c().rpc<ConversaWa>('rpc_wa_encerrar', { p_id: id }),
  waConfigurar: (ies: number, dados: Record<string, unknown>) => c().rpc<{ ativo: boolean; coorte: string }>('rpc_wa_configurar', { p_ies: ies, p_dados: dados }),
  waSimular: (ies: number, telefone: string, nome: string | null, texto: string | null, opcao?: string | null, midia?: string | null) =>
    c().rpc<{ conversa_id: number; duplicada: boolean }>('rpc_wa_simular', { p_ies: ies, p_telefone: telefone, p_nome: nome, p_texto: texto, p_opcao: opcao ?? null, p_midia: midia ?? null }),
  // migração 41: reputação online
  reputacao: (ies: number) => c().rpc<Reputacao>('rpc_reputacao', { p_ies: ies }),
  configurarReputacao: (ies: number, dados: Record<string, unknown>) => c().rpc<Reputacao>('rpc_configurar_reputacao', { p_ies: ies, p_dados: dados }),
  // migração 38: marketing
  paginas: (ies: number) => c().rpc<Paginas>('rpc_paginas', { p_ies: ies }),
  salvarPagina: (ies: number, dados: Record<string, unknown>, id?: number) => c().rpc<{ id: number; slug: string }>('rpc_salvar_pagina', { p_ies: ies, p_dados: dados, p_id: id ?? null }),
  segmentos: (ies: number) => c().rpc<Segmentos>('rpc_segmentos', { p_ies: ies }),
  salvarSegmento: (ies: number, nome: string, filtro: FiltroSegmento, id?: number) => c().rpc<{ id: number }>('rpc_salvar_segmento', { p_ies: ies, p_nome: nome, p_filtro: filtro, p_id: id ?? null }),
  previaSegmento: (ies: number, filtro: FiltroSegmento) => c().rpc<PreviaSegmento>('rpc_previa_segmento', { p_ies: ies, p_filtro: filtro }),
  disparos: (ies: number) => c().rpc<Disparo[]>('rpc_disparos', { p_ies: ies }),
  salvarDisparo: (ies: number, dados: Record<string, unknown>, id?: number) => c().rpc<{ id: number }>('rpc_salvar_disparo', { p_ies: ies, p_dados: dados, p_id: id ?? null }),
  agendarDisparo: (id: number, quando: string) => c().rpc('rpc_agendar_disparo', { p_id: id, p_quando: quando }),
  cancelarDisparo: (id: number) => c().rpc('rpc_cancelar_disparo', { p_id: id }),
  fluxos: (ies: number) => c().rpc<Fluxo[]>('rpc_fluxos', { p_ies: ies }),
  salvarFluxo: (ies: number, dados: Record<string, unknown>, id?: number) => c().rpc<{ id: number }>('rpc_salvar_fluxo', { p_ies: ies, p_dados: dados, p_id: id ?? null }),
  ativarFluxo: (id: number, ativo: boolean) => c().rpc('rpc_ativar_fluxo', { p_id: id, p_ativo: ativo }),
  envios: (ies: number, status?: string) => c().rpc<Envios>('rpc_envios', { p_ies: ies, p_status: status ?? null }),
  configurarEnvios: (ies: number, dados: Record<string, unknown>) => c().rpc('rpc_configurar_envios', { p_ies: ies, p_dados: dados }),
  cancelarPendentes: (ies: number, disparo?: number, fluxo?: number) => c().rpc<{ canceladas: number }>('rpc_cancelar_pendentes', { p_ies: ies, p_disparo: disparo ?? null, p_fluxo: fluxo ?? null }),
  importarLeads: (ies: number, linhas: Record<string, string>[], opcoes: Record<string, unknown>) => c().rpc<ResultadoImportacao>('rpc_importar_leads', { p_ies: ies, p_linhas: linhas, p_opcoes: opcoes }),
  marketing: (ies: number, desde: string, ate: string) => c().rpc<Marketing>('rpc_marketing', { p_ies: ies, p_desde: desde, p_ate: ate }),
  // migração 37
  agente: (ies: number) => c().rpc<Agente>('rpc_agente', { p_ies: ies }),
  configurarAgente: (ies: number, dados: Record<string, unknown>) => c().rpc('rpc_configurar_agente', { p_ies: ies, p_dados: dados }),
  criarChave: (ies: number, nome: string, escopos: string[]) => c().rpc<{ id: number; chave: string; aviso: string }>('rpc_criar_chave_integracao', { p_ies: ies, p_nome: nome, p_escopos: escopos }),
  revogarChave: (id: number) => c().rpc('rpc_revogar_chave_integracao', { p_id: id }),
  salvarFichaCurso: (curso: number, ficha: Record<string, string>) => c().rpc<{ id: number; ficha: Record<string, string> }>('rpc_salvar_ficha_curso', { p_curso: curso, p_ficha: ficha }),
  qualificar: (op: number, q: Record<string, unknown>) => c().rpc('rpc_qualificar', { p_op: op, p_qualificacao: q }),
  filaRegistro: (ies: number, situacao?: string) => c().rpc<FilaRegistro>('rpc_fila_registro', { p_ies: ies, p_situacao: situacao ?? null }),
  dossie: (op: number) => c().rpc<Dossie>('rpc_dossie', { p_op: op }),
  atualizarRegistro: (op: number, situacao: string, numero?: string, observacao?: string) =>
    c().rpc('rpc_atualizar_registro', { p_op: op, p_situacao: situacao, p_numero: numero ?? null, p_observacao: observacao ?? null }),
  convites: (ies: number) => c().rpc<Convite[]>('rpc_convites', { p_ies: ies }),
  criarConvite: (ies: number, dados: Record<string, unknown>) => c().rpc<{ id: number; codigo: string; aviso: string }>('rpc_criar_convite', { p_ies: ies, p_dados: dados }),
  revogarConvite: (id: number) => c().rpc('rpc_revogar_convite', { p_id: id }),
  aceitarConvite: (codigo: string, nome?: string) => c().rpc<{ ies_id: number; papel: string; instituicao: string }>('rpc_aceitar_convite', { p_codigo: codigo, p_nome: nome ?? null }),
  salvarCampus: (ies: number, nome: string, id?: number) => c().rpc('rpc_salvar_campus', { p_ies: ies, p_nome: nome, p_id: id ?? null }),
  salvarCurso: (ies: number, dados: Record<string, unknown>, id?: number) => c().rpc('rpc_salvar_curso', { p_ies: ies, p_dados: dados, p_id: id ?? null }),
  restaurarDemo: (ies: number) => c().rpc<{ registros_apagados: number; oportunidades: number; atendentes_com_leads: number }>('rpc_restaurar_demo', { p_ies: ies }),
  criarDemo: () => c().rpc<{ ies_id: number; oportunidades: number }>('rpc_master_criar_demo', {}),
  cadastrar: (email: string, senha: string) => c().cadastrar(email, senha),
  comprovanteAceite: (op: number) => c().rpc<ComprovanteAceite>('rpc_comprovante_aceite', { p_op: op }),
  enviarDocumento: (op: number, tipo: string, nome: string, base64: string) => c().rpc('rpc_enviar_documento', { p_op: op, p_tipo: tipo, p_nome: nome, p_base64: base64 }),
  baixarDocumento: (doc: number) => c().rpc<{ nome_arquivo: string; mime: string; base64: string }>('rpc_baixar_documento', { p_documento: doc }),
  revisarDocumento: (doc: number, status: string, motivo?: string) => c().rpc('rpc_revisar_documento', { p_documento: doc, p_status: status, p_motivo: motivo ?? null }),
  configurarDocumentos: (ies: number, exigir: boolean | null, item?: Record<string, unknown>) =>
    c().rpc<{ exigir_documentos: boolean; itens: { tipo: string; forma_ingresso: string | null; descricao: string; obrigatorio: boolean; ativo: boolean }[] }>('rpc_configurar_documentos', { p_ies: ies, p_exigir: exigir, p_item: item ?? null }),
  eventos: (ies: number) => c().rpc<Evento[]>('rpc_eventos', { p_ies: ies }),
  salvarEvento: (ies: number, dados: Record<string, unknown>, id?: number) => c().rpc<{ id: number }>('rpc_salvar_evento', { p_ies: ies, p_dados: dados, p_id: id ?? null }),
  inscreverEvento: (evento: number, op: number) => c().rpc('rpc_inscrever_evento', { p_evento: evento, p_op: op }),
  checkin: (inscricao: number, status: string) => c().rpc('rpc_checkin', { p_inscricao: inscricao, p_status: status }),
  seletivo: (ies: number) => c().rpc<Seletivo>('rpc_seletivo', { p_ies: ies }),
  salvarProcesso: (ies: number, dados: Record<string, unknown>, id?: number) => c().rpc<{ id: number }>('rpc_salvar_processo', { p_ies: ies, p_dados: dados, p_id: id ?? null }),
  candidatar: (processo: number, op: number, agenda?: number, enem?: number) => c().rpc('rpc_candidatar', { p_processo: processo, p_op: op, p_agenda: agenda ?? null, p_nota_enem: enem ?? null }),
  avaliarCandidatura: (id: number, dados: Record<string, unknown>) => c().rpc('rpc_avaliar_candidatura', { p_candidatura: id, p_dados: dados }),
  divulgarResultado: (processo: number) => c().rpc('rpc_divulgar_resultado', { p_processo: processo }),
  contratos: (ies: number) => c().rpc<{ aviso: string; versoes: { id: number; versao: number; ativo: boolean; criado_em: string; texto: string; aceites: number }[] }>('rpc_contratos', { p_ies: ies }),
  salvarContrato: (ies: number, texto: string) => c().rpc<{ versao: number }>('rpc_salvar_contrato', { p_ies: ies, p_texto: texto }),
  comunicacao: (ies: number) => c().rpc<Comunicacao>('rpc_comunicacao', { p_ies: ies }),
  salvarModeloMensagem: (ies: number, dados: Record<string, unknown>, id?: number) => c().rpc('rpc_salvar_modelo_mensagem', { p_ies: ies, p_dados: dados, p_id: id ?? null }),
  executarRegua: (ies: number) => c().rpc<{ simuladas: number; bloqueadas: number; enviadas: number }>('rpc_executar_regua', { p_ies: ies }),
  mensagemManual: (op: number, modelo: number) => c().rpc<{ canal: string; assunto: string | null; texto: string }>('rpc_mensagem_manual', { p_op: op, p_modelo: modelo }),
  integracoes: (ies: number, tipo?: string, observacao?: string) =>
    c().rpc<{ aviso: string; itens: { tipo: string; status: string; pedido_por: string | null; pedido_em: string | null; observacao: string | null }[] }>('rpc_integracoes', { p_ies: ies, p_tipo: tipo ?? null, p_observacao: observacao ?? null }),
  importarCustos: (ies: number, linhas: unknown[]) => c().rpc<{ importadas: number; repetidas: number; rejeitadas: { linha: number; motivo: string }[] }>('rpc_importar_custos', { p_ies: ies, p_linhas: linhas }),
  importarVinculos: (ies: number, linhas: unknown[]) => c().rpc<{ importadas: number; rejeitadas: { linha: number; motivo: string }[] }>('rpc_importar_vinculos', { p_ies: ies, p_linhas: linhas }),
  pendencias: (ies: number) => c().rpc<Pendencia[]>('rpc_pendencias', { p_ies: ies }),
  configurar: (ies: number, v: { sla_horas?: number; max_followups?: number; dias_sem_contato?: number; capacidade_atendente?: number; amostra_minima_forecast?: number }) =>
    c().rpc<Record<string, number>>('rpc_configurar', { p_ies: ies, p_sla_horas: v.sla_horas ?? null, p_max_followups: v.max_followups ?? null,
      p_dias_sem_contato: v.dias_sem_contato ?? null, p_capacidade_atendente: v.capacidade_atendente ?? null,
      p_amostra_minima_forecast: v.amostra_minima_forecast ?? null }),
  definirMeta: (ies: number, curso: number, coorte: string, meta: number) => c().rpc('rpc_definir_meta', { p_ies: ies, p_curso: curso, p_coorte: coorte, p_meta: meta }),
  auditoria: (ies: number, pagina = 1) => c().rpc<Pagina<EventoAuditoria>>('rpc_auditoria', { p_ies: ies, p_pagina: pagina }),
  master: {
    ies: () => c().rpc<IesMaster[]>('rpc_master_listar_ies'),
    acessos: (ies: number) => c().rpc<AcessosIes>('rpc_master_acessos', { p_ies: ies }),
    provisionar: (nome: string, plano: string, campus: string, cursos: unknown[]) =>
      c().rpc<{ id: number }>('rpc_provisionar_ies', { p_nome: nome, p_plano: plano, p_campus: campus, p_cursos: cursos }),
    status: (ies: number, status: 'ativa' | 'suspensa') => c().rpc('rpc_alterar_status_ies', { p_ies: ies, p_status: status }),
    // p_campus só é enviado quando usado (compatível com o banco anterior à migração 11).
    conceder: (email: string, nome: string, ies: number, curso: number | null, papel: Papel, campus?: number | null) =>
      c().rpc<{ escopo_id: number; perfil_novo: boolean }>('rpc_conceder_escopo_email', { p_email: email, p_nome: nome, p_ies: ies, p_curso: curso, p_papel: papel,
        ...(campus ? { p_campus: campus } : {}) }),
    revogarEscopo: (escopo: number) => c().rpc('rpc_revogar_escopo', { p_escopo: escopo }),
    revogarUsuario: (usuario: string) => c().rpc('rpc_revogar_usuario', { p_usuario: usuario }),
  },
};

// Área pública (sem login): formulário de captação e portal do candidato.
export const publico = {
  iniciar,
  formulario: (slug: string) => c().rpcPublico<FormularioPublico>('rpc_publico_formulario', { p_slug: slug }),
  inscrever: (slug: string, dados: Record<string, unknown>) => c().rpcPublico<{ status: string; mensagem: string; portal?: string }>('rpc_publico_inscrever', { p_slug: slug, p_dados: dados }),
  vendedor: (codigo: string) => c().rpcPublico<LinkVendedor>('rpc_publico_vendedor', { p_codigo: codigo }),
  inscreverVendedor: (codigo: string, dados: Record<string, unknown>) => c().rpcPublico<{ status: string; mensagem: string; portal?: string }>('rpc_publico_inscrever_vendedor', { p_codigo: codigo, p_dados: dados }),
  portal: (t: string) => c().rpcPublico<PortalDados>('rpc_publico_portal', { p_token: t }),
  pagina: (slug: string, origem?: string) => c().rpcPublico<PaginaPublica>('rpc_publico_pagina', { p_slug: slug, p_origem: origem ?? null }),
  video: (t: string) => c().rpcPublico<VideoPublico>('rpc_publico_video', { p_token: t }),
  descadastro: (t: string, confirmar = false, todos = false) => c().rpcPublico<DescadastroPublico>('rpc_publico_descadastro', { p_token: t, p_confirmar: confirmar, p_todos: todos }),
  cadastro: (t: string) => c().rpcPublico<PortalCadastro>('rpc_publico_cadastro', { p_token: t }),
  salvarCadastro: (t: string, dados: Record<string, unknown>) => c().rpcPublico<{ situacao: string }>('rpc_publico_salvar_cadastro', { p_token: t, p_dados: dados }),
  optout: (t: string, canal: string) => c().rpcPublico('rpc_publico_portal_optout', { p_token: t, p_canal: canal }),
  solicitar: (t: string, tipo: string, detalhe?: string) => c().rpcPublico('rpc_publico_portal_solicitar', { p_token: t, p_tipo: tipo, p_detalhe: detalhe ?? null }),
  documentos: (t: string) => c().rpcPublico<{ oportunidade_id: number; curso: string; coorte: string; checklist: ItemChecklist[] }[]>('rpc_publico_portal_documentos', { p_token: t }),
  enviarDocumento: (t: string, op: number, tipo: string, nome: string, base64: string) =>
    c().rpcPublico('rpc_publico_enviar_documento', { p_token: t, p_op: op, p_tipo: tipo, p_nome: nome, p_base64: base64 }),
  seletivo: (t: string) => c().rpcPublico<PortalSeletivo>('rpc_publico_portal_seletivo', { p_token: t }),
  candidatar: (t: string, processo: number, op: number, agenda?: number, enem?: number) =>
    c().rpcPublico('rpc_publico_candidatar', { p_token: t, p_processo: processo, p_op: op, p_agenda: agenda ?? null, p_nota_enem: enem ?? null }),
  enviarRedacao: (t: string, candidatura: number, texto: string) => c().rpcPublico('rpc_publico_enviar_redacao', { p_token: t, p_candidatura: candidatura, p_texto: texto }),
  matricula: (t: string) => c().rpcPublico<PortalMatricula[]>('rpc_publico_portal_matricula', { p_token: t }),
  bolsas: (t: string) => c().rpcPublico<PortalBolsas[]>('rpc_publico_portal_bolsas', { p_token: t }),
  solicitarBolsa: (t: string, op: number, programa: number, percentual: number, declaracao?: string) =>
    c().rpcPublico<{ mensagem: string }>('rpc_publico_solicitar_bolsa', { p_token: t, p_op: op, p_programa: programa, p_percentual: percentual, p_declaro: true, p_declaracao: declaracao ?? null }),
  rematricula: (t: string) => c().rpcPublico<PortalRematricula[]>('rpc_publico_portal_rematricula', { p_token: t }),
  responderRematricula: (t: string, id: number, dados: Record<string, unknown>) => c().rpcPublico<{ status: string; mensagem: string }>('rpc_publico_responder_rematricula', { p_token: t, p_id: id, p_dados: dados }),
  vincularVisita: (t: string, codigo: string) => c().rpcPublico<{ vinculadas: number }>('rpc_publico_vincular_visita', { p_token: t, p_codigo: codigo }),
  pesquisas: (t: string) => c().rpcPublico<PortalPesquisa[]>('rpc_publico_portal_pesquisas', { p_token: t }),
  responderPesquisa: (t: string, pesquisa: number, op: number, respostas: Record<string, string>) =>
    c().rpcPublico<{ mensagem: string }>('rpc_publico_responder_pesquisa', { p_token: t, p_pesquisa: pesquisa, p_op: op, p_respostas: respostas }),
  aproveitamento: (t: string) => c().rpcPublico<{ curso: string; status: string; carga_aproveitada: number | null; semestre_sugerido: number | null; disciplinas: DisciplinaAproveitamento[] | null; parecer: string | null }[]>('rpc_publico_portal_aproveitamento', { p_token: t }),
  convite: (codigo: string) => c().rpcPublico<ConvitePublico>('rpc_publico_convite', { p_codigo: codigo }),
  codigoAceite: (t: string, op: number) => c().rpcPublico<CodigoAceite>('rpc_publico_codigo_aceite', { p_token: t, p_op: op }),
  aceitar: (t: string, op: number, dados: DadosAceite) =>
    c().rpcPublico<{ aceito: boolean; erro?: string; tentativas_restantes?: number; proximo_passo?: string; evidencia_hash?: string }>('rpc_publico_aceitar_matricula', { p_token: t, p_op: op, p_dados: dados }),
  comprovante: (t: string, op: number) => c().rpcPublico<ComprovanteAceite>('rpc_publico_comprovante_aceite', { p_token: t, p_op: op }),
  desistir: (t: string, op: number, motivo?: string) => c().rpcPublico<{ cancelado: boolean; mensagem: string }>('rpc_publico_desistir_matricula', { p_token: t, p_op: op, p_motivo: motivo ?? null }),
};
