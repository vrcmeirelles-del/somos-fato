-- Portal de ingresso: camada opt-in por formulário. Formulários antigos continuam operando.
begin;

create table public.turmas_ingresso (
  id bigint generated always as identity primary key,
  ies_id bigint not null references public.ies(id),
  curso_id bigint not null references public.cursos(id),
  coorte text not null check (coorte ~ '^\d{4}\.[12]$'),
  nome text not null check (length(nome) between 2 and 80),
  vagas integer not null check (vagas between 1 and 10000),
  ocupadas integer not null default 0 check (ocupadas >= 0 and ocupadas <= vagas),
  aberta boolean not null default true,
  unique (ies_id, curso_id, coorte, nome)
);
create table public.ofertas_ingresso (
  formulario_id bigint not null references public.formularios(id),
  turma_id bigint not null references public.turmas_ingresso(id),
  primary key (formulario_id, turma_id)
);
create index ofertas_ingresso_turma on public.ofertas_ingresso(turma_id);
alter table public.oportunidades add column turma_ingresso_id bigint references public.turmas_ingresso(id);
create index oportunidades_turma_ingresso on public.oportunidades(turma_ingresso_id, etapa) where turma_ingresso_id is not null;

create table public.ingressos_exportacao (
  oportunidade_id bigint primary key references public.oportunidades(id) on delete cascade,
  ies_id bigint not null references public.ies(id),
  confirmado_em timestamptz not null,
  cancelado_em timestamptz
);
create index ingressos_exportacao_ies on public.ingressos_exportacao(ies_id, confirmado_em);
alter table public.turmas_ingresso enable row level security;
alter table public.ofertas_ingresso enable row level security;
alter table public.ingressos_exportacao enable row level security;
revoke all on public.turmas_ingresso, public.ofertas_ingresso, public.ingressos_exportacao from public, anon, authenticated;

create function public.rpc_salvar_turma_ingresso(p_ies bigint, p_curso bigint, p_coorte text, p_nome text, p_vagas int, p_id bigint default null, p_aberta boolean default true)
returns bigint language plpgsql security definer set search_path = '' as $$
declare v_id bigint;
begin
  perform privado.autorizar(p_ies, 'formulario.gerir');
  if not exists(select 1 from public.cursos where id=p_curso and ies_id=p_ies) then raise exception 'Curso indisponível' using errcode='22023'; end if;
  if p_id is null then
    insert into public.turmas_ingresso(ies_id, curso_id, coorte, nome, vagas, aberta)
    values(p_ies,p_curso,p_coorte,trim(p_nome),p_vagas,p_aberta) returning id into v_id;
  else
    update public.turmas_ingresso set vagas=p_vagas, aberta=p_aberta
      where id=p_id and ies_id=p_ies and curso_id=p_curso and coorte=p_coorte and nome=trim(p_nome) returning id into v_id;
    if not found then perform privado.erro_http(404,'P0002','Turma não encontrada'); end if;
  end if;
  perform privado.auditar(p_ies,'turma_ingresso.salvar','turma_ingresso',v_id::text,jsonb_build_object('aberta',p_aberta,'vagas',p_vagas));
  return v_id;
end $$;

create function public.rpc_vincular_oferta_ingresso(p_ies bigint, p_formulario bigint, p_turma bigint)
returns void language plpgsql security definer set search_path = '' as $$
declare f public.formularios; t public.turmas_ingresso;
begin
  perform privado.autorizar(p_ies, 'formulario.gerir');
  select * into f from public.formularios where id=p_formulario and ies_id=p_ies for update;
  select * into t from public.turmas_ingresso where id=p_turma and ies_id=p_ies;
  if f.id is null or t.id is null or f.coorte<>t.coorte or not(t.curso_id=any(f.cursos)) then
    raise exception 'Turma incompatível com a IES, os cursos ou o período deste formulário' using errcode='22023';
  end if;
  if f.campanha_id is not null and not exists(select 1 from public.campanhas where id=f.campanha_id and ies_id=p_ies and coorte=t.coorte) then
    raise exception 'Campanha incompatível com o período' using errcode='22023';
  end if;
  insert into public.ofertas_ingresso values(p_formulario,p_turma) on conflict do nothing;
  if found then perform privado.auditar(p_ies,'turma_ingresso.vincular','formulario',p_formulario::text,jsonb_build_object('turma_id',p_turma)); end if;
end $$;

create function privado.proteger_oferta_ingresso()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if exists(select 1 from public.ofertas_ingresso where formulario_id=old.id) and
     (old.coorte,old.cursos,old.forma_ingresso,old.campanha_id) is distinct from (new.coorte,new.cursos,new.forma_ingresso,new.campanha_id) then
     raise exception 'Crie outro formulário para alterar o período, os cursos, a forma ou a origem de uma oferta publicada' using errcode='22023';
  end if;
  return new;
end $$;
create trigger formulario_oferta_estavel before update of coorte,cursos,forma_ingresso,campanha_id on public.formularios
for each row execute function privado.proteger_oferta_ingresso();

alter table public.aproveitamentos add column plano_restante text check(length(plano_restante)<=4000);

create or replace function public.rpc_salvar_aproveitamento(p_op bigint, p_dados jsonb, p_concluir boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.oportunidades; a public.aproveitamentos; d jsonb := coalesce(p_dados, '{}'::jsonb); disc jsonb; x jsonb; carga int := 0; limpo jsonb := '[]'::jsonb; cg int; ca int;
begin
  o := privado.op_operacao(p_op, 'aproveitamento.analisar');
  if o.forma_ingresso not in ('transferencia','segunda_graduacao','reingresso') then
    raise exception 'Aproveitamento só para transferência, segunda graduação ou reingresso' using errcode = '22023'; end if;
  select * into a from public.aproveitamentos where oportunidade_id = o.id for update;
  if found and a.status = 'concluida' then raise exception 'Análise concluída não muda' using errcode = '22023'; end if;
  disc := coalesce(d->'disciplinas', a.disciplinas, '[]'::jsonb);
  if jsonb_typeof(disc) <> 'array' or jsonb_array_length(disc) > 80 then raise exception 'Até 80 disciplinas' using errcode = '22023'; end if;
  for x in select * from jsonb_array_elements(disc) loop
    begin cg := (x->>'carga')::int; ca := coalesce(nullif(x->>'carga_aproveitada', '')::int, 0); exception when others then raise exception 'Carga horária inválida' using errcode = '22023'; end;
    if length(coalesce(trim(x->>'nome'), '')) < 2 or cg is null or cg not between 1 and 1000 or ca not between 0 and cg then
      raise exception 'Disciplina inválida: nome, carga (1–1000 h) e carga aproveitada até a carga' using errcode = '22023'; end if;
    if coalesce(x->>'situacao', 'pendente') not in ('pendente','aproveitada','parcial','nao_aproveitada') then raise exception 'Situação inválida' using errcode = '22023'; end if;
    if x->>'situacao' = 'aproveitada' then ca := cg; elsif x->>'situacao' in ('nao_aproveitada','pendente') then ca := 0; end if;
    if x->>'situacao' in ('aproveitada','parcial') and length(coalesce(trim(x->>'equivalente'), '')) < 2 then
      raise exception 'Informe a disciplina equivalente de "%"', x->>'nome' using errcode = '22023'; end if;
    limpo := limpo || jsonb_build_array(jsonb_build_object('nome', trim(x->>'nome'), 'carga', cg, 'nota', nullif(x->>'nota', ''), 'equivalente', nullif(trim(coalesce(x->>'equivalente', '')), ''),
      'situacao', coalesce(x->>'situacao', 'pendente'), 'carga_aproveitada', ca));
    carga := carga + ca;
  end loop;
  if p_concluir then
    if o.turma_ingresso_id is not null and o.forma_ingresso='transferencia' and
       length(coalesce(nullif(trim(d->>'plano_restante'),''),a.plano_restante,''))<10 then
      raise exception 'Informe o percurso de estudos restante antes de concluir a transferência' using errcode='22023';
    end if;
    if exists (select 1 from jsonb_array_elements(limpo) z where z->>'situacao' = 'pendente') or jsonb_array_length(limpo) = 0 then
      raise exception 'Decida todas as disciplinas antes de concluir' using errcode = '22023'; end if;
    if length(coalesce(trim(d->>'parecer'), a.parecer, '')) < 10 or coalesce(nullif(d->>'semestre_sugerido', '')::int, a.semestre_sugerido) is null then
      raise exception 'Parecer e semestre sugerido obrigatórios para concluir' using errcode = '22023'; end if;
  end if;
  insert into public.aproveitamentos(ies_id, oportunidade_id, instituicao_origem, curso_origem, disciplinas, carga_aproveitada, semestre_sugerido, parecer, plano_restante, analisado_por, status, concluida_em)
  values (o.ies_id, o.id, coalesce(trim(d->>'instituicao_origem'), a.instituicao_origem), coalesce(trim(d->>'curso_origem'), a.curso_origem), limpo, carga,
          coalesce(nullif(d->>'semestre_sugerido', '')::int, a.semestre_sugerido), coalesce(nullif(trim(d->>'parecer'), ''), a.parecer), coalesce(nullif(trim(d->>'plano_restante'),''),a.plano_restante), (select auth.uid()),
          case when p_concluir then 'concluida' else 'em_analise' end, case when p_concluir then now() end)
  on conflict (oportunidade_id) do update set instituicao_origem = excluded.instituicao_origem, curso_origem = excluded.curso_origem, disciplinas = excluded.disciplinas,
    carga_aproveitada = excluded.carga_aproveitada, semestre_sugerido = excluded.semestre_sugerido, parecer = excluded.parecer, plano_restante = excluded.plano_restante, analisado_por = excluded.analisado_por,
    status = excluded.status, concluida_em = excluded.concluida_em, atualizado_em = now();
  perform privado.auditar(o.ies_id, 'aproveitamento.salvar', 'oportunidade', o.id::text, jsonb_build_object('disciplinas', jsonb_array_length(limpo), 'carga', carga, 'concluida', p_concluir));
  return jsonb_build_object('carga_aproveitada', carga, 'status', case when p_concluir then 'concluida' else 'em_analise' end);
exception when check_violation then raise exception 'Dados inválidos (instituição e curso de origem com 3+ caracteres, semestre 1–12)' using errcode = '22023';
  when not_null_violation then raise exception 'Informe instituição e curso de origem' using errcode = '22023';
end $$;
create or replace function public.rpc_aproveitamento(p_op bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.oportunidades;
begin
  perform privado.exigir_usuario();
  select * into o from public.oportunidades where id = p_op;
  if not found or not privado.ve_op(o.ies_id, o.curso_id, o.responsavel_id, array['gestor','reitoria','coordenador','comercial','secretaria','financeiro']) then
    perform privado.erro_http(404, 'P0002', 'Não encontrado'); end if;
  return jsonb_build_object('aplicavel', o.forma_ingresso in ('transferencia','segunda_graduacao','reingresso'),
    'pode_analisar', privado.ve_op(o.ies_id, o.curso_id, o.responsavel_id, (select papeis from public.matriz_permissoes where operacao = 'aproveitamento.analisar')),
    'analise', (select jsonb_build_object('instituicao_origem', a.instituicao_origem, 'curso_origem', a.curso_origem, 'disciplinas', a.disciplinas, 'status', a.status,
        'carga_aproveitada', a.carga_aproveitada, 'semestre_sugerido', a.semestre_sugerido, 'parecer', a.parecer, 'plano_restante', a.plano_restante, 'analisado_por', privado.nome_usuario(a.analisado_por),
        'concluida_em', a.concluida_em) from public.aproveitamentos a where a.oportunidade_id = o.id));
end $$;
create or replace function public.rpc_publico_portal_aproveitamento(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare p public.pessoas;
begin
  p := privado.portal_pessoa(p_token);
  return (select coalesce(jsonb_agg(jsonb_build_object('oportunidade_id',o.id,'curso', c.nome || ' · ' || c.turno, 'status', a.status,
      'carga_aproveitada', case when a.status = 'concluida' then a.carga_aproveitada end, 'semestre_sugerido', case when a.status = 'concluida' then a.semestre_sugerido end,
      'disciplinas', case when a.status = 'concluida' then a.disciplinas end, 'parecer', case when a.status = 'concluida' then a.parecer end, 'plano_restante', case when a.status='concluida' then a.plano_restante end)), '[]'::jsonb)
    from public.aproveitamentos a join public.oportunidades o on o.id = a.oportunidade_id join public.cursos c on c.id = o.curso_id where o.pessoa_id = p.id);
end $$;

create function privado.registrar_ingresso_turma()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op='DELETE' then
    if old.turma_ingresso_id is not null and old.etapa='confirmado' then
      update public.turmas_ingresso set ocupadas=ocupadas-1 where id=old.turma_ingresso_id;
    end if;
    return old;
  end if;
  if new.turma_ingresso_id is null or new.etapa=old.etapa then return new; end if;
  if new.etapa='confirmado' then
    if new.forma_ingresso='transferencia' and not exists(
      select 1 from public.aproveitamentos a where a.oportunidade_id=new.id and a.ies_id=new.ies_id
      and a.status='concluida' and length(a.plano_restante)>=10
    ) then raise exception 'Conclua o parecer e o percurso de transferência antes de confirmar' using errcode='22023'; end if;
    if not exists (
      select 1 from jsonb_array_elements(privado.checklist(new.id)) c where (c->>'obrigatorio')::boolean
    ) then raise exception 'Configure o checklist obrigatório para esta forma de ingresso' using errcode='22023'; end if;
    if exists(select 1 from jsonb_array_elements(privado.checklist(new.id)) c
      where (c->>'obrigatorio')::boolean and (c->'documento'->>'status') is distinct from 'aprovado') then
      raise exception 'Ainda há documentos obrigatórios não aprovados' using errcode='22023';
    end if;
    update public.turmas_ingresso set ocupadas=ocupadas+1
      where id=new.turma_ingresso_id and ies_id=new.ies_id and curso_id=new.curso_id and coorte=new.coorte and ocupadas<vagas;
    if not found then raise exception 'Não há vagas nessa turma' using errcode='22023'; end if;
    insert into public.ingressos_exportacao(oportunidade_id,ies_id,confirmado_em)
      values(new.id,new.ies_id,coalesce(new.confirmada_em,now()))
      on conflict(oportunidade_id) do update set confirmado_em=excluded.confirmado_em,cancelado_em=null;
  elsif old.etapa='confirmado' then
    update public.turmas_ingresso set ocupadas=ocupadas-1 where id=old.turma_ingresso_id;
    update public.ingressos_exportacao set cancelado_em=now() where oportunidade_id=new.id;
  end if;
  return new;
end $$;
create trigger turma_ingresso_etapa after update of etapa or delete on public.oportunidades
for each row execute function privado.registrar_ingresso_turma();

create function public.rpc_turmas_ingresso(p_ies bigint, p_coorte text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform privado.autorizar(p_ies,'formulario.gerir');
  return coalesce((select jsonb_agg(jsonb_build_object(
    'id',t.id,'curso_id',t.curso_id,'curso',c.nome,'turno',c.turno,'modalidade',c.modalidade,'campus',cp.nome,
    'nome',t.nome,'coorte',t.coorte,'vagas',t.vagas,'ocupadas',t.ocupadas,'aberta',t.aberta,
    'formularios',coalesce((select jsonb_agg(f.id order by f.id) from public.ofertas_ingresso a join public.formularios f on f.id=a.formulario_id where a.turma_id=t.id),'[]'::jsonb),
    'etapas',coalesce((select jsonb_object_agg(g.etapa,g.n) from (select etapa,count(*) n from public.oportunidades o where o.turma_ingresso_id=t.id group by etapa) g),'{}'::jsonb),
    'campanhas',coalesce((select jsonb_agg(jsonb_build_object('id',g.campanha_id,'nome', g.nome, 'confirmados',g.n) order by g.nome)
       from (select o.campanha_id, coalesce(k.nome,'Sem campanha') nome,count(*) n from public.oportunidades o left join public.campanhas k on k.id=o.campanha_id
       where o.turma_ingresso_id=t.id and o.etapa='confirmado' group by 1,2) g),'[]'::jsonb))
    order by c.nome,t.nome) from public.turmas_ingresso t join public.cursos c on c.id=t.curso_id
    join public.campus cp on cp.id=c.campus_id where t.ies_id=p_ies and t.coorte=p_coorte),'[]'::jsonb);
end $$;

create function public.rpc_exportar_ingressos_turmas(p_ies bigint, p_coorte text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare dados jsonb;
begin
  perform privado.autorizar(p_ies,'formulario.gerir');
  select coalesce(jsonb_agg(jsonb_build_object('chave','m360:'||o.id,'turma_id',t.id,'curso_id',t.curso_id,'periodo',t.coorte,
    'confirmado_em',e.confirmado_em,'cancelado_em',e.cancelado_em) order by o.id),'[]'::jsonb) into dados
    from public.ingressos_exportacao e join public.oportunidades o on o.id=e.oportunidade_id and o.ies_id=e.ies_id
    join public.turmas_ingresso t on t.id=o.turma_ingresso_id where e.ies_id=p_ies and t.coorte=p_coorte;
  perform privado.auditar(p_ies,'turma_ingresso.exportar','ies',p_ies::text,jsonb_build_object('coorte',p_coorte,'total',jsonb_array_length(dados)));
  return dados;
end $$;

create or replace function public.rpc_publico_formulario(p_slug text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare f public.formularios;
begin
  select * into f from public.formularios where slug = lower(p_slug) and ativo;
  if not found or not exists (select 1 from public.ies where id = f.ies_id and status = 'ativa') then perform privado.erro_http(404, 'P0002', 'Formulário não encontrado'); end if;
  return jsonb_build_object('titulo', f.titulo, 'descricao', f.descricao, 'instituicao', (select nome from public.ies where id = f.ies_id),
    'coorte',f.coorte,'forma_ingresso',f.forma_ingresso,
    'ofertas',case when exists(select 1 from public.ofertas_ingresso where formulario_id=f.id) then
      (select coalesce(jsonb_agg(jsonb_build_object('id',t.id,'curso_id',c.id,'curso',c.nome,'turno',c.turno,
          'modalidade',c.modalidade,'campus',cp.nome,'turma',t.nome,'restantes',t.vagas-t.ocupadas) order by c.nome,t.nome),'[]'::jsonb)
       from public.ofertas_ingresso x join public.turmas_ingresso t on t.id=x.turma_id
       join public.cursos c on c.id=t.curso_id join public.campus cp on cp.id=c.campus_id
       where x.formulario_id=f.id and t.ies_id=f.ies_id and t.aberta and t.ocupadas<t.vagas) end,
    'pede_telefone', f.pede_telefone, 'texto_consentimento', f.texto_consentimento, 'versao_consentimento', f.versao_consentimento,
    'cursos', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'nome', c.nome, 'turno', c.turno, 'modalidade', c.modalidade, 'campus', cp.nome) order by c.nome, c.turno), '[]'::jsonb)
               from public.cursos c join public.campus cp on cp.id = c.campus_id where c.id = any (f.cursos) and c.ies_id = f.ies_id));
end $$;

create or replace function public.rpc_publico_inscrever(p_slug text, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_turma bigint; f public.formularios; v_origem text := privado.origem_hash(); v_email text := nullif(lower(trim(p_dados->>'email')), '');
  v_tel text := nullif(regexp_replace(coalesce(p_dados->>'telefone', ''), '\D', '', 'g'), ''); v_curso bigint := nullif(p_dados->>'curso_id', '')::bigint;
  v_nome text := trim(coalesce(p_dados->>'nome', '')); v_pessoa public.pessoas; v_op public.oportunidades; v_resp uuid; v_canal text; v_sla int;
  v_ehash text; v_token text; neutra constant jsonb := jsonb_build_object('status', 'recebida', 'mensagem', 'Inscrição recebida. A equipe da instituição entrará em contato.');
begin
  select * into f from public.formularios where slug = lower(p_slug) and ativo;
  if not found or not exists (select 1 from public.ies where id = f.ies_id and status = 'ativa') then perform privado.erro_http(404, 'P0002', 'Formulário não encontrado'); end if;
  v_ehash := case when v_email is null then null else encode(sha256(convert_to(v_email, 'UTF8')), 'hex') end;
  -- campo-isca preenchido: robô. Resposta neutra, nada é criado.
  if coalesce(p_dados->>'site', '') <> '' then
    insert into public.inscricoes_publicas(formulario_id, ies_id, origem_hash, resultado) values (f.id, f.ies_id, v_origem, 'isca');
    return neutra;
  end if;
  if coalesce((p_dados->>'tempo_ms')::bigint, 0) < 3000 then
    insert into public.inscricoes_publicas(formulario_id, ies_id, origem_hash, resultado) values (f.id, f.ies_id, v_origem, 'rapida');
    raise exception 'Preenchimento muito rápido. Revise os dados e envie novamente.' using errcode = '22023';
  end if;
  if (select count(*) from public.inscricoes_publicas where origem_hash = v_origem and criado_em > now() - interval '10 minutes') >= 5
     or (select count(*) from public.inscricoes_publicas where formulario_id = f.id and criado_em > now() - interval '1 hour') >= 300
     or (v_ehash is not null and (select count(*) from public.inscricoes_publicas where email_hash = v_ehash and criado_em > now() - interval '1 day') >= 3) then
    insert into public.inscricoes_publicas(formulario_id, ies_id, origem_hash, email_hash, resultado) values (f.id, f.ies_id, v_origem, v_ehash, 'limite');
    perform privado.erro_http(429, '54000', 'Muitas tentativas. Aguarde alguns minutos.');
  end if;
  if coalesce((p_dados->>'aceite')::boolean, false) is not true or coalesce((p_dados->>'versao_consentimento')::int, -1) <> f.versao_consentimento then
    raise exception 'É preciso aceitar o termo de consentimento vigente' using errcode = '22023';
  end if;
  if length(v_nome) not between 3 and 120 then raise exception 'Informe seu nome completo' using errcode = '22023'; end if;
  if v_email is null or v_email !~ '^[^\s@]+@[^\s@]+\.[^\s@]+$' then raise exception 'Informe um e-mail válido' using errcode = '22023'; end if;
  if v_tel is not null and length(v_tel) not between 10 and 13 then raise exception 'Telefone inválido' using errcode = '22023'; end if;
  if v_curso is null or not (v_curso = any (f.cursos)) then raise exception 'Escolha um dos cursos do formulário' using errcode = '22023'; end if;

  if exists(select 1 from public.ofertas_ingresso where formulario_id=f.id) then
    select t.id into v_turma from public.ofertas_ingresso x join public.turmas_ingresso t on t.id=x.turma_id
      where x.formulario_id=f.id and t.id::text=p_dados->>'turma_id' and t.ies_id=f.ies_id and t.coorte=f.coorte
        and t.curso_id=v_curso and t.aberta and t.ocupadas<t.vagas;
    if not found then raise exception 'Escolha uma turma com vagas neste formulário' using errcode='22023'; end if;
  end if;

  select * into v_pessoa from public.pessoas where ies_id = f.ies_id and ((email is not null and email = v_email) or (v_tel is not null and telefone = v_tel)) limit 1 for update;
  if found then
    -- Pessoa já cadastrada: registra novo consentimento só se ela não tiver opt-out; não emite link (evita acesso por terceiros).
    update public.pessoas set consentimento_versao = f.versao_consentimento, consentimento_em = now(), consentimento_hash = encode(sha256(convert_to(f.texto_consentimento, 'UTF8')), 'hex')
     where id = v_pessoa.id and anonimizada_em is null;
    select * into v_op from public.oportunidades where pessoa_id = v_pessoa.id and curso_id = v_curso and coorte = f.coorte;
    if found then
      insert into public.inscricoes_publicas(formulario_id, ies_id, origem_hash, email_hash, resultado, oportunidade_id) values (f.id, f.ies_id, v_origem, v_ehash, 'duplicada', v_op.id);
      perform privado.inscrever_em_evento(f.evento_id, v_pessoa.id, v_op.id);
      return neutra;
    end if;
  else
    insert into public.pessoas(ies_id, nome, email, telefone, base_legal, origem, consentimento_versao, consentimento_em, consentimento_hash)
    values (f.ies_id, v_nome, v_email, v_tel, 'consentimento', 'formulário: ' || f.titulo, f.versao_consentimento, now(),
            encode(sha256(convert_to(f.texto_consentimento, 'UTF8')), 'hex')) returning * into v_pessoa;
    v_token := privado.emitir_acesso(v_pessoa.id, null);
  end if;
  v_resp := privado.distribuir(f.ies_id, v_curso);
  insert into public.oportunidades(ies_id, curso_id, pessoa_id, forma_ingresso, coorte, responsavel_id, campanha_id, turma_ingresso_id)
  values (f.ies_id, v_curso, v_pessoa.id, f.forma_ingresso, f.coorte, v_resp, f.campanha_id, v_turma) returning * into v_op;
  v_canal := case when not v_pessoa.optout_whatsapp and v_pessoa.telefone is not null then 'whatsapp'
                  when not v_pessoa.optout_email and v_pessoa.email is not null then 'email'
                  when not v_pessoa.optout_telefone and v_pessoa.telefone is not null then 'telefone' end;
  if v_canal is not null then
    select sla_horas into v_sla from public.ies where id = f.ies_id;
    insert into public.tarefas(ies_id, oportunidade_id, tipo, canal, responsavel_id, vence_em) values (f.ies_id, v_op.id, 'primeiro_contato', v_canal, v_resp, now() + make_interval(hours => v_sla));
  end if;
  perform privado.auditar(f.ies_id, 'oportunidade.criar', 'oportunidade', v_op.id::text,
    jsonb_build_object('curso_id', v_curso, 'forma_ingresso', f.forma_ingresso, 'coorte', f.coorte, 'origem', 'formulário público', 'formulario_id', f.id,
                       'campanha_id', f.campanha_id, 'turma_id', v_turma, 'consentimento_versao', f.versao_consentimento, 'responsavel_id', v_resp));
  insert into public.inscricoes_publicas(formulario_id, ies_id, origem_hash, email_hash, resultado, oportunidade_id) values (f.id, f.ies_id, v_origem, v_ehash, 'criada', v_op.id);
  perform privado.inscrever_em_evento(f.evento_id, v_pessoa.id, v_op.id);
  return neutra || case when v_token is not null then jsonb_build_object('portal', v_token) else '{}'::jsonb end;
end $$;

create or replace function public.rpc_publico_portal(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare p public.pessoas;
begin
  p := privado.portal_pessoa(p_token);
  return jsonb_build_object('nome', p.nome, 'email', p.email, 'telefone', p.telefone, 'instituicao', (select nome from public.ies where id = p.ies_id),
    'optout', jsonb_build_object('email', p.optout_email, 'whatsapp', p.optout_whatsapp, 'telefone', p.optout_telefone),
    'consentimento', jsonb_build_object('versao', p.consentimento_versao, 'em', p.consentimento_em, 'base_legal', p.base_legal),
    'inscricoes', (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'curso', c.nome, 'turno', c.turno, 'modalidade', c.modalidade, 'coorte', o.coorte,
        'forma_ingresso',o.forma_ingresso,'turma',(select nome from public.turmas_ingresso t where t.id=o.turma_ingresso_id),
        'situacao', privado.etapa_candidato(o.etapa), 'etapa', o.etapa,
        'validacoes', case when o.etapa in ('matricula_comercial','confirmado') then jsonb_build_object('documental', o.val_documental, 'financeira', o.val_financeira, 'academica', o.val_academica) end,
        'proposta', (select jsonb_build_object('valor_final_centavos', x.valor_final_centavos, 'validade', x.validade, 'status', x.status)
                       from public.propostas x where x.oportunidade_id = o.id and x.status in ('aprovada','aceita') order by x.id desc limit 1))
        order by o.criado_em desc), '[]'::jsonb)
      from public.oportunidades o join public.cursos c on c.id = o.curso_id where o.pessoa_id = p.id),
    'solicitacoes', (select coalesce(jsonb_agg(jsonb_build_object('tipo', s.tipo, 'status', s.status, 'resposta', s.resposta, 'criado_em', s.criado_em) order by s.criado_em desc), '[]'::jsonb)
      from public.solicitacoes_titular s where s.pessoa_id = p.id));
end $$;

create or replace function public.rpc_listar_oportunidades(p_ies bigint, p_etapa text default null, p_coorte text default null,
  p_pagina int default 1, p_por_pagina int default 25, p_curso bigint default null,
  p_busca text default null, p_forma text default null, p_somente_meus boolean default false, p_sla_atrasado boolean default false)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare total bigint; itens jsonb; v_busca text := nullif(trim(coalesce(p_busca, '')), '');
begin
  perform privado.exigir_usuario();
  if not privado.ve_ies(p_ies) then perform privado.erro_http(404, 'P0002', 'Não encontrado'); end if;
  if p_por_pagina not between 1 and 100 or p_pagina < 1 then raise exception 'Paginação inválida' using errcode = '22023'; end if;
  if v_busca is not null and length(v_busca) > 80 then raise exception 'Busca muito longa' using errcode = '22023'; end if;
  with base as (
    select o.*, c.nome as curso, c.turno, p.nome, p.email, p.telefone, p.origem, r.nome as responsavel,
           privado.tem_acesso(o.ies_id, o.curso_id, array['gestor','comercial','secretaria','financeiro']) as pleno,
           (select min(t.vence_em) from public.tarefas t where t.oportunidade_id = o.id and t.status = 'aberta') as proxima_tarefa
      from public.oportunidades o join public.cursos c on c.id = o.curso_id join public.pessoas p on p.id = o.pessoa_id
      left join public.usuarios r on r.id = o.responsavel_id
     where o.ies_id = p_ies
       and privado.ve_op(o.ies_id, o.curso_id, o.responsavel_id, array['gestor','reitoria','coordenador','comercial','secretaria','financeiro'])
       and (p_etapa is null or o.etapa = p_etapa) and (p_coorte is null or o.coorte = p_coorte) and (p_curso is null or o.curso_id = p_curso)
       and (p_forma is null or o.forma_ingresso = p_forma)
       and (not p_somente_meus or o.responsavel_id = (select auth.uid()))
  ), filtrada as (
    select * from base b
     where (v_busca is null
            or privado.normalizar_nome(b.nome) like '%' || privado.normalizar_nome(v_busca) || '%'
            -- contato só é pesquisável por quem pode vê-lo (minimização)
            or (b.pleno and (b.email ilike '%' || v_busca || '%' or b.telefone like '%' || regexp_replace(v_busca, '\D', '', 'g') || '%')
                and length(regexp_replace(v_busca, '\s', '', 'g')) >= 4))
       and (not p_sla_atrasado or b.proxima_tarefa < now())
  )
  select (select count(*) from filtrada),
         coalesce(jsonb_agg(jsonb_build_object(
           'id', f.id, 'etapa', f.etapa, 'versao', f.versao, 'coorte', f.coorte, 'curso_id', f.curso_id, 'curso', f.curso, 'turno', f.turno,
           'forma_ingresso', f.forma_ingresso, 'turma', (select t.nome from public.turmas_ingresso t where t.id=f.turma_ingresso_id and t.ies_id=f.ies_id), 'responsavel', f.responsavel, 'nome', f.nome, 'origem', f.origem,
           'val_documental', f.val_documental, 'val_financeira', f.val_financeira, 'val_academica', f.val_academica,
           'email', case when f.pleno then f.email else privado.mascarar_email(f.email) end,
           'telefone', case when f.pleno then f.telefone else privado.mascarar_tel(f.telefone) end,
           'dados_mascarados', not f.pleno,
           'ultima_interacao_em', f.ultima_interacao_em, 'proxima_tarefa_em', f.proxima_tarefa,
           'sla_atrasado', coalesce(f.proxima_tarefa < now(), false),
           'score', (privado.score_oportunidade(f.id))->'score') order by f.atualizado_em desc, f.id desc), '[]'::jsonb)
    into total, itens
    from (select * from filtrada order by atualizado_em desc, id desc limit p_por_pagina offset (p_pagina - 1) * p_por_pagina) f;
  return jsonb_build_object('itens', itens, 'total', total, 'pagina', p_pagina, 'por_pagina', p_por_pagina);
end $$;
create or replace function public.rpc_detalhe(p_op bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare o public.oportunidades; p public.pessoas; c public.cursos; pleno boolean; comercial boolean;
  t constant jsonb := '{"novo":["contato","perdido"],"contato":["inscrito","perdido"],"inscrito":["pre_matricula","perdido"],"pre_matricula":["matricula_comercial","perdido"],"perdido":["contato"]}';
begin
  perform privado.exigir_usuario();
  select * into o from public.oportunidades where id = p_op;
  if not found or not privado.ve_op(o.ies_id, o.curso_id, o.responsavel_id, array['gestor','reitoria','coordenador','comercial','secretaria','financeiro']) then
    perform privado.erro_http(404, 'P0002', 'Não encontrado');
  end if;
  select * into p from public.pessoas where id = o.pessoa_id;
  select * into c from public.cursos where id = o.curso_id;
  pleno := privado.tem_acesso(o.ies_id, o.curso_id, array['gestor','comercial','secretaria','financeiro']);
  comercial := privado.tem_acesso(o.ies_id, o.curso_id, array['gestor','comercial']);
  return jsonb_build_object(
    'oportunidade', to_jsonb(o) || jsonb_build_object('responsavel', privado.nome_usuario(o.responsavel_id), 'turma', (select t.nome from public.turmas_ingresso t where t.id=o.turma_ingresso_id and t.ies_id=o.ies_id)),
    'curso', jsonb_build_object('id', c.id, 'nome', c.nome, 'turno', c.turno, 'modalidade', c.modalidade,
                                'mensalidade_centavos', c.mensalidade_centavos, 'desconto_max_pct', c.desconto_max_pct),
    'pessoa', jsonb_build_object('id', p.id, 'nome', p.nome,
       'email', case when pleno then p.email else privado.mascarar_email(p.email) end,
       'telefone', case when pleno then p.telefone else privado.mascarar_tel(p.telefone) end,
       'dados_mascarados', not pleno, 'base_legal', p.base_legal, 'origem', p.origem,
       'optout', jsonb_build_object('email', p.optout_email, 'whatsapp', p.optout_whatsapp, 'telefone', p.optout_telefone),
       'anonimizada', p.anonimizada_em is not null),
    'transicoes', coalesce(t->o.etapa, '[]'::jsonb),
    'score', case when comercial then privado.score_oportunidade(o.id) end,
    'validacoes', (select coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'dimensao', v.dimensao, 'resultado', v.resultado,
                     'evidencia', v.evidencia, 'em', v.em, 'por', privado.nome_usuario(v.usuario_id)) order by v.id), '[]'::jsonb)
                   from public.validacoes v where v.oportunidade_id = o.id),
    'propostas', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'desconto_pct', x.desconto_pct, 'mensalidade_centavos', x.mensalidade_centavos,
                     'valor_final_centavos', x.valor_final_centavos, 'validade', x.validade, 'status', x.status, 'criado_em', x.criado_em,
                     'criado_por', privado.nome_usuario(x.criado_por)) order by x.id desc), '[]'::jsonb)
                  from public.propostas x where x.oportunidade_id = o.id and comercial),
    'tarefas', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'tipo', x.tipo, 'canal', x.canal, 'status', x.status,
                     'vence_em', x.vence_em, 'resultado', x.resultado, 'descricao', x.descricao, 'atrasada', x.status = 'aberta' and x.vence_em < now()) order by x.id desc), '[]'::jsonb)
                from public.tarefas x where x.oportunidade_id = o.id),
    'interacoes', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'tipo', i.tipo, 'resumo', i.resumo, 'em', i.em,
                     'por', privado.nome_usuario(i.usuario_id)) order by i.em desc), '[]'::jsonb)
                   from public.interacoes i where i.oportunidade_id = o.id and pleno),
    'objecoes', (select coalesce(jsonb_agg(jsonb_build_object('id', j.id, 'categoria', j.categoria, 'descricao', j.descricao, 'tratamento', j.tratamento,
                     'status', j.status, 'em', j.em, 'por', privado.nome_usuario(j.registrado_por)) order by j.em desc), '[]'::jsonb)
                 from public.objecoes j where j.oportunidade_id = o.id),
    -- Possível duplicidade: mesmo nome normalizado na IES, outra pessoa. Só sinaliza; a decisão é humana.
    'possiveis_duplicidades', case when pleno then (select coalesce(jsonb_agg(jsonb_build_object('pessoa_id', q.id,
                     'email', privado.mascarar_email(q.email), 'telefone', privado.mascarar_tel(q.telefone),
                     'oportunidades', (select count(*) from public.oportunidades x where x.pessoa_id = q.id))), '[]'::jsonb)
                 from public.pessoas q where q.ies_id = o.ies_id and q.id <> p.id and q.anonimizada_em is null
                   and privado.normalizar_nome(q.nome) = privado.normalizar_nome(p.nome)) else '[]'::jsonb end,
    'historico', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'acao', a.acao, 'dados', a.dados, 'em', a.em,
                     'por', privado.nome_usuario(a.usuario_id)) order by a.id), '[]'::jsonb)
                  from public.auditoria a where a.entidade = 'oportunidade' and a.entidade_id = o.id::text));
end $$;

alter table public.ies add column slug_ingresso text unique check (slug_ingresso ~ '^[a-z0-9][a-z0-9-]{3,60}$');

create function public.rpc_config_vitrine_ingresso(p_ies bigint, p_atualizar boolean default false, p_slug text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v text;
begin
  perform privado.autorizar(p_ies,'formulario.gerir');
  if p_atualizar then
    v := nullif(lower(trim(p_slug)),'');
    update public.ies set slug_ingresso=v where id=p_ies;
    perform privado.auditar(p_ies,'turma_ingresso.vitrine','ies',p_ies::text,jsonb_build_object('publicada',v is not null));
  else
    select slug_ingresso into v from public.ies where id=p_ies;
  end if;
  return jsonb_build_object('slug',v);
end $$;

create function public.rpc_publico_vitrine_ingresso(p_slug text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare inst public.ies;
begin
  select * into inst from public.ies where slug_ingresso=lower(p_slug) and status='ativa';
  if not found then perform privado.erro_http(404,'P0002','Portal de ingresso não encontrado'); end if;
  return jsonb_build_object('instituicao',inst.nome,'ofertas',coalesce((
    select jsonb_agg(jsonb_build_object('id',z.id,'curso',z.curso,'turno',z.turno,'modalidade',z.modalidade,'campus',z.campus,'turma',z.turma,
         'restantes',z.restantes,'coorte',z.coorte,'forma_ingresso',z.forma_ingresso,'formulario',z.slug)
         order by z.curso,z.coorte,z.turma,z.forma_ingresso)
    from (
      select distinct on (t.id,f.forma_ingresso) t.id,c.nome curso,c.turno,c.modalidade,cp.nome campus,t.nome turma,
             t.vagas-t.ocupadas restantes,t.coorte,f.forma_ingresso,f.slug
      from public.turmas_ingresso t join public.ofertas_ingresso x on x.turma_id=t.id
      join public.formularios f on f.id=x.formulario_id and f.ies_id=t.ies_id and f.campanha_id is null and f.ativo
      join public.cursos c on c.id=t.curso_id join public.campus cp on cp.id=c.campus_id
      where t.ies_id=inst.id and t.aberta and t.ocupadas<t.vagas order by t.id,f.forma_ingresso,f.id desc
    ) z
  ),'[]'::jsonb));
end $$;
revoke execute on function public.rpc_config_vitrine_ingresso(bigint,boolean,text),public.rpc_publico_vitrine_ingresso(text) from public, anon, authenticated;
grant execute on function public.rpc_config_vitrine_ingresso(bigint,boolean,text) to authenticated;
grant execute on function public.rpc_publico_vitrine_ingresso(text) to anon, authenticated;

revoke execute on function privado.proteger_oferta_ingresso(), privado.registrar_ingresso_turma() from public, anon, authenticated;
revoke execute on function public.rpc_salvar_turma_ingresso(bigint,bigint,text,text,int,bigint,boolean),
 public.rpc_vincular_oferta_ingresso(bigint,bigint,bigint), public.rpc_turmas_ingresso(bigint,text),
 public.rpc_exportar_ingressos_turmas(bigint,text) from public, anon, authenticated;
grant execute on function public.rpc_salvar_turma_ingresso(bigint,bigint,text,text,int,bigint,boolean),
 public.rpc_vincular_oferta_ingresso(bigint,bigint,bigint), public.rpc_turmas_ingresso(bigint,text),
 public.rpc_exportar_ingressos_turmas(bigint,text) to authenticated;
commit;
