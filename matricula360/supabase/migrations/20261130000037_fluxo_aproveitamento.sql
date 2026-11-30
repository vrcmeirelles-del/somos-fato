-- Fluxo humano de aproveitamento. Não aplica a Portaria UNITOP a outras IES,
-- não calcula prazo/período/preço nem envia comunicações. Aplicação remota pendente.
begin;
create table public.aproveitamento_fluxos (
 oportunidade_id bigint primary key references public.oportunidades(id),
 ies_id bigint not null references public.ies(id),
 versao integer not null default 1 check (versao > 0),
 status text not null default 'recebido' check (status in ('recebido','aguardando_documentos','em_analise','decidido','aguardando_autorizacao','aguardando_lancamento','concluido')),
 dados jsonb not null default '{}' check (jsonb_typeof(dados) = 'object'),
 atualizado_em timestamptz not null default now()
);
create table public.aproveitamento_revisoes (
 id bigint generated always as identity primary key,
 oportunidade_id bigint not null references public.aproveitamento_fluxos(oportunidade_id),
 versao integer not null,
 acao text not null,
 status text not null,
 dados jsonb not null,
 analise jsonb,
 por uuid not null references public.usuarios(id),
 em timestamptz not null default now(),
 unique(oportunidade_id,versao)
);
create table public.aproveitamento_autoridades (
 ies_id bigint not null references public.ies(id),
 usuario_id uuid not null references public.usuarios(id),
 cargo text not null check(cargo in ('proadm','prograd')),
 ato text not null check(length(trim(ato)) between 10 and 2000),
 designado_por uuid not null references public.usuarios(id),
 em timestamptz not null default now(),
 revogado_em timestamptz,
 primary key (ies_id,usuario_id)
);
create index aprov_rev_op on public.aproveitamento_revisoes(oportunidade_id);
alter table public.aproveitamento_fluxos enable row level security;
alter table public.aproveitamento_revisoes enable row level security;
alter table public.aproveitamento_autoridades enable row level security;
create policy mfa_obrigatorio on public.aproveitamento_fluxos as restrictive for all to authenticated using ((select privado.mfa_ok()));
create policy mfa_obrigatorio on public.aproveitamento_revisoes as restrictive for all to authenticated using ((select privado.mfa_ok()));
create policy mfa_obrigatorio on public.aproveitamento_autoridades as restrictive for all to authenticated using ((select privado.mfa_ok()));
revoke all on public.aproveitamento_fluxos, public.aproveitamento_revisoes, public.aproveitamento_autoridades from anon, authenticated;

insert into public.matriz_permissoes(operacao,modulo,descricao,papeis,abrangencia_minima,rpc) values
 ('aproveitamento.triar','Conversão e Matrículas','Protocolar e acompanhar documentação',array['gestor','secretaria','coordenador'],'curso','rpc_movimentar_aproveitamento'),
 ('aproveitamento.decidir','Conversão e Matrículas','Decisão curricular pela coordenação',array['coordenador'],'curso','rpc_movimentar_aproveitamento'),
 ('aproveitamento.financeiro','Conversão e Matrículas','Registrar enquadramento financeiro documentado',array['gestor','financeiro'],'curso','rpc_movimentar_aproveitamento'),
 ('aproveitamento.lancar','Conversão e Matrículas','Registrar comprovante de lançamento acadêmico',array['secretaria'],'curso','rpc_movimentar_aproveitamento')
on conflict (operacao) do nothing;

create function privado.aproveitamento_autoridade(p_ies bigint, p_curso bigint) returns boolean
language sql stable security definer set search_path='' as $$
 select privado.tem_acesso(p_ies,p_curso,array['gestor','reitoria']) and exists (
 select 1 from public.aproveitamento_autoridades a where a.ies_id=p_ies and a.usuario_id=(select auth.uid()) and a.revogado_em is null)
$$;
revoke all on function privado.aproveitamento_autoridade(bigint,bigint) from public,anon,authenticated;

create function public.rpc_designar_autoridade_aproveitamento(p_ies bigint,p_usuario uuid,p_cargo text,p_ato text,p_revogar boolean default false)
returns jsonb language plpgsql security definer set search_path='' as $$
begin
 perform privado.exigir_usuario();
 if not privado.tem_acesso_ies(p_ies,array['gestor']) then raise exception 'Gestão institucional requerida' using errcode='42501'; end if;
 if length(trim(coalesce(p_ato,''))) not between 10 and 2000 then raise exception 'Referencie o ato formal de designação ou revogação' using errcode='22023'; end if;
 if p_revogar then
  update public.aproveitamento_autoridades set revogado_em=now() where ies_id=p_ies and usuario_id=p_usuario and revogado_em is null;
 else
  if p_cargo is null or p_cargo not in ('proadm','prograd') then raise exception 'Selecione a Pró-Reitoria competente' using errcode='22023'; end if;
  if not exists (select 1 from public.escopos e join public.usuarios u on u.id=e.usuario_id where e.usuario_id=p_usuario and e.ies_id=p_ies and e.papel in ('gestor','reitoria') and e.revogado_em is null and u.revogado_em is null) then
   raise exception 'Autoridade precisa de acesso ativo de gestão ou reitoria nesta instituição' using errcode='22023'; end if;
  insert into public.aproveitamento_autoridades(ies_id,usuario_id,cargo,ato,designado_por) values(p_ies,p_usuario,p_cargo,trim(p_ato),(select auth.uid()))
  on conflict(ies_id,usuario_id) do update set cargo=excluded.cargo,ato=excluded.ato,designado_por=excluded.designado_por,em=now(),revogado_em=null;
 end if;
 perform privado.auditar(p_ies,'aproveitamento.autoridade','usuario',p_usuario::text,jsonb_build_object('cargo',p_cargo,'ato',p_ato,'revogada',p_revogar));
 return jsonb_build_object('ok',true);
end $$;

-- Preserva a API anterior para registros sem protocolo; não permite usá-la para
-- contornar versão, competência ou autorização de um protocolo governado.
alter function public.rpc_salvar_aproveitamento(bigint,jsonb,boolean) rename to salvar_aproveitamento_base;
alter function public.salvar_aproveitamento_base(bigint,jsonb,boolean) set schema privado;
revoke all on function privado.salvar_aproveitamento_base(bigint,jsonb,boolean) from public,anon,authenticated;
create function public.rpc_salvar_aproveitamento(p_op bigint,p_dados jsonb,p_concluir boolean default false)
returns jsonb language plpgsql security definer set search_path='' as $$
declare o public.oportunidades;
begin
 o:=privado.op_operacao(p_op,'aproveitamento.analisar');
 if exists(select 1 from public.aproveitamento_fluxos where oportunidade_id=p_op) then raise exception 'Use o protocolo versionado de aproveitamento' using errcode='22023'; end if;
 if p_concluir and not privado.tem_acesso(o.ies_id,o.curso_id,array['coordenador']) then raise exception 'Conclusão reservada à coordenação do curso' using errcode='42501'; end if;
 return privado.salvar_aproveitamento_base(p_op,p_dados,p_concluir);
end $$;

create function public.rpc_fluxo_aproveitamento(p_op bigint) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r jsonb; o public.oportunidades;
begin
 r:=public.rpc_aproveitamento(p_op); -- autenticação, MFA e escopo já verificados
 select * into o from public.oportunidades where id=p_op;
 return r || jsonb_build_object(
 'fluxo',(select to_jsonb(f) - 'ies_id' from public.aproveitamento_fluxos f where f.oportunidade_id=p_op),
 'permissoes',jsonb_build_object('triar',privado.tem_acesso(o.ies_id,o.curso_id,array['gestor','secretaria','coordenador']),
 'decidir',privado.tem_acesso(o.ies_id,o.curso_id,array['coordenador']), 'financeiro',privado.tem_acesso(o.ies_id,o.curso_id,array['gestor','financeiro']),
 'autorizar',privado.aproveitamento_autoridade(o.ies_id,o.curso_id), 'lancar',privado.tem_acesso(o.ies_id,o.curso_id,array['secretaria']),
 'designar',privado.tem_acesso_ies(o.ies_id,array['gestor'])),
 'historico',(select coalesce(jsonb_agg(jsonb_build_object('versao',v.versao,'acao',v.acao,'status',v.status,'por',privado.nome_usuario(v.por),'em',v.em) order by v.versao desc),'[]') from public.aproveitamento_revisoes v where v.oportunidade_id=p_op),
 'autoridades',(select coalesce(jsonb_agg(jsonb_build_object('usuario_id',a.usuario_id,'nome',privado.nome_usuario(a.usuario_id),'cargo',a.cargo,'ato',a.ato)),'[]') from public.aproveitamento_autoridades a where a.ies_id=o.ies_id and a.revogado_em is null),
 'equipe_autorizavel',case when privado.tem_acesso_ies(o.ies_id,array['gestor']) then
  (select coalesce(jsonb_agg(z),'[]') from (select distinct u.id,u.nome from public.escopos e join public.usuarios u on u.id=e.usuario_id
   where e.ies_id=o.ies_id and e.papel in ('gestor','reitoria') and e.revogado_em is null and u.revogado_em is null) z) else '[]'::jsonb end,
 'ies_id',o.ies_id);
end $$;

create function public.rpc_movimentar_aproveitamento(p_op bigint,p_versao integer,p_acao text,p_dados jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare o public.oportunidades; f public.aproveitamento_fluxos; a public.aproveitamentos;
 d jsonb:=coalesce(p_dados,'{}'); meta jsonb; resultado jsonb; x jsonb; limpo jsonb:='[]'; novas jsonb; cargo text; anterior integer;
begin
 -- Serializa também a primeira criação e as chamadas da API legada.
 perform privado.exigir_usuario();
 select * into o from public.oportunidades where id=p_op for update;
 if not found or not privado.ve_op(o.ies_id,o.curso_id,o.responsavel_id,array['gestor','reitoria','coordenador','comercial','secretaria','financeiro']) then
  perform privado.erro_http(404,'P0002','Não encontrado'); end if;
 if exists(select 1 from public.pessoas where id=o.pessoa_id and anonimizada_em is not null) then raise exception 'Cadastro anonimizado' using errcode='22023'; end if;
 if p_acao='autorizar' then
  if not privado.aproveitamento_autoridade(o.ies_id,o.curso_id) then raise exception 'Autoridade não designada' using errcode='42501'; end if;
 elsif p_acao='enquadrar' then
  if not privado.tem_acesso(o.ies_id,o.curso_id,array['gestor','financeiro']) then raise exception 'Perfil financeiro requerido' using errcode='42501'; end if;
 elsif p_acao='lancar' then
  if not privado.tem_acesso(o.ies_id,o.curso_id,array['secretaria']) then raise exception 'Lançamento reservado à Secretaria' using errcode='42501'; end if;
 elsif not privado.tem_acesso(o.ies_id,o.curso_id,array['gestor','secretaria','coordenador']) then
  raise exception 'Perfil sem permissão para triagem ou análise' using errcode='42501'; end if;
 if p_acao is null or jsonb_typeof(d)<>'object' or length(d::text)>100000 then raise exception 'Ação ou dados inválidos' using errcode='22023'; end if;
 select * into f from public.aproveitamento_fluxos where oportunidade_id=p_op for update;
 anterior:=coalesce(f.versao,0);
 if p_versao is distinct from anterior then raise exception 'Conflito de versão: recarregue o protocolo' using errcode='40001'; end if;
 select * into a from public.aproveitamentos where oportunidade_id=p_op for update;
 if f.oportunidade_id is null then
  if p_acao<>'abrir' then raise exception 'Abra o protocolo primeiro' using errcode='22023'; end if;
  if a.status='concluida' then raise exception 'Análise legada concluída: preserve o resultado e solicite revisão institucional' using errcode='22023'; end if;
  resultado:=privado.salvar_aproveitamento_base(p_op,d,false);
  insert into public.aproveitamento_fluxos(oportunidade_id,ies_id) values(p_op,o.ies_id) returning * into f;
 elsif p_acao='abrir' then raise exception 'Protocolo já aberto' using errcode='22023'; end if;
 if f.status='concluido' and p_acao not in ('reabrir','comunicar') then raise exception 'Protocolo concluído; uma retificação exige reabertura justificada' using errcode='22023'; end if;
 meta:=f.dados;
 if p_acao in ('abrir','triagem') then
  if f.status not in ('recebido','aguardando_documentos','em_analise') then raise exception 'Reabra o parecer antes de alterar a documentação' using errcode='22023'; end if;
  if d ? 'instituicao_origem' or d ? 'curso_origem' then
   if length(trim(coalesce(d->>'instituicao_origem',a.instituicao_origem,''))) not between 3 and 200 or length(trim(coalesce(d->>'curso_origem',a.curso_origem,''))) not between 3 and 200 then raise exception 'Informe instituição e curso de origem' using errcode='22023'; end if;
   update public.aproveitamentos set instituicao_origem=trim(coalesce(d->>'instituicao_origem',instituicao_origem)),curso_origem=trim(coalesce(d->>'curso_origem',curso_origem)) where oportunidade_id=p_op;
  end if;
  if d ? 'pendencias' and (jsonb_typeof(d->'pendencias')<>'array' or jsonb_array_length(d->'pendencias')>100) then raise exception 'Pendências inválidas' using errcode='22023'; end if;
  for x in select * from jsonb_array_elements(coalesce(d->'pendencias','[]')) loop
   if length(trim(coalesce(x->>'item','')))<2 or length(trim(coalesce(x->>'motivo','')))<3 or coalesce(x->>'situacao','') not in ('aberta','recebida','conferida') then raise exception 'Informe item, motivo e situação de cada pendência' using errcode='22023'; end if;
  end loop;
  meta:=meta || (select coalesce(jsonb_object_agg(key,value),'{}') from jsonb_each(d) where key=any(array['periodo_declarado','periodo_provisorio','data_ingresso','evidencia_ingresso','historico_ref','ementas_ref','declaracao_integral_ref','pendencias','limite_documental','fundamento_prazo']));
  if nullif(meta->>'data_ingresso','') is not null then perform (meta->>'data_ingresso')::date; end if;
  if nullif(meta->>'limite_documental','') is not null then
   perform (meta->>'limite_documental')::date;
   if length(trim(coalesce(meta->>'fundamento_prazo','')))<10 then raise exception 'Prazo manual exige fundamento institucional validado' using errcode='22023'; end if;
  end if;
  meta:=meta||jsonb_build_object('triado_por',(select auth.uid()),'triado_em',now());
  f.status:=case when exists(select 1 from jsonb_array_elements(coalesce(meta->'pendencias','[]')) z where z->>'situacao'<>'conferida') then 'aguardando_documentos' else 'em_analise' end;
 elsif p_acao in ('rascunho','decidir') then
  if f.status not in ('recebido','aguardando_documentos','em_analise') then raise exception 'Reabra o parecer para revisar a análise' using errcode='22023'; end if;
  if p_acao='decidir' and not privado.tem_acesso(o.ies_id,o.curso_id,array['coordenador']) then raise exception 'Decisão reservada à coordenação do curso' using errcode='42501'; end if;
  meta:=meta||(select coalesce(jsonb_object_agg(key,value),'{}') from jsonb_each(d) where key=any(array['matriz_destino','fundamento_periodo','periodo_confirmado','remanescentes']));
  if p_acao='decidir' then
   if f.status='aguardando_documentos' or exists(select 1 from jsonb_array_elements(coalesce(meta->'pendencias','[]')) z where z->>'situacao'<>'conferida') then raise exception 'Conclua a conferência das pendências' using errcode='22023'; end if;
   if length(trim(coalesce(meta->>'historico_ref','')))<3 or length(trim(coalesce(meta->>'ementas_ref','')))<3 or length(trim(coalesce(meta->>'declaracao_integral_ref','')))<3 then raise exception 'Referencie histórico, ementas e declaração integral conferidos' using errcode='22023'; end if;
   if length(trim(coalesce(meta->>'matriz_destino','')))<3 or length(trim(coalesce(meta->>'fundamento_periodo','')))<10 or coalesce((meta->>'periodo_confirmado')::int,0) not between 1 and 12 then raise exception 'Informe matriz, período confirmado e fundamento da coordenação' using errcode='22023'; end if;
   for x in select * from jsonb_array_elements(coalesce(d->'disciplinas',a.disciplinas,'[]')) loop
    if length(trim(coalesce(x->>'justificativa','')))<10 or length(trim(coalesce(x->>'documento_ref','')))<3 or coalesce(x->>'unidade','') not in ('hora_relogio','hora_aula') then raise exception 'Cada disciplina exige justificativa, referência e unidade de carga horária' using errcode='22023'; end if;
    if x->>'situacao' in ('aproveitada','parcial') and (x->>'origem_concluida' is distinct from 'true' or coalesce(x->>'nota','') !~ '^[0-9]+([.,][0-9]+)?$') then raise exception 'Aproveitamento exige conclusão comprovada e nota numérica de origem' using errcode='22023'; end if;
   end loop;
   d:=d||jsonb_build_object('semestre_sugerido',(meta->>'periodo_confirmado')::int);
  end if;
  resultado:=privado.salvar_aproveitamento_base(p_op,d,p_acao='decidir');
  -- Preserva evidências adicionais que a API antiga não conhecia.
  select disciplinas into novas from public.aproveitamentos where oportunidade_id=p_op;
  select coalesce(jsonb_agg(n.value || (select coalesce(jsonb_object_agg(key,value),'{}') from jsonb_each(coalesce(d->'disciplinas',a.disciplinas)->(n.ord::int-1)) where key=any(array['justificativa','documento_ref','unidade','origem_concluida'])) order by n.ord),'[]') into limpo
   from jsonb_array_elements(novas) with ordinality n(value,ord);
  update public.aproveitamentos set disciplinas=limpo where oportunidade_id=p_op;
  if p_acao='decidir' then
   meta:=meta||jsonb_build_object('parecer_versao',anterior+1,'decidido_por',(select auth.uid()),'decidido_em',now()); f.status:='decidido';
  end if;
 elsif p_acao='enquadrar' then
  if length(trim(coalesce(d->>'enquadramento_financeiro','')))<10 or length(trim(coalesce(d->>'edital_ref','')))<3 then raise exception 'Informe enquadramento e ato/edital aplicável' using errcode='22023'; end if;
  meta:=meta||jsonb_build_object('enquadramento_financeiro',d->>'enquadramento_financeiro','edital_ref',d->>'edital_ref','financeiro_por',(select auth.uid()),'financeiro_em',now());
 elsif p_acao='classificar' then
  if f.status not in ('decidido','aguardando_autorizacao','aguardando_lancamento') or coalesce(d->>'tempestividade','') not in ('tempestivo','intempestivo') or length(trim(coalesce(d->>'fundamento_tempestividade','')))<10 then raise exception 'Classificação após decisão exige situação e fundamento institucional' using errcode='22023'; end if;
  meta:=(meta-'autorizacao')||jsonb_build_object('tempestividade',d->>'tempestividade','fundamento_tempestividade',d->>'fundamento_tempestividade','classificado_por',(select auth.uid()));
  f.status:=case when d->>'tempestividade'='intempestivo' then 'aguardando_autorizacao' else 'aguardando_lancamento' end;
 elsif p_acao='autorizar' then
  if not privado.aproveitamento_autoridade(o.ies_id,o.curso_id) then raise exception 'Autorização exige autoridade formalmente designada e acesso ativo' using errcode='42501'; end if;
  if f.status<>'aguardando_autorizacao' or length(trim(coalesce(d->>'ato_autorizacao','')))<10 then raise exception 'Referencie a autorização expressa para este protocolo intempestivo' using errcode='22023'; end if;
  select a1.cargo into cargo from public.aproveitamento_autoridades a1 where a1.ies_id=o.ies_id and a1.usuario_id=(select auth.uid());
  meta:=meta||jsonb_build_object('autorizacao',jsonb_build_object('por',(select auth.uid()),'cargo',cargo,'em',now(),'ato',d->>'ato_autorizacao','parecer_versao',meta->'parecer_versao'));
  f.status:='aguardando_lancamento';
 elsif p_acao='lancar' then
  if f.status<>'aguardando_lancamento' or length(trim(coalesce(d->>'comprovante_lancamento','')))<10 then raise exception 'Informe comprovante do lançamento após as autorizações' using errcode='22023'; end if;
  if meta->>'tempestividade'='intempestivo' and (meta->'autorizacao' is null or meta->'autorizacao'->'parecer_versao' is distinct from meta->'parecer_versao') then raise exception 'Falta autorização expressa para esta versão do parecer' using errcode='22023'; end if;
  meta:=meta||jsonb_build_object('comprovante_lancamento',d->>'comprovante_lancamento','lancado_por',(select auth.uid()),'lancado_em',now()); f.status:='concluido';
 elsif p_acao='comunicar' then
  if length(trim(coalesce(d->>'texto','')))<10 or length(trim(coalesce(d->>'comprovante','')))<3 then raise exception 'Informe texto e comprovante da comunicação manual realizada' using errcode='22023'; end if;
  meta:=meta||jsonb_build_object('ultima_comunicacao',jsonb_build_object('texto',d->>'texto','comprovante',d->>'comprovante','em',now(),'por',(select auth.uid())));
 elsif p_acao='reabrir' then
  if not privado.tem_acesso(o.ies_id,o.curso_id,array['coordenador']) then raise exception 'Reabertura reservada à coordenação' using errcode='42501'; end if;
  if f.status not in ('decidido','aguardando_autorizacao','aguardando_lancamento','concluido') or length(trim(coalesce(d->>'motivo','')))<10 then raise exception 'Reabertura exige parecer decidido e justificativa' using errcode='22023'; end if;
  meta:=(meta-'autorizacao'-'parecer_versao'-'periodo_confirmado'-'comprovante_lancamento'-'enquadramento_financeiro'-'financeiro_por'-'financeiro_em')||jsonb_build_object('motivo_reabertura',d->>'motivo');
  update public.aproveitamentos set status='em_analise',concluida_em=null where oportunidade_id=p_op;
  f.status:='em_analise';
 else raise exception 'Ação desconhecida' using errcode='22023';
 end if;
 update public.aproveitamento_fluxos set versao=anterior+1,status=f.status,dados=meta,atualizado_em=now() where oportunidade_id=p_op returning * into f;
 insert into public.aproveitamento_revisoes(oportunidade_id,versao,acao,status,dados,analise,por)
 values(p_op,f.versao,p_acao,f.status,f.dados,(select to_jsonb(z) from public.aproveitamentos z where z.oportunidade_id=p_op),(select auth.uid()));
 perform privado.auditar(o.ies_id,'aproveitamento.'||p_acao,'oportunidade',p_op::text,jsonb_build_object('versao',f.versao,'status',f.status));
 return public.rpc_fluxo_aproveitamento(p_op);
end $$;

-- Todas as permissões são verificadas no servidor por ação.
revoke all on function public.rpc_movimentar_aproveitamento(bigint,integer,text,jsonb),public.rpc_designar_autoridade_aproveitamento(bigint,uuid,text,text,boolean),public.rpc_fluxo_aproveitamento(bigint),public.rpc_salvar_aproveitamento(bigint,jsonb,boolean) from public,anon;
grant execute on function public.rpc_movimentar_aproveitamento(bigint,integer,text,jsonb),public.rpc_designar_autoridade_aproveitamento(bigint,uuid,text,text,boolean),public.rpc_fluxo_aproveitamento(bigint),public.rpc_salvar_aproveitamento(bigint,jsonb,boolean) to authenticated;

create or replace function public.rpc_publico_portal_aproveitamento(p_token text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare pessoa public.pessoas;
begin
 pessoa:=privado.portal_pessoa(p_token);
 return (select coalesce(jsonb_agg(jsonb_build_object('curso',c.nome||' · '||c.turno,'status',a.status,
  'carga_aproveitada',case when a.status='concluida' then a.carga_aproveitada end,
  'semestre_sugerido',case when a.status='concluida' then a.semestre_sugerido end,
  'disciplinas',case when a.status='concluida' then a.disciplinas end,
  'parecer',case when a.status='concluida' then a.parecer end,
  'fluxo',case when f.oportunidade_id is not null then jsonb_build_object('status',f.status,
   'pendencias',coalesce(f.dados->'pendencias','[]'),
   'limite_documental',f.dados->>'limite_documental',
   'periodo_confirmado',case when a.status='concluida' then f.dados->'periodo_confirmado' end,
   'enquadramento_financeiro',f.dados->>'enquadramento_financeiro') end)),'[]')
 from public.aproveitamentos a join public.oportunidades o on o.id=a.oportunidade_id join public.cursos c on c.id=o.curso_id
 left join public.aproveitamento_fluxos f on f.oportunidade_id=o.id where o.pessoa_id=pessoa.id);
end $$;
commit;
