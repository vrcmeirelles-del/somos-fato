-- Fluxo funcional sintético. Executar somente em PostgreSQL local descartável.
begin;
reset role;
create temp table caso37 (chave text primary key, j jsonb);
grant all on caso37 to authenticated, anon;
set role authenticated;
select set_config('request.jwt.claim.sub',teste.id('gestor_a')::text,false);
insert into caso37 values('turma',to_jsonb(public.rpc_salvar_turma_ingresso(1,1,'2029.2','Direito A',1)));
reset role;
insert into public.campanhas(ies_id,coorte,nome,codigo,canal,inicio,fim,status,criado_por)
values(1,'2029.2','Campanha de transferência fictícia','campanha-teste-dir','site',current_date,current_date+30,'ativa',teste.id('gestor_a'));
insert into caso37 select 'camp',to_jsonb(id) from public.campanhas where codigo='campanha-teste-dir';
set role authenticated;
select set_config('request.jwt.claim.sub',teste.id('gestor_a')::text,false);
insert into caso37 values('form',public.rpc_salvar_formulario(1,jsonb_build_object('slug','direito-ficticio-37','titulo','Transferência para Direito','coorte','2029.2',
 'forma_ingresso','transferencia','cursos',jsonb_build_array(1),'campanha_id',(select (j#>>'{}')::bigint from caso37 where chave='camp'),
 'texto_consentimento','Autorizo o uso de dados fictícios para validar o processo local de matrícula.')));
select public.rpc_vincular_oferta_ingresso(1,(select (j->>'id')::bigint from caso37 where chave='form'),(select (j#>>'{}')::bigint from caso37 where chave='turma'));
insert into caso37 values('direto',public.rpc_salvar_formulario(1,jsonb_build_object('slug','direito-direto-37','titulo','Transferência orgânica','coorte','2029.2',
 'forma_ingresso','transferencia','cursos',jsonb_build_array(1),'texto_consentimento','Autorizo usar dados fictícios para este teste local de matrícula.')));
select public.rpc_vincular_oferta_ingresso(1,(select (j->>'id')::bigint from caso37 where chave='direto'),(select (j#>>'{}')::bigint from caso37 where chave='turma'));
select public.rpc_config_vitrine_ingresso(1,true,'faculdade-alfa-teste');
select public.rpc_configurar_documentos(1,null,'{"forma_ingresso":"transferencia","tipo":"plano_ensino","descricao":"Plano de ensino da instituição de origem","obrigatorio":true}'::jsonb);

reset role; set role anon;
select teste.ok((public.rpc_publico_vitrine_ingresso('faculdade-alfa-teste')->'ofertas'->0->>'formulario')='direito-direto-37',
 'vitrine institucional usa o canal orgânico sem atribuir visita a uma campanha');
insert into caso37 values('vitrine',public.rpc_publico_formulario('direito-ficticio-37'));
select teste.ok((select j->>'coorte'='2029.2' and j->>'forma_ingresso'='transferencia' and j->'ofertas'->0->>'turma'='Direito A' and j->'ofertas'->0->>'restantes'='1' from caso37 where chave='vitrine'),'vitrine escolar: turma, período, ingresso e vaga');
insert into caso37 values('inscricao',jsonb_build_object('curso_id',1,'turma_id',(select j from caso37 where chave='turma'),'nome','Candidata Fictícia',
 'email','m360-caso37@example.invalid','tempo_ms',5000,'aceite',true,'versao_consentimento',1));
insert into caso37 values('portal',public.rpc_publico_inscrever('direito-ficticio-37',(select j from caso37 where chave='inscricao')));
select teste.ok(length((select j->>'portal' from caso37 where chave='portal'))=64,'link pessoal para candidatura nova');
select teste.ok(not(public.rpc_publico_inscrever('direito-ficticio-37',(select j from caso37 where chave='inscricao')) ? 'portal'),'candidatura repetida não emite novo link');
insert into caso37 values('candidata',public.rpc_publico_portal((select j->>'portal' from caso37 where chave='portal')));
select teste.ok((select jsonb_array_length(j->'inscricoes')=1 and j->'inscricoes'->0->>'turma'='Direito A' from caso37 where chave='candidata'),'apenas uma candidatura à turma no portal');
insert into caso37 select 'id',j->'inscricoes'->0->'id' from caso37 where chave='candidata';
select teste.ok(exists(select 1 from jsonb_array_elements(public.rpc_publico_portal_documentos((select j->>'portal' from caso37 where chave='portal'))->0->'checklist') c
 where c->>'tipo'='plano_ensino' and (c->>'obrigatorio')::boolean),'checklist de transferência configurado pela IES');
select public.rpc_publico_enviar_documento((select j->>'portal' from caso37 where chave='portal'),(select (j#>>'{}')::bigint from caso37 where chave='id'),
 c->>'tipo','ficticio.pdf',encode(convert_to('%PDF-1.4 documento sintético de teste','UTF8'),'base64'))
 from jsonb_array_elements(public.rpc_publico_portal_documentos((select j->>'portal' from caso37 where chave='portal'))->0->'checklist') c
 where (c->>'obrigatorio')::boolean;

reset role; set role authenticated;
select set_config('request.jwt.claim.sub',teste.id('gestor_a')::text,false);
create function pg_temp.passo37(p_etapa text) returns void language plpgsql as $$
declare id37 bigint; v integer;
begin
 select (j#>>'{}')::bigint into id37 from caso37 where chave='id';
 v := (public.rpc_detalhe(id37)->'oportunidade'->>'versao')::int;
 perform public.rpc_mover_etapa(id37,p_etapa,v,null);
end $$;
select teste.ok((public.rpc_listar_oportunidades(1,p_coorte=>'2029.2')->'itens'->0->>'turma')='Direito A',
 'mesma candidatura com turma visível na fila do CRM');
select pg_temp.passo37('contato'); select pg_temp.passo37('inscrito'); select pg_temp.passo37('pre_matricula'); select pg_temp.passo37('matricula_comercial');
select teste.ok((public.rpc_turmas_ingresso(1,'2029.2')->0->>'ocupadas')::int=0,'matrícula comercial ainda não ocupa vaga');

select set_config('request.jwt.claim.sub',teste.id('secretaria_a')::text,false);
select public.rpc_revisar_documento((h->>'id')::bigint,'aprovado',null) from
 jsonb_array_elements(public.rpc_documentos((select (j#>>'{}')::bigint from caso37 where chave='id'))->'historico') h;
create function pg_temp.val37(p_dim text) returns void language plpgsql as $$
declare id37 bigint; v integer;
begin
 select (j#>>'{}')::bigint into id37 from caso37 where chave='id';
 v := (public.rpc_detalhe(id37)->'oportunidade'->>'versao')::int;
 perform public.rpc_validar(id37,p_dim,'valida','Evidência sintética validada',v);
end $$;
select set_config('request.jwt.claim.sub',teste.id('coord_dir_a')::text,false);
select public.rpc_salvar_aproveitamento((select (j#>>'{}')::bigint from caso37 where chave='id'),
  '{"instituicao_origem":"IES de Origem Fictícia","curso_origem":"Direito","semestre_sugerido":2,
    "disciplinas":[{"nome":"Introdução ao Direito","carga":60,"equivalente":"Introdução ao Direito","situacao":"aproveitada"}],
    "parecer":"Parecer positivo para a disciplina de origem.","plano_restante":"Cursar as disciplinas regulares a partir do segundo semestre."}'::jsonb,true);
reset role; set role anon;
select teste.ok(public.rpc_publico_portal_aproveitamento((select j->>'portal' from caso37 where chave='portal'))->0->>'plano_restante'
  like 'Cursar as disciplinas%', 'candidato vê o percurso restante depois de parecer concluído');
reset role; set role authenticated;
select set_config('request.jwt.claim.sub',teste.id('secretaria_a')::text,false);
select pg_temp.val37('documental'); select pg_temp.val37('academica');
select set_config('request.jwt.claim.sub',teste.id('financeiro_a')::text,false);
select pg_temp.val37('financeira');
select set_config('request.jwt.claim.sub',teste.id('secretaria_a')::text,false);
select public.rpc_confirmar(id37,(public.rpc_detalhe(id37)->'oportunidade'->>'versao')::int)
 from (select (j#>>'{}')::bigint id37 from caso37 where chave='id') s;
select set_config('request.jwt.claim.sub',teste.id('gestor_a')::text,false);
insert into caso37 values('bi',public.rpc_turmas_ingresso(1,'2029.2'));
select teste.ok((select j->0->>'ocupadas'='1' and j->0->'etapas'->>'confirmado'='1' and j->0->'campanhas'->0->>'confirmados'='1'
 and j->0->'campanhas'->0->>'id'=(select j#>>'{}' from caso37 where chave='camp') from caso37 where chave='bi'),
 'um ingresso confirmado pela campanha no BI da turma');
select teste.ok(jsonb_array_length(public.rpc_exportar_ingressos_turmas(1,'2029.2'))=1,'um único registro exportável');
select set_config('request.jwt.claim.sub',teste.id('gestor_b')::text,false);
select teste.ok(public.rpc_turmas_ingresso(2,'2029.2')='[]'::jsonb,'outra instituição não teve variação no BI');
reset role; set role anon;
select teste.ok(jsonb_array_length(public.rpc_publico_formulario('direito-ficticio-37')->'ofertas')=0,'turma lotada não é ofertada');
reset role; set role authenticated;
select set_config('request.jwt.claim.sub',teste.id('gestor_a')::text,false);
select public.rpc_cancelar(id37,(public.rpc_detalhe(id37)->'oportunidade'->>'versao')::int,'Cancelamento local de teste')
 from (select (j#>>'{}')::bigint id37 from caso37 where chave='id') s;
select teste.ok((public.rpc_turmas_ingresso(1,'2029.2')->0->>'ocupadas')::int=0,'cancelamento devolve capacidade');
select teste.ok((public.rpc_exportar_ingressos_turmas(1,'2029.2')->0->>'cancelado_em') is not null,'cancelamento exportável com a mesma chave');
reset role;
rollback;
