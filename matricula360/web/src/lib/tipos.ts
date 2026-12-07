// Formatos devolvidos pelas RPCs do Supabase (migrações 2, 3, 5 e 6).
export type Papel = 'gestor' | 'reitoria' | 'coordenador' | 'comercial' | 'secretaria' | 'financeiro' | 'vendedor_externo';
export type Etapa = 'novo' | 'contato' | 'inscrito' | 'pre_matricula' | 'matricula_comercial' | 'confirmado' | 'perdido' | 'cancelado';
export type Dimensao = 'documental' | 'financeira' | 'academica';
export type Canal = 'email' | 'whatsapp' | 'telefone';
export type StatusProposta = 'pendente_aprovacao' | 'aprovada' | 'rejeitada' | 'aceita' | 'expirada' | 'substituida';

export type Abrangencia = 'ies' | 'campus' | 'curso';
export interface Escopo { id: number; ies_id: number; ies_nome: string; curso_id: number | null; curso_nome: string | null; papel: Papel;
  abrangencia?: Abrangencia; campus_id?: number | null; campus_nome?: string | null }
export interface Eu { usuario: { id: string; nome: string; master: boolean; email?: string }; escopos: Escopo[] }

export interface Curso { id: number; nome: string; turno: string; modalidade: string; mensalidade_centavos: number; desconto_max_pct: number; campus?: string }
export interface Estrutura {
  ies: { id: number; nome: string; demonstracao?: boolean; plano: string; sla_horas: number; max_followups: number; dias_sem_contato: number; capacidade_atendente: number; amostra_minima_forecast: number };
  papeis: Papel[]; acesso_total: boolean; cursos: Curso[]; coortes: string[];
  etapas: Etapa[]; formas_ingresso: string[]; bases_legais: string[]; canais: Canal[];
}

export interface Totais {
  oportunidades: number; matriculas_comerciais: number; ingressantes: number; cancelamentos: number; perdidos: number;
  conversao: number | null; meta: number | null; atingimento: number | null; projecao_oportunidades_necessarias: number | null;
}
export interface LinhaBi { chave: string; curso_id: number | null; oportunidades: number; matriculas_comerciais: number; ingressantes: number;
  cancelamentos: number; perdidos: number; conversao: number | null; meta: number | null; atingimento: number | null }
export interface Bi { coorte: string; agrupar: string; cobertura: 'ies' | 'cursos_autorizados'; totais: Totais; linhas: LinhaBi[] }

export interface ItemOportunidade {
  id: number; etapa: Etapa; versao: number; coorte: string; curso_id: number; curso: string; turno: string; forma_ingresso: string;
  responsavel: string | null; nome: string; email: string | null; telefone: string | null; dados_mascarados: boolean;
  origem?: string; ultima_interacao_em?: string | null; proxima_tarefa_em?: string | null; sla_atrasado?: boolean; score?: number | null;
}
export interface ItemAgenda { id: number; tipo: string; quando: string; descricao: string | null; canal: Canal | null; oportunidade_id: number;
  nome: string; curso: string; etapa: Etapa; responsavel: string | null; atrasada: boolean }
export interface Score { score: number | null; versao: string; razoes: string[]; aviso: string }
export interface Pagina<T> { itens: T[]; total: number; pagina: number; por_pagina: number }

export interface Tarefa { id: number; tipo: string; canal: Canal | null; vence_em: string; oportunidade_id: number; responsavel_id: string | null;
  responsavel: string | null; etapa: Etapa; curso: string; nome: string; atrasada: boolean }
export interface Fila { tarefas: Tarefa[]; envio_externo: 'desativado' }

export interface Detalhe {
  oportunidade: {
    id: number; etapa: Etapa; versao: number; coorte: string; forma_ingresso: string; responsavel: string | null; motivo_perda: string | null;
    val_documental: boolean; val_financeira: boolean; val_academica: boolean;
  };
  curso: Curso;
  pessoa: { id: number; nome: string; email: string | null; telefone: string | null; dados_mascarados: boolean; base_legal: string; origem: string;
    optout: Record<Canal, boolean>; anonimizada: boolean };
  transicoes: Etapa[];
  validacoes: { id: number; dimensao: Dimensao; resultado: string; evidencia: string; em: string; por: string | null }[];
  propostas: { id: number; desconto_pct: number; mensalidade_centavos: number; valor_final_centavos: number; validade: string; status: StatusProposta; criado_em?: string; criado_por?: string | null }[];
  tarefas: { id: number; tipo: string; canal: Canal | null; status: string; vence_em: string; resultado: string | null; descricao?: string | null; atrasada?: boolean }[];
  historico: { id: number; acao: string; dados: Record<string, unknown>; em: string; por: string | null }[];
  score?: Score | null;
  interacoes?: { id: number; tipo: string; resumo: string; em: string; por: string | null }[];
  objecoes?: { id: number; categoria: string; descricao: string; tratamento: string | null; status: 'aberta' | 'superada' | 'nao_superada'; em: string; por: string | null }[];
  possiveis_duplicidades?: { pessoa_id: number; email: string | null; telefone: string | null; oportunidades: number }[];
}

export interface Pendencia { id: number; versao: number; etapa: Etapa; coorte: string; curso: string; nome: string;
  val_documental: boolean; val_financeira: boolean; val_academica: boolean; confirmada_em: string | null; cancelada_em: string | null }

export interface PropostaLista { id: number; oportunidade_id: number; desconto_pct: number; valor_final_centavos: number; mensalidade_centavos: number;
  validade: string; status: StatusProposta; criado_por: string; criado_por_nome: string | null; curso: string; desconto_max_pct: number; nome: string }

export interface EventoAuditoria { id: number; acao: string; entidade: string; entidade_id: string | null; dados: Record<string, unknown>; em: string; por: string | null }

export interface IesMaster { id: number; nome: string; plano: string; status: 'ativa' | 'suspensa'; criado_em: string; cursos: number; usuarios: number }
export interface AcessosIes {
  campi?: { id: number; nome: string }[];
  cursos: { id: number; nome: string; turno: string; modalidade: string; campus: string }[];
  escopos: { id: number; papel: Papel; curso_id: number | null; curso_nome: string | null; abrangencia?: Abrangencia; campus_nome?: string | null; concedido_em: string; revogado_em: string | null;
    usuario_id: string; nome: string; email: string | null; usuario_revogado_em: string | null }[];
}
export interface ResultadoMaim { follow_ups: number; suprimidos_optout: number; limite_atingido: number; pendencias_validacao: number;
  sem_responsavel_redistribuidas: number; atrasadas: number }

export interface CentralTotais {
  oportunidades: number; matriculas_comerciais: number; ingressantes: number; perdidos: number; cancelamentos: number; oportunidades_abertas: number;
  conversao: number | null; meta: number | null; atingimento: number | null; meta_restante: number | null;
  amostra: number; amostra_minima: number; oportunidades_adicionais_projetadas: number | null; forecast_motivo: string | null;
  cenario_pipeline: { rotulo: string; taxa_conversao_decididas: number | null; ingressos_esperados_pipeline: number | null; projecao_ingressos: number | null; novas_oportunidades_necessarias: number | null };
  receita_mensal_ingressantes_centavos: number; receita_mensal_potencial_ofertada_centavos: number; propostas_validas: number;
  custo_por_lead_centavos: number | null; custo_por_matricula_centavos: number | null; custo_motivo: string | null;
  custo_atribuido_centavos?: number | null; leads_atribuidos?: number; leads_atribuicao_desconhecida?: number;
  metodos: Record<'conversao' | 'projecao' | 'cenario' | 'receita' | 'funil', string> & { custo?: string };
}
export interface Grupo { chave: string; oportunidades: number; ingressantes: number; matriculas_comerciais?: number; conversao?: number | null; meta?: number | null; atingimento?: number | null; curso_id?: number }
export interface Alerta { tipo: string; prioridade: number; titulo: string; quantidade: number; acao: string }
export interface Central {
  coorte: string; cobertura: 'ies' | 'recorte'; totais: CentralTotais;
  funil: { etapa: string; quantidade: number; conversao_da_anterior: number | null }[];
  evolucao: { semana: string; oportunidades: number; matriculas_comerciais: number; ingressantes: number }[];
  por_origem: Grupo[]; por_campanha?: Grupo[]; por_curso: Grupo[]; por_turno: Grupo[]; por_modalidade: Grupo[]; por_atendente: Grupo[];
  alertas: Alerta[] | null;
  filtros_disponiveis: { campi: { id: number; nome: string }[]; turnos: string[]; modalidades: string[]; campanhas?: { id: number; nome: string }[] };
}

export interface OperacaoMatriz { operacao: string; modulo: string; descricao: string; papeis: Papel[]; abrangencia_minima: 'curso' | 'ies'; permitida: boolean }
export interface Permissoes { escopos: { papel: Papel; abrangencia: Abrangencia; alvo: string }[]; matriz: OperacaoMatriz[] }
export interface LinhaExportacao { id: number; nome: string; email: string | null; telefone: string | null; campus: string; curso: string; turno: string;
  modalidade: string; coorte: string; etapa: Etapa; forma_ingresso: string; origem: string; base_legal: string; responsavel: string | null; criado_em: string }
export interface Exportacao { linhas: LinhaExportacao[]; total: number; contato_completo: boolean; gerado_em: string }

// Planejamento Estratégico e Marketing e Captação (migração 12)
export type Indicador = 'ingressantes' | 'oportunidades' | 'matriculas_comerciais' | 'conversao' | 'cpl_centavos' | 'custo_ingressante_centavos';
export interface Objetivo { id: number; descricao: string; indicador: Indicador; curso_id: number | null; curso: string | null; meta: number; prazo: string | null; realizado: number | null }
export interface Acao { id: number; objetivo_id: number | null; o_que: string; por_que: string; onde: string | null; quando: string; quem: string; como: string | null;
  quanto_centavos: number | null; status: 'pendente' | 'em_andamento' | 'concluida' | 'cancelada'; atrasada: boolean }
export interface Plano { id: number; titulo: string; diagnostico: string | null; status: 'rascunho' | 'em_aprovacao' | 'aprovado' | 'em_revisao' | 'encerrado'; versao: number;
  orcamento_centavos: number | null; orcamento_alocado_centavos: number | null; gasto_centavos: number | null; revisar_em: string | null; revisao_vencida: boolean;
  criado_por: string | null; criado_por_mim: boolean; aprovado_por: string | null; aprovado_em: string | null; objetivos: Objetivo[]; acoes: Acao[] }
export interface Planejamento { coorte: string; pode_editar: boolean; pode_aprovar: boolean; planos: Plano[]; metodos: { realizado: string } }
export interface RegistroConcorrencia { id: number; instituicao: string; curso: string; modalidade: string | null; mensalidade_centavos: number | null; fonte_url: string;
  coletado_em: string; observacao: string | null; registrado_por: string | null; registrado_por_mim: boolean; revisado_por: string | null; revisado_em: string | null; desatualizado: boolean }
export interface CustoCampanha { id: number; data: string; valor_centavos: number; descricao: string; lancado_por: string | null; estornado_em: string | null; motivo_estorno: string | null }
export interface Campanha { id: number; nome: string; codigo: string; canal: string; inicio: string; fim: string; status: 'planejada' | 'ativa' | 'encerrada' | 'cancelada';
  objetivo: string | null; versao: number; plano_id: number | null; vigente: boolean; leads: number; matriculas_comerciais: number; ingressantes: number; conversao: number | null;
  orcamento_centavos: number | null; custo_centavos: number | null; cpl_centavos: number | null; custo_ingressante_centavos: number | null; custos: CustoCampanha[] | null }
export interface Campanhas { coorte: string; ve_custos: boolean; pode_editar: boolean; pode_lancar_custo: boolean; integracoes: Record<string, string>;
  campanhas: Campanha[]; atribuicao_desconhecida: { leads: number; ingressantes: number }; metodos: Record<'atribuicao' | 'cpl' | 'custo_ingressante', string> }

// Funis Comerciais (migração 13)
export type EtapaBase = 'novo' | 'contato' | 'inscrito' | 'pre_matricula' | 'matricula_comercial';
export interface EtapaFunil { ordem: number; nome: string; etapa_base: EtapaBase; sla_horas: number | null; roteiro: string | null }
export interface CadenciaFunil { etapa_ordem: number; passo: number; dia: number; canal: 'telefone' | 'whatsapp' | 'email' | 'presencial'; descricao: string }
export interface MetaFunil { forma_ingresso: string; conversao_meta: number }
export interface VersaoFunil { id: number; versao: number; status: 'rascunho' | 'publicada' | 'arquivada'; notas: string | null; criado_por: string | null; criado_em: string;
  publicada_por: string | null; publicada_em: string | null; oportunidades: number; etapas: EtapaFunil[]; cadencias: CadenciaFunil[]; metas: MetaFunil[] }
export interface Funil { id: number; nome: string; modalidade: string | null; formas: string[] | null; padrao: boolean; ativo: boolean; versoes: VersaoFunil[];
  desempenho: { forma_ingresso: string; oportunidades: number; ingressantes: number; conversao: number | null; meta: number | null }[] }
export interface Funis { pode_editar: boolean; pode_publicar: boolean; regra_selecao: string; funis: Funil[] }
export interface FunilOportunidade { funil: string | null; versao?: number; versao_status?: string; etapa_ordem?: number | null; versao_op?: number;
  atual?: { ordem: number; nome: string; sla_horas: number | null; roteiro: string | null } | null; subetapas?: { ordem: number; nome: string }[];
  cadencia?: { passo: number; dia: number; canal: string; descricao: string }[]; meta_conversao_forma?: number | null }

// MAIM Performance (migração 14)
export interface EtapaPerformance { etapa: string; alcancaram: number; avancaram: number; conversao_etapa: number | null; denominador: number; amostra_suficiente: boolean;
  perdidos_na_etapa: number; horas_mediana_na_etapa: number | null; medicoes_tempo: number; parados: number }
export interface AtendentePerformance { atendente: string; eu: boolean | null; oportunidades: number; matriculas_comerciais: number; ingressantes: number; conversao: number | null;
  sla_primeiro_contato: number | null; sla_denominador: number; horas_ate_primeiro_contato: number | null; interacoes: number; tarefas_atrasadas: number }
export interface Performance { coorte: string; regra: string; amostra_minima_etapa: number; ve_equipe: boolean; etapas: EtapaPerformance[]; gargalo: EtapaPerformance | null;
  atendentes: AtendentePerformance[]; sla_primeiro_contato_equipe: number | null; recomendacoes: { regra: string; prioridade: number; titulo: string; justificativa: string; proposta: string }[];
  aviso: string; metodos: Record<'conversao_etapa' | 'permanencia' | 'sla' | 'parados', string> }

// Recuperação e Aceleração (migração 15)
export interface ItemRecuperacao { id: number; status: 'selecionada' | 'contatada' | 'reativada' | 'descartada'; observacao: string | null; atribuido_a: string | null; meu: boolean;
  oportunidade_origem_id: number; oportunidade_nova_id: number | null; nome: string; curso: string; coorte_origem: string; motivo_perda: string | null }
export interface Protocolo { id: number; nome: string; tipo: string; responsavel: string; prazo: string; checklist: string[]; meta: number; custo_centavos: number | null;
  coorte_destino: string; carencia_dias: number; status: 'planejado' | 'em_execucao' | 'concluido' | 'cancelado'; resultado: string | null; sprint_id: number | null; vencido: boolean;
  selecionadas: number; contatadas: number; reativadas: number; descartadas: number; ingressantes: number; atingimento_meta: number; custo_por_reativacao_centavos: number | null; itens: ItemRecuperacao[] }
export interface Sprint { id: number; nome: string; objetivo: string; inicio: string; fim: string; status: 'planejada' | 'em_andamento' | 'encerrada'; reavaliacao: string | null; impedimentos: number;
  itens: { id: number; entrega: string; responsavel: string; status: 'a_fazer' | 'fazendo' | 'feito' | 'impedido'; impedimento: string | null }[] }
export interface Recuperacao { pode_gerir: boolean; regra: string; elegibilidade: string; protocolos: Protocolo[]; sprints: Sprint[] }
export interface Recuperavel { id: number; nome: string; curso: string; coorte: string; forma_ingresso: string; motivo_perda: string | null; perdida_em: string; dias_desde_perda: number;
  elegivel: boolean; motivo_inelegivel: string | null; em_protocolo: boolean }

// Academia de Captação (migração 16)
export type Competencia = 'comunicacao' | 'escuta' | 'dominio_tecnico' | 'negociacao_etica' | 'objecoes' | 'registro' | 'disciplina_operacional';
export interface Modulo { id: number; ordem: number; titulo: string; conteudo: string; competencia: Competencia; carga_minutos: number; concluido: boolean }
export interface Trilha { id: number; nome: string; papel_alvo: string; descricao: string | null; modulos: Modulo[] }
export interface Criterio { id: number; competencia: Competencia; descricao: string; niveis: string[]; peso: number }
export interface Rubrica { id: number; nome: string; versao: number; status: 'rascunho' | 'publicada'; criterios: Criterio[] }
export interface Cenario { id: number; titulo: string; perfil_sintetico: string; objetivo: string; objecoes: string | null; etapa_base: string | null }
export interface Avaliacao { id: number; avaliado: string; avaliado_id: string; avaliador: string; meu_rascunho: boolean; rubrica: string; rubrica_id: number; cenario: string | null;
  tipo: 'roleplay' | 'observacao_atendimento'; niveis: Record<string, number>; evidencias: string; comentario: string | null; status: 'rascunho' | 'finalizada';
  criado_em: string; finalizada_em: string | null; consolidado: number | null }
export interface Pdi { id: number; usuario: string; meu: boolean; competencia: Competencia; objetivo: string; acoes: string; prazo: string; reavaliar_em: string | null;
  status: 'aberto' | 'em_andamento' | 'concluido' | 'cancelado'; reavaliacao_vencida: boolean }
export interface Lacuna { usuario: string; meu: boolean; competencia: Competencia; nivel: number; avaliada_em: string; historico: { em: string; nivel: number }[];
  recomendados: { modulo_id: number; titulo: string; trilha: string; concluido: boolean }[]; pdi_aberto: boolean }
export interface Academia { regra: string; ve_equipe: boolean; pode_avaliar: boolean; pode_gerir: boolean; aviso: string; trilhas: Trilha[]; rubricas: Rubrica[];
  cenarios: Cenario[]; equipe: { id: string; nome: string }[] | null; avaliacoes: Avaliacao[]; pdis: Pdi[]; lacunas: Lacuna[] }

// Relacionamento Estudantil (migração 17)
export type Marco = 'd30' | 'd90' | 'rematricula';
export interface Permanencia { marco: Marco; elegiveis: number; registrados: number; ativos: number; desconhecidos: number; cobertura: number | null;
  permanencia: number | null; minimo_observado: number | null; motivo: string | null }
export interface Ingressante { id: number; nome: string; curso: string; confirmada_em: string; dias_desde_ingresso: number;
  vinculos: Partial<Record<Marco, { situacao: string; data: string; observacao: string | null; por: string | null }>>; onboarding: string[]; embaixador: boolean }
export interface Relacionamento { coorte: string; regra: string; pode_registrar: boolean; pode_gerir: boolean; pode_indicar: boolean; marcos: Record<Marco, number>;
  onboarding_modelo: string[]; programa_embaixadores: string | null; permanencia: Permanencia[];
  alertas: { regra: string; prioridade: number; titulo: string; quantidade: number; proposta: string }[]; ingressantes: Ingressante[];
  embaixadores: { id: number; nome: string; curso: string; status: string; aceite_regras_em: string; regras_atuais: boolean; indicacoes: number; ingressantes_indicados: number }[];
  indicacoes: { id: number; codigo: string; indicador_tipo: string; indicador_nome: string; leads: number; ingressantes: number }[]; metodos: Record<string, string> }

// P4 (migrações 18–21)
export interface Formulario { id: number; slug: string; titulo: string; descricao: string | null; cursos: number[]; coorte: string; forma_ingresso: string; campanha_id: number | null;
  texto_consentimento: string; versao_consentimento: number; pede_telefone: boolean; ativo: boolean; resultados: Record<string, number> | null }
export interface FormularioPublico { titulo: string; descricao: string | null; instituicao: string; pede_telefone: boolean; texto_consentimento: string; versao_consentimento: number;
  cursos: { id: number; nome: string; turno: string; modalidade: string; campus: string }[] }
export interface PortalDados { nome: string; email: string | null; telefone: string | null; instituicao: string; optout: Record<'email' | 'whatsapp' | 'telefone', boolean>;
  consentimento: { versao: number | null; em: string | null; base_legal: string };
  inscricoes: { id: number; curso: string; turno: string; modalidade: string; coorte: string; situacao: string; etapa: string; validacoes: Record<string, boolean> | null;
    proposta: { valor_final_centavos: number; validade: string; status: string } | null }[];
  solicitacoes: { tipo: string; status: string; resposta: string | null; criado_em: string }[] }
export interface ItemChecklist { tipo: string; descricao: string; obrigatorio: boolean;
  documento: { id: number; nome_arquivo: string; mime: string; tamanho: number; status: string; motivo_recusa: string | null; enviado_em: string; enviado_por_tipo: string } | null }
export interface DocumentosOp { checklist: ItemChecklist[]; completo: boolean; exigido_para_validar: boolean; pode_revisar: boolean;
  historico: { id: number; tipo: string; nome_arquivo: string; status: string; enviado_em: string; enviado_por: string; revisado_por: string | null; motivo_recusa: string | null; sha256: string }[] }
export interface PortalSeletivo {
  processos_abertos: { id: number; nome: string; tipo: string; coorte: string; inscricoes_ate: string; instrucoes: string | null; agendas: { id: number; inicio: string; local: string; vagas_restantes: number }[] }[];
  candidaturas: { id: number; processo: string; tipo: string; curso: string; oportunidade_id: number; agenda: { inicio: string; local: string } | null; tema_redacao: string | null;
    redacao_enviada: boolean; resultado: string | null; resultado_divulgado: boolean }[];
  eventos: { titulo: string; tipo: string; inicio: string; local: string | null; online: boolean; status: string }[] }
export interface PortalMatricula { oportunidade_id: number; curso: string; coorte: string; etapa: string;
  procedimento?: string; prazo_arrependimento_dias?: number; confirmacao?: { canal: string; destino: string };
  proposta: { id: number; mensalidade_centavos: number; desconto_pct: number; valor_final_centavos: number; validade: string; status: string } | null;
  contrato: { versao: number; texto: string } | null;
  aceite: { aceito_em: string; contrato_versao: number; evidencia_hash?: string | null; arrependimento_ate?: string; desistencia_em?: string | null; pode_desistir?: boolean } | null;
  pagamento: string }
export interface DadosAceite { contrato_versao: number; proposta_id: number; li_contrato: boolean; concordo_condicoes: boolean; ciente_arrependimento: boolean;
  nome: string; cpf: string; nascimento: string; codigo: string;
  responsavel?: { nome: string; cpf: string; nascimento: string; vinculo: string; declaro: boolean } }
export interface CodigoAceite { canal: string; destino: string; expira_em: string; modo: string; codigo_simulacao?: string; aviso: string }
export interface ComprovanteAceite { instituicao: string; curso: string; coorte: string; aceito_em: string; procedimento: string;
  evidencia: Record<string, unknown> | null; evidencia_texto: string | null; evidencia_hash: string | null; evidencia_integra: boolean | null;
  contrato_versao: number; contrato_texto: string; contrato_hash: string; contrato_integro: boolean; nome_confirmado: string;
  arrependimento_ate: string; desistencia_em: string | null; desistencia_motivo: string | null }
export interface SolicitacaoTitular { id: number; tipo: string; detalhe: string | null; status: string; resposta: string | null; criado_em: string; nome: string; pessoa_id: number; prazo: string; oportunidade_id: number | null }
export interface Evento { id: number; titulo: string; tipo: string; inicio: string; fim: string; local: string | null; online: boolean; vagas: number | null; status: string; campanha_id: number | null;
  inscritos: number; presentes: number; ingressantes_presentes: number; inscricoes: { id: number; nome: string; status: string; oportunidade_id: number | null; checkin_em: string | null }[] }
export interface Candidatura { id: number; oportunidade_id: number; nome: string; curso: string; agenda: string | null; nota_enem: number | null; enem_conferido: boolean; nota_objetiva: number | null;
  redacao_enviada: boolean; redacao: string | null; redacao_nota: number | null; redacao_parecer: string | null; corrigida_por: string | null; resultado: string; justificativa: string | null;
  resultado_por: string | null; sugestao: string | null }
export interface Seletivo { pode_gerir: boolean; pode_divulgar: boolean; aviso: string;
  processos: { id: number; nome: string; tipo: string; coorte: string; inscricoes_ate: string; nota_minima: number | null; instrucoes: string | null; tema_redacao: string | null; status: string;
    resultado_divulgado_em: string | null; agendas: { id: number; inicio: string; local: string; vagas: number; ocupadas: number }[]; candidaturas: Candidatura[] }[] }
export interface Comunicacao { modo: string; pode_gerir: boolean; aviso: string;
  modelos: { id: number; nome: string; canal: string; gatilho: string; assunto: string | null; corpo: string; ativo: boolean; simuladas: number; bloqueadas: number; copiadas: number; abertura: null; clique: null }[];
  recentes: { id: number; canal: string; destino: string | null; status: string; motivo: string | null; em: string; nome: string; corpo: string }[] | null }

// Bolsas e financiamento (migração 23)
export interface ProgramaBolsa { id: number; nome: string; tipo: string; percentual_max: number; cursos: number[] | null; vagas: number | null; cumulativo: boolean;
  validade_ate: string | null; requisitos: string | null; documentos: string[]; visivel_portal: boolean; ativo: boolean;
  solicitadas: number; aprovadas: number; confirmados: number; percentual_medio: number | null }
export interface SolicitacaoBolsa { id: number; oportunidade_id: number; nome: string; curso: string; etapa: string; programa: string; tipo: string; percentual: number;
  status: string; etapa_externa: string | null; origem: string; declaracao: string | null; solicitado_em: string; solicitado_por: string | null;
  decidido_por: string | null; decidido_em: string | null; justificativa: string | null; decide_proprio: boolean }
export interface Bolsas { pode_gerir: boolean; pode_decidir: boolean; pode_solicitar: boolean; aviso: string; programas: ProgramaBolsa[]; solicitacoes: SolicitacaoBolsa[] }
export interface PortalBolsas { oportunidade_id: number; curso: string;
  programas: { id: number; nome: string; tipo: string; percentual_max: number; requisitos: string | null; documentos: string[]; validade_ate: string | null }[];
  solicitacoes: { id: number; programa: string; percentual: number; status: string; etapa_externa: string | null; justificativa: string | null }[] }

// Rematrícula (migração 24)
export interface AlunoRematricula { id: number; oportunidade_id: number; nome: string; curso: string; coorte: string; status: string; categoria: string | null;
  motivo: string | null; origem: string | null; respondido_em: string | null; tratado_por: string | null; evidencia_hash: string | null }
export interface CampanhaRematricula { id: number; periodo: string; abre_em: string; fecha_em: string; coortes: string[] | null; termo: string; meta_pct: number | null; status: string;
  totais: { elegiveis: number; aceitas: number; recusadas: number; bloqueadas: number; pendentes: number; taxa_pct: number | null }; alunos: AlunoRematricula[] }
export interface Rematricula { pode_gerir: boolean; pode_tratar: boolean; aviso: string; campanhas: CampanhaRematricula[] }
export interface PortalRematricula { id: number; periodo: string; curso: string; abre_em: string; fecha_em: string; aberta_agora: boolean; termo: string; status: string;
  bloqueio: string | null; respondido_em: string | null; evidencia_hash: string | null; exige_representante: boolean; cpf_no_aceite: boolean }

// Sucesso do aluno (migração 25)
export interface Caso { id: number; oportunidade_id: number; nome: string; curso: string; motivo: string; origem: string; prioridade: string; status: string; descricao: string;
  prazo: string; vencido: boolean; responsavel_id: string | null; responsavel: string | null; passos: string[] | null; passos_concluidos: number; resolucao: string | null;
  aberto_em: string; encerrado_em: string | null; eventos: { tipo: string; texto: string; agendado_para: string | null; por: string; em: string }[] }
export interface Casos { pode_atender: boolean; pode_trilhas: boolean; eu: string; aviso: string;
  indicadores: { abertos: number; vencidos: number; sem_dono: number; meus: number; resolvidos: number; horas_medias_resolucao: number | null; por_motivo: Record<string, number> };
  trilhas: { motivo: string; nome: string; passos: string[]; prazo_horas: number; papel_responsavel: string }[];
  agenda: { caso: number; nome: string; quando: string; texto: string; por: string }[]; casos: Caso[]; equipe: { id: string; nome: string }[] }

// Captação em campo (migração 27)
export interface Escola { id: number; nome: string; rede: string; cidade: string; uf: string; inep: string | null; contato: string | null; observacao: string | null; ativa: boolean;
  visitas: number; leads: number; ingressos: number }
export interface Visita { id: number; titulo: string; tipo: string; data: string; status: string; codigo: string; escola: string | null; responsavel: string | null;
  publico_estimado: number | null; campanha: string | null; leads: number; inscritos: number; ingressos: number; capturados: number }
export interface Campo { pode_registrar: boolean; escolas: Escola[]; visitas: Visita[] }
export interface LeadCampo { id_local: string; nome: string; email?: string; telefone?: string; curso_id: number; coorte: string; consentimento: boolean; consentimento_hash: string; capturado_em: string; motivo?: string }

// Pesquisas (migração 28)
export interface PerguntaPesquisa { id: string; tipo: 'nps' | 'escala5' | 'opcao' | 'texto'; texto: string; opcoes?: string[] }
export interface Pesquisa { id: number; nome: string; publico: string; introducao: string | null; perguntas: PerguntaPesquisa[]; min_respostas: number; status: string; criado_em: string;
  resultado: { respostas: number; elegiveis: number; taxa_pct: number | null; suficiente: boolean; motivo?: string; nps?: number | null; por_pergunta?: Record<string, Record<string, number> | string[]> } }
export interface Pesquisas { pode_gerir: boolean; aviso: string; pesquisas: Pesquisa[] }
export interface PortalPesquisa { pesquisa_id: number; oportunidade_id: number; curso: string; nome: string; introducao: string | null; perguntas: PerguntaPesquisa[] }

// Banca e aproveitamento (migração 29)
export interface CriterioBanca { id: string; texto: string; peso: number }
export interface Banca { rubrica: CriterioBanca[] | null; ja_avaliei: boolean;
  situacao: { minimos: number; avaliacoes: number; media: number | null; divergencia: number | null; exige_mais_um: boolean | null; completa: boolean };
  avaliacoes: { avaliador: string; notas: Record<string, number>; nota_final: number; parecer: string; em: string }[] | null }
export interface DisciplinaAproveitamento { nome: string; carga: number; nota?: string | null; equivalente?: string | null; situacao: string; carga_aproveitada: number }
export interface Aproveitamento { aplicavel: boolean; pode_analisar: boolean;
  analise: { instituicao_origem: string; curso_origem: string; disciplinas: DisciplinaAproveitamento[]; status: string; carga_aproveitada: number; semestre_sugerido: number | null;
    parecer: string | null; analisado_por: string | null; concluida_em: string | null } | null }

// Onda C (migração 30)
export interface Conversas { aviso: string; sla_horas: number; fila: { oportunidade_id: number; nome: string; curso: string; etapa: string; responsavel: string | null; tipo: string; texto: string; recebida_em: string; horas: number }[] }
export interface Financeiro { pode_gerir: boolean; dias_atraso: number; aviso: string;
  indicadores: { alunos: number; inadimplentes: number; inadimplencia_pct: number | null; em_aberto_centavos: number; negociadas: number };
  pendencias: { id: number; oportunidade_id: number; nome: string; curso: string; competencia: string; valor_centavos: number; vencimento: string; situacao: string; acordo: string | null; dias_atraso: number; rematricula_pendente: boolean }[] }
export interface Polos { pode_gerir: boolean; aviso: string; unidades: { id: number; nome: string; tipo: string; parceiro: string | null; regra_repasse: string | null; meta_ingressos: number | null;
  leads: number; inscritos: number; matriculas: number; ingressos: number; conversao_pct: number | null; receita_mensal_centavos: number }[] }
export interface Egressos { pode_gerir: boolean; pode_ofertar: boolean; egressos: { id: number; oportunidade_id: number; nome: string; curso: string; conclusao: string; consentimento: boolean;
  interesses: string[]; observacao: string | null; ofertas: number; ofertas_convertidas: number }[] }

// Automações (migração 31)
export interface Automacoes { pode_gerir: boolean; agendador: boolean; aviso: string;
  regras: { codigo: string; ativa: boolean; parametros: Record<string, number>; ultima_execucao: string | null; ultimo_resultado: Record<string, unknown> | null; alterada_por: string | null; alterada_em: string | null }[];
  execucoes: { origem: string; inicio: string; fim: string | null; resultado: Record<string, Record<string, unknown>> | null }[] }

// BI da alta gestão (migração 32)
export interface BiIes { ies_id: number; nome: string; atual: CentralTotais; anterior: CentralTotais; payback_mensalidades: number | null;
  permanencia: { marco: string; permanencia: number | null; elegiveis?: number; motivo?: string | null }[] | null; alertas: { nivel: 'critico' | 'atencao'; texto: string }[];
  receita: { propostas_aceitas: number; ticket_medio_centavos: number | null; desconto_medio_pct: number | null };
  bolsas: { beneficios_aprovados: number; ingressos_com_beneficio: number; ingressos_com_beneficio_pct: number | null; renuncia_mensal_estimada_centavos: number };
  inadimplencia: { alunos: number; inadimplentes: number; pct: number | null };
  rematricula: { periodo: string; status: string; meta_pct: number | null; elegiveis: number; aceitas: number; recusadas: number; taxa_pct: number | null } | null;
  casos: { abertos: number; vencidos: number; resolvidos: number; horas_medias_resolucao: number | null } | null;
  nps: { pesquisa: string; publico: string; nps: number; respostas: number } | null;
  graficos?: BiGraficos }
export interface BiGraficos { evolucao: Central['evolucao']; funil: Central['funil']; por_origem: Grupo[]; por_curso: Grupo[]; por_campanha?: Grupo[] | null;
  serie_coortes: { coorte: string; oportunidades: number; ingressantes: number; meta: number | null }[];
  perdas: { motivo: string; quantidade: number }[]; aging: { faixa: string; quantidade: number; valor_centavos: number }[];
  casos_motivo: { motivo: string; quantidade: number }[]; bolsas_programa: { programa: string; tipo: string; aprovadas: number; renuncia_centavos: number }[] }
export interface BiExecutivo { coorte: string; coorte_anterior: string; ies: BiIes[]; metodos: Record<string, string>;
  consolidado: { oportunidades: number; matriculas_comerciais: number; ingressantes: number; cancelamentos: number; meta: number | null; atingimento: number | null;
    receita_mensal_ingressantes_centavos: number; renuncia_mensal_estimada_centavos: number; anterior_oportunidades: number; anterior_ingressantes: number;
    anterior_receita_mensal_ingressantes_centavos: number; alunos: number; inadimplentes: number; inadimplencia_pct: number | null; casos_abertos: number; casos_vencidos: number; alertas: number } }

// Implantação e demonstração (migrações 35 e 36)
export interface Implantacao { instituicao: string; demonstracao: boolean; pode_gerir: boolean; concluidos: number; total: number;
  itens: { item: string; ok: boolean; onde: string }[]; campus: { id: number; nome: string }[];
  cursos: { id: number; campus_id: number; nome: string; turno: string; modalidade: string; mensalidade_centavos: number; desconto_max_pct: number }[];
  equipe: { nome: string; papel: string; abrangencia: string }[] }
export interface Convite { id: number; email: string | null; nome: string | null; papel: string; abrangencia: string; alvo: string | null; usos: number; usos_max: number;
  expira_em: string; situacao: string; aceito_por: string | null; criado_por: string | null; criado_em: string }
export interface ConvitePublico { instituicao: string; demonstracao: boolean; papel: string; alvo: string | null; email: string | null; email_fixo: boolean; nome: string | null; expira_em: string }
// Migração 37: agente comercial, pré-matrícula e registro acadêmico.
export interface ChaveIntegracao { id: number; nome: string; escopos: string[]; prefixo: string; criado_em: string; criado_por: string | null;
  revogada_em: string | null; ultimo_uso_em: string | null; chamadas_24h: number }
export interface Agente { agente_ativo: boolean; agente_desconto_max_pct: number | null; formalizacao: 'contrato_online' | 'pre_matricula'; modelo_score: 'score-v1' | 'playbook-2027';
  chaves: ChaveIntegracao[]; uso_24h: Record<string, number>;
  cursos: { id: number; nome: string; turno: string; modalidade: string; ficha: Record<string, string>; ficha_atualizada_em: string | null; autonomia_pct: number; desconto_max_pct: number }[]; conversas_7d: number; transferencias_abertas: number;
  propostas_agente_7d: { total: number; acima_da_autonomia: number } }
export interface DocsResumo { obrigatorios: number; enviados: number; aprovados: number; recusados: number;
  pendentes: { tipo: string; descricao: string; situacao: string; motivo_recusa: string | null }[] }
export interface ItemRegistro { oportunidade_id: number; protocolo: string; candidato: string; curso: string; turno: string; modalidade: string; campus: string;
  coorte: string; etapa: string; versao: number; situacao: string; numero_matricula: string | null; documentos: DocsResumo; cadastro: 'vazio' | 'incompleto' | 'completo';
  validacoes: { documental: boolean; financeira: boolean; academica: boolean }; desde: string; atualizado_em: string }
export interface FilaRegistro { formalizacao: string; contagem: Record<string, number>; itens: ItemRegistro[] }
export interface CadastroCandidato { cpf: string | null; rg: string | null; rg_orgao: string | null; nascimento: string | null; cep: string | null; logradouro: string | null;
  numero: string | null; complemento: string | null; bairro: string | null; cidade: string | null; uf: string | null; atualizado_em?: string }
export interface Dossie { protocolo: string; oportunidade_id: number; versao: number; etapa: string; formalizacao: string;
  pessoa: { nome: string; email: string | null; telefone: string | null; base_legal: string }; cadastro: CadastroCandidato | null;
  curso: { nome: string; turno: string; modalidade: string; campus: string; mensalidade_centavos: number }; coorte: string; forma_ingresso: string;
  proposta: { id: number; desconto_pct: number; valor_final_centavos: number; status: string; por_agente: boolean; aprovada_por: string | null } | null;
  bolsas: { programa: string; percentual: number; status: string }[];
  aceite: { aceito_em: string; evidencia_hash: string | null; desistencia_em: string | null } | null;
  documentos: ItemChecklist[]; origem: Record<string, string> | null; qualificacao: Record<string, unknown>;
  historico: { em: string; tipo: string; direcao: string; autor: string; resumo: string }[];
  registro: { situacao: string; numero_matricula: string | null; observacao: string | null; atualizado_em: string; atualizado_por: string | null } | null;
  validacoes: { documental: boolean; financeira: boolean; academica: boolean } }
export interface PortalCadastro { nome: string; email: string | null; telefone: string | null; situacao: 'vazio' | 'incompleto' | 'completo';
  formalizacao: 'contrato_online' | 'pre_matricula'; dados: CadastroCandidato | null }
// Migração 38: marketing próprio (substitui o RD Station).
export type TipoBloco = 'destaque' | 'beneficios' | 'numeros' | 'cursos' | 'depoimentos' | 'faq' | 'texto' | 'chamada';
export interface Bloco { tipo: TipoBloco; titulo?: string; texto?: string; botao?: string; itens?: { titulo?: string; texto?: string }[] }
export interface PaginaCaptacao { id: number; slug: string; titulo: string; formulario_id: number; formulario: string; blocos: Bloco[]; cor: string;
  publicada: boolean; atualizado_em: string; visitas_30d: number; leads_30d: number }
export interface Paginas { paginas: PaginaCaptacao[]; formularios: { id: number; titulo: string; slug: string; ativo: boolean }[] }
export interface PaginaPublica { slug: string; titulo: string; cor: string; blocos: Bloco[]; formulario_slug: string; formulario: FormularioPublico }
export interface FiltroSegmento { cursos?: number[]; etapas?: string[]; coortes?: string[]; canais?: string[]; campanhas?: number[]; faixas?: string[];
  sem_interacao_dias?: number; criado_desde?: string; criado_ate?: string; base_legal?: string[] }
export interface Segmentos { segmentos: { id: number; nome: string; filtro: FiltroSegmento; atualizado_em: string; total: number }[];
  cursos: { id: number; nome: string; turno: string }[]; campanhas: { id: number; nome: string; codigo: string }[]; canais: string[]; coortes: string[] }
export interface PreviaSegmento { total: number; aptos_email: number; aptos_whatsapp: number; amostra: string[] }
export interface Disparo { id: number; nome: string; segmento_id: number; segmento: string; canal: 'email' | 'whatsapp'; assunto: string | null; corpo: string;
  agendado_para: string | null; status: 'rascunho' | 'agendado' | 'gerado' | 'cancelado'; gerados: number; bloqueados: number; criado_por: string | null;
  aprovado_por: string | null; gerado_em: string | null; resultado: Record<string, number> | null }
export interface PassoFluxo { dia: number; canal: 'email' | 'whatsapp'; assunto?: string; corpo: string }
export interface Fluxo { id: number; nome: string; segmento_id: number; segmento: string; passos: PassoFluxo[]; ativo: boolean; ativado_por: string | null;
  atualizado_em: string; inscricoes: Record<string, number> | null; mensagens: Record<string, number> | null }
export interface Envios { envio_modo: 'simulacao' | 'integrador'; janela_envio: { inicio: string; fim: string; dias: number[] }; compartilhar_conversoes: boolean;
  contagem: Record<string, number>; descadastros_30d: number;
  mensagens: { id: number; canal: string; destino: string | null; assunto: string | null; corpo: string; status: string; motivo: string | null; origem: string;
    criado_em: string; enviada_em: string | null; erro: string | null }[] }
export interface Marketing { desde: string; ate: string; paginas: { slug: string; titulo: string; visitas: number; leads: number }[];
  origens: { canal: string; leads: number; pre_matriculas: number; efetivadas: number }[];
  campanhas: { id: number; nome: string; codigo: string; canal: string; leads: number; efetivadas: number; custo_centavos: number; custo_por_lead: number | null; custo_por_matricula: number | null }[];
  envios: Record<string, number>; eventos: Record<string, number>; descadastros: number }
export interface ResultadoImportacao { linhas: number; criados: number; existentes: number; ignorados: number; erros: { linha: number; motivo: string }[] }
export interface DescadastroPublico { instituicao: string; canal: 'email' | 'whatsapp'; destino: string | null; descadastrado: boolean; todos: boolean }
// Migração 40: scripts de objeção.
export interface ScriptVenda { id: number; codigo: string; categoria: string; titulo: string; gatilhos: string[]; produtos: string[]; canais: string[];
  objetivo: string | null; acolhimento: string | null; perguntas: string[]; resposta: string; evidencias: string | null; avanco: string | null; evitar: string | null;
  referencia: string | null; padrao: boolean; ativo: boolean; versao: number; aprovado: boolean; aprovado_por: string | null; aprovado_em: string | null;
  atualizado_em: string; usos: number; superadas: number; nao_superadas: number }
export interface Scripts { pode_gerir: boolean; scripts: ScriptVenda[] }
// migração 41: reputação online (convite para avaliar a todas as notas; nota baixa vira caso ou tarefa)
export interface Reputacao { avaliacao_link: string | null; avaliacao_canal: 'whatsapp' | 'email'; avaliacao_texto: string; avaliacao_nota_alerta: number;
  pode_gerir: boolean; automacao_ativa: boolean;
  ultimos_90d: { respostas: number; convites: number; sem_link: number; bloqueados: number; alertas: number; promotores: number; neutros: number; detratores: number };
  alertas_abertos: { oportunidade_id: number; nps: number; em: string; tipo: 'caso' | 'tarefa' }[] }
// Migração 44: coach ao vivo (v1 determinística; v2 com IA travada para ativação futura).
export interface CoachSugestao { script_id: number; codigo: string; categoria: string; titulo: string; aprovado: boolean; pontos: number;
  confianca: 'alta' | 'media' | 'baixa'; motivos: string[]; objetivo: string | null; acolhimento: string | null; perguntas: string[]; resposta: string;
  evidencias: string | null; avanco: string | null; evitar: string | null; texto: string }
export interface CoachAlerta { tipo: 'desistencia' | 'sinal_compra' | 'desconto' | 'canal_descadastrado'; nivel: 'critico' | 'atencao' | 'info'; mensagem: string;
  limite_pct?: number; pedido_pct?: number | null; proxima_acao?: { tipo: string; motivo?: string; objetivo?: string; dia?: number } }
export interface CoachIa { disponivel: boolean; ativo: boolean; motivo: string }
export interface Coach { sugestao_id: number; canal: string; versao: string; categorias: { categoria: string; pontos: number; termos: string[] }[];
  sugestoes: CoachSugestao[]; alertas: CoachAlerta[]; sem_correspondencia: boolean; categorias_disponiveis: string[] | null; regra: string; ia: CoachIa;
  contexto: { etapa: string; curso: string; modalidade: string; produto: string; desconto_max_pct: number; objecoes_abertas: string[];
    documentos: { obrigatorios: number; enviados: number; aprovados: number; recusados: number } | null; proxima_acao: { tipo: string; motivo?: string; objetivo?: string; dia?: number };
    bolsas: { nome: string; tipo: string; percentual_max: number }[]; descadastro: { whatsapp: boolean; email: boolean; telefone: boolean } } }
export interface CoachResumo { dias: number; consultas: number; equipe: number; agente: number; com_sugestao: number; sem_correspondencia: number; escolhidas: number;
  taxa_uso_pct: number | null; alertas: Record<string, number>; por_categoria: { categoria: string; consultas: number; escolhidas: number }[];
  scripts: { script_id: number; titulo: string; categoria: string; sugerido: number; escolhido: number }[];
  termos_proprios: { id: number; categoria: string; termo: string; peso: number }[]; termos_padrao: number; ia: CoachIa }
// Migração 45: vídeos para o candidato (link externo; envio pela ficha, pela automação ou pelo agente).
export type TipoVideo = 'institucional' | 'processo_seletivo' | 'infraestrutura' | 'curso' | 'coordenador' | 'depoimento';
export interface Video { id: number; curso_id: number | null; curso: string | null; tipo: TipoVideo; titulo: string; descricao: string | null; url: string;
  plataforma: string; duracao_seg: number | null; apresentador: string | null; mensagem: string | null; mensagem_padrao: string; autorizacao_imagem: boolean;
  autorizacao_registro: string | null; ativo: boolean; ordem: number; versao: number; aprovado: boolean; aprovado_por: string | null; aprovado_em: string | null;
  atualizado_em: string; envios: number; abertos: number; rastreados: number }
export interface Videos { pode_gerir: boolean; pode_aprovar: boolean; endereco_publico: string | null; link_rastreado: boolean; automacao_ativa: boolean; videos: Video[] }
export interface VideoDaOp { id: number; tipo: TipoVideo; titulo: string; descricao: string | null; plataforma: string; duracao_seg: number | null; apresentador: string | null;
  do_curso: boolean; aprovado: boolean; enviado_em: string | null; aberto_em: string | null; envios: number }
export interface VideosOp { videos: VideoDaOp[]; endereco_publico: string | null; link_rastreado: boolean; pode_enviar: boolean; bloqueios: { whatsapp: string | null; email: string | null } }
export interface EnvioVideo { envio_id: number; status: string; texto: string; link: string; rastreado: boolean; link_relativo: boolean }
export interface VideoPublico { url: string; titulo: string; plataforma: string; instituicao: string; demonstracao: boolean }

// migração 46: atendimento WhatsApp nativo
export type EstadoWa = 'robo' | 'fila' | 'humano' | 'encerrada';
export interface OpcaoWa { id: string; titulo: string; descricao?: string }
export interface ConversaWaResumo {
  id: number; estado: EstadoWa; passo: string; motivo: string | null; prioridade: number; nome: string; telefone: string; simulada: boolean;
  oportunidade_id: number | null; curso: string | null; etapa: string | null; atendente_id: string | null; atendente: string | null;
  fila_desde: string | null; janela_ate: string | null; janela_aberta: boolean; optout: boolean; atualizado_em: string;
  ultima: { texto: string | null; direcao: 'entrada' | 'saida'; autor: string; em: string } | null;
}
export interface MensagemWa {
  id: number; direcao: 'entrada' | 'saida'; autor: 'candidato' | 'robo' | 'equipe' | 'sistema'; tipo: 'texto' | 'resposta' | 'midia' | 'botoes' | 'lista' | 'outro';
  texto: string | null; opcoes: OpcaoWa[] | { botao: string; itens: OpcaoWa[] } | { id: string } | null; midia: string | null; status: string; erro: string | null;
  usuario: string | null; video_id: number | null; em: string;
}
export interface ConversaWa extends ConversaWaResumo {
  pode_atender: boolean; sou_atendente: boolean; coach_sugestao_id: number | null; ultima_entrada: string | null; mensagens: MensagemWa[];
}
export interface ConfigWa {
  ativo: boolean; numero_exibido: string | null; coorte: string; coorte_configurada: string | null; horario: { inicio: string; fim: string; dias: number[] };
  horario_texto: string; no_horario: boolean; boas_vindas: string | null; aviso_privacidade_url: string | null; enviar_videos: boolean; ia_ativo: false;
  endereco_publico: string | null; phone_number_id: string | null; chave_whatsapp: boolean; cursos: { id: number; nome: string; nivel: 'graduacao' | 'pos' }[] | null;
}
export interface PainelWa {
  pode_atender: boolean; pode_configurar: boolean; demonstracao: boolean; config: ConfigWa;
  indicadores: { conversas: number; transferidas: number; aguardando: number; em_atendimento: number; primeira_resposta_min: number | null; leads: number; links: number; descadastros: number };
  conversas: ConversaWaResumo[];
}

// migração 47: ponte de alunos com a Vértice
export interface EventoVertice {
  id: number; tipo: 'efetivada' | 'atualizada' | 'cancelada' | 'removida'; campos: string[]; origem: 'automatica' | 'inclusao' | 'reenvio' | 'demonstracao';
  criado_em: string; lido_em: string | null; leituras: number; resultado: 'acolhido' | 'pendente_curso' | 'erro' | 'ignorado' | null; resultado_detalhe: string | null;
  resultado_em: string | null; convite_fo: 'enviado' | 'confirmado' | 'recusado' | null; convite_fo_em: string | null; oportunidade_id: number; nome: string;
  curso: string | null; codigo_vertice: string | null; tem_cpf: boolean;
}
export interface AlunosVertice {
  pode_configurar: boolean; demonstracao: boolean;
  config: { ativo: boolean; ativado_em: string | null; contrato_declarado_em: string | null; contrato_declarado_por: string | null; chave: boolean; ultima_leitura: string | null };
  indicadores: { efetivadas: number; aguardando: number; acolhidos: number; atencao: number; cancelados: number; convites: number; convites_confirmados: number };
  cursos: { id: number; nome: string; campus: string; codigo_vertice: string | null }[] | null;
  eventos: EventoVertice[];
}

// migração 48: vendedor externo e comissões
export type CategoriaComissao = 'pos' | 'graduacao_presencial' | 'graduacao_ead';
export type SituacaoComissao = 'carencia' | 'a_pagar' | 'paga' | 'cancelada';
export type ValoresComissao = Record<CategoriaComissao, number | null>;
export interface LinkVendedor extends FormularioPublico { vendedor: string; coorte: string }
export interface LancamentoVendedor { id: number; tipo: 'comissao' | 'estorno'; categoria: CategoriaComissao; valor_centavos: number; situacao: SituacaoComissao;
  efetivada_em: string; liberada_em: string; paga_em: string | null; pagamento_ref: string | null; motivo: string | null; aluno: string | null }
export interface AlunoVendedor { oportunidade_id: number; nome: string; curso: string; coorte: string; criado_em: string; etapa: string;
  atribuicao: 'atribuida' | 'disputa' | 'recusada'; origem: 'link_aluno' | 'vendedor' | 'demonstracao';
  documentos: { descricao: string; situacao: 'aprovado' | 'enviado' | 'recusado' | 'pendente' }[];
  comissao: { valor_centavos: number; situacao: SituacaoComissao; liberada_em: string } | null }
export interface PainelVendedor { vendedor: { id: number; nome: string; codigo: string; ativo: boolean; regiao: string | null }; ies_id: number; instituicao: string;
  link_ativo: boolean; valores: ValoresComissao; dias_carencia: number; cursos: { id: number; nome: string; modalidade: string; nivel: string }[];
  alunos: AlunoVendedor[]; extrato: LancamentoVendedor[]; totais: { carencia: number; a_pagar: number; pago: number; matriculas: number } }
export interface VendedorResumo { id: number; nome: string; codigo: string; regiao: string | null; ativo: boolean; com_login: boolean; acesso_ativo: boolean;
  cadastros: number; matriculas: number; carencia: number; a_pagar: number; pago: number }
export interface DisputaVenda { oportunidade_id: number; aluno: string; curso: string; etapa: string; vendedor: string; vendedor_id: number; origem: string;
  motivo: string | null; criado_em: string; responsavel: string | null; oportunidade_criada_em: string }
export interface LancamentoComissao extends Omit<LancamentoVendedor, 'aluno'> { vendedor_id: number; vendedor: string; oportunidade_id: number | null;
  aluno: string | null; curso: string | null; paga_por: string | null; estorno_de: number | null }
export interface PainelComissoes {
  config: { ativo: boolean; formulario_id: number | null; formulario: string | null; dias_disputa: number; dias_carencia: number; dias_estorno: number;
    contrato_declarado_em: string | null; contrato_declarado_por: string | null };
  pode_configurar: boolean; pode_pagar: boolean; pode_decidir: boolean;
  formularios: { id: number; titulo: string; coorte: string }[]; valores: ValoresComissao;
  tabela: { categoria: CategoriaComissao; valor_centavos: number; vigente_desde: string; criado_por: string | null }[];
  vendedores: VendedorResumo[]; disputas: DisputaVenda[]; lancamentos: LancamentoComissao[];
  resumo: { carencia: number; a_pagar: number; pago: number; disputas: number } }
