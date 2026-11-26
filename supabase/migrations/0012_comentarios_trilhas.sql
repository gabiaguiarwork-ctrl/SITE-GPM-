-- =====================================================================
-- Área do Aluno · Academia de Virtudes
-- 0012 · Trilha obrigatória, página completa da trilha e conversa nas aulas
--
-- Rodar no SQL Editor DEPOIS da 0011. Idempotente (pode rodar de novo).
--
-- Parte A · Toda aula publicada (ou agendada) precisa de trilha
--   - Antes da regra, despublica as aulas publicadas sem trilha, registra cada uma
--     na auditoria ("despublicar_aula_sem_trilha") e mostra a lista no fim.
--   - Rascunho pode ficar sem trilha.
--   - Não dá para excluir uma trilha que tenha aula publicada (mova as aulas antes).
--
-- Parte B · Página completa da trilha
--   - Introdução (markdown simples), vídeo de introdução (YouTube, só o ID),
--     capa vertical (2:3) e "Documentos principais" (vários PDFs no bucket privado
--     "materiais", com nome, descrição, tamanho e ordem).
--
-- Parte C · Conversa da aula (comentários)
--   - Tabelas public.comentarios e public.comentario_denuncias, RLS em tudo.
--   - O aluno NÃO lê nem grava as tabelas direto: só pelas funções abaixo, que
--     devolvem apenas o nome de exibição ("Gabriela A."), gravado pelo servidor.
--   - Limite: 5 comentários a cada 10 minutos por pessoa (admin fica de fora).
--   - Moderação (ocultar, mostrar, fixar, excluir) só para admin com MFA, auditada.
--   - LGPD: ao excluir a conta, os comentários da pessoa são apagados (os que têm
--     respostas viram "Comentário removido" sem texto nem autor).
-- =====================================================================

-- =====================================================================
-- Parte A · Trilha obrigatória
-- =====================================================================

-- 1) Aulas publicadas (ou agendadas) sem trilha voltam a rascunho, com auditoria.
do $$
declare
  r record;
begin
  for r in select id, titulo from public.conteudos where publicado and modulo_id is null order by ordem loop
    update public.conteudos set publicado = false where id = r.id;
    insert into public.auditoria (quem, acao, alvo, detalhes)
    values (null, 'despublicar_aula_sem_trilha', r.id::text,
            jsonb_build_object('titulo', r.titulo, 'motivo', 'migration 0012: aula publicada precisa de trilha'));
    raise notice 'Aula despublicada por não ter trilha: % (%)', r.titulo, r.id;
  end loop;
end $$;

-- 2) A regra: publicada (inclusive agendada) só com trilha.
alter table public.conteudos drop constraint if exists conteudos_publicada_com_trilha;
alter table public.conteudos add constraint conteudos_publicada_com_trilha
  check (not publicado or modulo_id is not null);
comment on constraint conteudos_publicada_com_trilha on public.conteudos is
  'Aula publicada ou agendada precisa de trilha; rascunho pode ficar sem.';

-- 3) Excluir trilha com aula publicada: recusado com mensagem clara.
--    (Rascunhos da trilha ficam sem trilha, como antes.)
create or replace function privado.impedir_excluir_trilha_com_aulas()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if exists (select 1 from public.conteudos c where c.modulo_id = old.id and c.publicado) then
    raise exception 'trilha_com_aulas_publicadas'
      using hint = 'Mova as aulas publicadas para outra trilha antes de excluir esta.';
  end if;
  return old;
end;
$$;
drop trigger if exists modulos_impedir_exclusao on public.modulos;
create trigger modulos_impedir_exclusao before delete on public.modulos
  for each row execute function privado.impedir_excluir_trilha_com_aulas();

-- =====================================================================
-- Parte B · Página completa da trilha
-- =====================================================================
alter table public.modulos add column if not exists introducao          text;
alter table public.modulos add column if not exists video_id            text;
alter table public.modulos add column if not exists capa_vertical_path  text;

alter table public.modulos drop constraint if exists modulos_introducao_check;
alter table public.modulos add constraint modulos_introducao_check
  check (introducao is null or char_length(introducao) <= 12000);
alter table public.modulos drop constraint if exists modulos_video_id_check;
alter table public.modulos add constraint modulos_video_id_check
  check (video_id is null or video_id ~ '^[A-Za-z0-9_-]{11}$');
alter table public.modulos drop constraint if exists modulos_capa_vertical_check;
alter table public.modulos add constraint modulos_capa_vertical_check
  check (capa_vertical_path is null or capa_vertical_path ~ '^[a-z0-9][a-z0-9/_.-]{0,200}\.(jpg|jpeg|png|webp)$');

comment on table public.modulos is 'Trilhas: toda aula publicada pertence a uma. publicado/liberado_em da trilha não são mais usados.';
comment on column public.modulos.introducao is 'Introdução da trilha em markdown simples (renderizado sem HTML).';
comment on column public.modulos.video_id is 'Vídeo de introdução da trilha (ID do YouTube, 11 caracteres).';
comment on column public.modulos.capa_vertical_path is 'Capa vertical (2:3) no bucket público "capas", usada na fileira de trilhas do celular.';
comment on column public.conteudos.destaque is 'Selo "Em destaque" no cartão da aula.';

create table if not exists public.trilha_documentos (
  id           uuid primary key default gen_random_uuid(),
  modulo_id    uuid not null references public.modulos (id) on delete cascade,
  nome         text not null check (char_length(nome) between 1 and 160),
  descricao    text check (descricao is null or char_length(descricao) <= 600),
  arquivo_path text not null check (arquivo_path ~ '^[a-z0-9][a-z0-9/_.-]{0,200}\.pdf$'),
  tamanho      bigint check (tamanho is null or tamanho between 0 and 52428800),
  ordem        integer not null default 0,
  criado_em    timestamptz not null default now()
);
comment on table public.trilha_documentos is 'Documentos principais (PDFs) de uma trilha, no bucket privado "materiais".';
create index if not exists trilha_documentos_modulo_idx on public.trilha_documentos (modulo_id, ordem);
alter table public.trilha_documentos enable row level security;

-- O PDF do bucket "materiais" pode ser lido: aula visível, PDF de apoio dela
-- ou documento principal de uma trilha visível. (Substitui a da 0007.)
create or replace function privado.material_visivel(caminho text)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select (select privado.pode_ver_conteudo()) and (
    exists (
      select 1 from public.conteudos c
       where c.arquivo_path = caminho
         and c.publicado and (c.liberado_em is null or c.liberado_em <= now())
    )
    or exists (
      select 1 from public.anexos a
        join public.conteudos c on c.id = a.conteudo_id
       where a.arquivo_path = caminho
         and c.publicado and (c.liberado_em is null or c.liberado_em <= now())
    )
    or exists (
      select 1 from public.trilha_documentos d
       where d.arquivo_path = caminho
         and privado.trilha_visivel(d.modulo_id)
    )
  );
$$;

create or replace function privado.auditar_documento_trilha()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    insert into public.auditoria (quem, acao, alvo, detalhes)
    values (privado.ator(), 'anexar_documento_trilha', new.modulo_id::text, jsonb_build_object('titulo', new.nome));
    return new;
  else
    insert into public.auditoria (quem, acao, alvo, detalhes)
    values (privado.ator(), 'remover_documento_trilha', old.modulo_id::text, jsonb_build_object('titulo', old.nome));
    return old;
  end if;
end;
$$;
drop trigger if exists trilha_documentos_auditar on public.trilha_documentos;
create trigger trilha_documentos_auditar after insert or delete on public.trilha_documentos
  for each row execute function privado.auditar_documento_trilha();

revoke all on table public.trilha_documentos from public, anon, authenticated;
grant select, insert, update, delete on table public.trilha_documentos to authenticated; -- escrita: só admin, pela RLS
grant all on table public.trilha_documentos to service_role;

drop policy if exists trilha_documentos_select on public.trilha_documentos;
create policy trilha_documentos_select on public.trilha_documentos for select to authenticated
  using ((select privado.is_admin()) or privado.trilha_visivel(modulo_id));
drop policy if exists trilha_documentos_insert on public.trilha_documentos;
create policy trilha_documentos_insert on public.trilha_documentos for insert to authenticated
  with check ((select privado.is_admin()));
drop policy if exists trilha_documentos_update on public.trilha_documentos;
create policy trilha_documentos_update on public.trilha_documentos for update to authenticated
  using ((select privado.is_admin())) with check ((select privado.is_admin()));
drop policy if exists trilha_documentos_delete on public.trilha_documentos;
create policy trilha_documentos_delete on public.trilha_documentos for delete to authenticated
  using ((select privado.is_admin()));

-- =====================================================================
-- Parte C · Conversa da aula
-- =====================================================================
create table if not exists public.comentarios (
  id           uuid primary key default gen_random_uuid(),
  conteudo_id  uuid not null references public.conteudos (id) on delete cascade,
  -- Autor: só o servidor grava. Some (null) quando a conta é excluída.
  -- (referencia o perfil: ao excluir a conta, o gatilho do perfil apaga os comentários ANTES)
  autor_id     uuid references public.profiles (id) on delete set null,
  -- Nome de exibição (primeiro nome + inicial do sobrenome), calculado no servidor.
  autor_nome   text check (autor_nome is null or char_length(autor_nome) between 1 and 80),
  autor_equipe boolean not null default false,
  pai_id       uuid references public.comentarios (id) on delete cascade,
  texto        text check (texto is null or char_length(texto) between 1 and 2000),
  criado_em    timestamptz not null default now(),
  editado_em   timestamptz,
  oculto       boolean not null default false,
  fixado       boolean not null default false,
  apagado      boolean not null default false,
  -- Apagado = sem texto e sem autor; senão, texto e nome obrigatórios.
  constraint comentarios_apagado_ok check (
    (apagado and texto is null and autor_nome is null)
    or (not apagado and texto is not null and autor_nome is not null)
  )
);
comment on table public.comentarios is 'Conversa da aula. Aluno só lê/escreve pelas funções comentario_*; admin modera.';
create index if not exists comentarios_aula_idx  on public.comentarios (conteudo_id, criado_em desc);
create index if not exists comentarios_pai_idx   on public.comentarios (pai_id);
create index if not exists comentarios_autor_idx on public.comentarios (autor_id, criado_em desc);
alter table public.comentarios enable row level security;

create table if not exists public.comentario_denuncias (
  comentario_id uuid not null references public.comentarios (id) on delete cascade,
  autor_id      uuid not null references public.profiles (id) on delete cascade,
  motivo        text check (motivo is null or char_length(motivo) <= 500),
  criado_em     timestamptz not null default now(),
  primary key (comentario_id, autor_id)
);
comment on table public.comentario_denuncias is 'Denúncias de comentários (uma por pessoa e comentário). Só admin lê.';
alter table public.comentario_denuncias enable row level security;

-- Nome de exibição: "Gabriela A." (sem e-mail, WhatsApp, CPF, empresa ou cargo).
create or replace function privado.nome_exibicao(uid uuid)
returns text
language sql stable security definer set search_path = ''
as $$
  select left(trim(
           split_part(trim(coalesce(p.nome, '')), ' ', 1)
           || case when char_length(trim(coalesce(p.sobrenome, ''))) > 0
                   then ' ' || upper(left(trim(p.sobrenome), 1)) || '.' else '' end), 80)
    from public.profiles p
   where p.id = uid;
$$;

-- A pessoa logada pode participar da conversa desta aula?
-- Aluno: ativo + cadastro completo + aula publicada e liberada. Admin com MFA: qualquer aula.
create or replace function privado.pode_conversar(aula uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select (select auth.uid()) is not null
     and ((select privado.is_admin())
          or privado.conteudo_visivel(aula));
$$;

-- Lista da conversa de uma aula (sem dados pessoais além do nome de exibição).
-- Para o aluno: sem ocultos (nem respostas de comentário oculto). O admin vê tudo, marcado.
create or replace function privado.comentarios_listar(aula uuid)
returns table (
  id uuid, pai_id uuid, autor_nome text, autor_equipe boolean, texto text,
  criado_em timestamptz, editado_em timestamptz, fixado boolean, apagado boolean, oculto boolean,
  meu boolean, denunciei boolean, pode_editar boolean, denuncias bigint
)
language sql stable security definer set search_path = ''
as $$
  select c.id, c.pai_id, c.autor_nome, c.autor_equipe, c.texto,
         c.criado_em, c.editado_em, c.fixado, c.apagado, c.oculto,
         (c.autor_id = (select auth.uid())) as meu,
         exists (select 1 from public.comentario_denuncias d where d.comentario_id = c.id and d.autor_id = (select auth.uid())) as denunciei,
         (c.autor_id = (select auth.uid()) and not c.apagado and c.criado_em > now() - interval '15 minutes') as pode_editar,
         case when (select privado.is_admin())
              then (select count(*) from public.comentario_denuncias d where d.comentario_id = c.id) else 0 end as denuncias
    from public.comentarios c
    left join public.comentarios p on p.id = c.pai_id
   where c.conteudo_id = aula
     and privado.pode_conversar(aula)
     and ((select privado.is_admin()) or (not c.oculto and coalesce(not p.oculto, true)))
   order by c.criado_em desc;
$$;

-- Quantos comentários cada aula visível tem (para o "💬 N" dos cartões).
create or replace function privado.comentarios_contagem()
returns table (conteudo_id uuid, total bigint)
language sql stable security definer set search_path = ''
as $$
  select c.conteudo_id, count(*)
    from public.comentarios c
    left join public.comentarios p on p.id = c.pai_id
   where not c.apagado and not c.oculto and coalesce(not p.oculto, true)
     and ((select privado.is_admin()) or privado.conteudo_visivel(c.conteudo_id))
   group by c.conteudo_id;
$$;

-- Publicar (comentário ou resposta de um nível). O nome é calculado aqui.
create or replace function privado.comentario_publicar(aula uuid, texto text, pai uuid default null)
returns uuid
language plpgsql volatile security definer set search_path = ''
as $$
declare
  eu uuid := (select auth.uid());
  admin boolean := (select privado.is_admin());
  t text := btrim(coalesce(texto, ''), E' \t\r\n');
  nome text;
  novo uuid;
  r record;
begin
  if eu is null or not privado.pode_conversar(aula) then
    raise exception 'sem_acesso';
  end if;
  if char_length(t) < 1 or char_length(t) > 2000 then
    raise exception 'texto_invalido';
  end if;
  if pai is not null then
    select c.conteudo_id, c.pai_id, c.oculto, c.apagado into r from public.comentarios c where c.id = pai;
    if not found or r.conteudo_id <> aula or r.pai_id is not null or r.apagado or (r.oculto and not admin) then
      raise exception 'resposta_invalida';
    end if;
  end if;
  if not admin then
    -- Trava por pessoa: duas abas publicando ao mesmo tempo não passam do limite.
    perform pg_advisory_xact_lock(hashtextextended('comentarios:' || eu::text, 0));
    if (select count(*) from public.comentarios c
         where c.autor_id = eu and c.criado_em > now() - interval '10 minutes') >= 5 then
      raise exception 'limite_comentarios';
    end if;
  end if;
  nome := coalesce(nullif(privado.nome_exibicao(eu), ''), case when admin then 'Equipe GPM' else 'Aluno' end);
  insert into public.comentarios (conteudo_id, autor_id, autor_nome, autor_equipe, pai_id, texto)
  values (aula, eu, nome, admin, pai, t)
  returning id into novo;
  return novo;
end;
$$;

-- Editar o próprio comentário, só nos primeiros 15 minutos.
create or replace function privado.comentario_editar(comentario uuid, texto text)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  eu uuid := (select auth.uid());
  t text := btrim(coalesce(texto, ''), E' \t\r\n');
  r record;
begin
  select c.autor_id, c.conteudo_id, c.criado_em, c.apagado into r from public.comentarios c where c.id = comentario;
  if not found or eu is null or r.autor_id is distinct from eu or r.apagado or not privado.pode_conversar(r.conteudo_id) then
    raise exception 'sem_acesso';
  end if;
  if r.criado_em <= now() - interval '15 minutes' then
    raise exception 'prazo_edicao';
  end if;
  if char_length(t) < 1 or char_length(t) > 2000 then
    raise exception 'texto_invalido';
  end if;
  update public.comentarios c set texto = t, editado_em = now() where c.id = comentario;
end;
$$;

-- Apaga um comentário: com respostas, vira "removido" (sem texto nem autor); sem, sai de vez.
-- Se o pai já estava "removido" e ficou sem respostas, sai também.
create or replace function privado.comentario_remover(comentario uuid)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  pai uuid;
begin
  select c.pai_id into pai from public.comentarios c where c.id = comentario;
  if exists (select 1 from public.comentarios c where c.pai_id = comentario) then
    update public.comentarios c
       set apagado = true, texto = null, autor_nome = null, autor_id = null, fixado = false
     where c.id = comentario;
  else
    delete from public.comentarios c where c.id = comentario;
  end if;
  if pai is not null
     and exists (select 1 from public.comentarios c where c.id = pai and c.apagado)
     and not exists (select 1 from public.comentarios c where c.pai_id = pai) then
    delete from public.comentarios c where c.id = pai;
  end if;
end;
$$;

-- O autor apaga o próprio comentário quando quiser.
create or replace function privado.comentario_apagar(comentario uuid)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  eu uuid := (select auth.uid());
  r record;
begin
  select c.autor_id, c.conteudo_id, c.apagado into r from public.comentarios c where c.id = comentario;
  if not found or eu is null or r.autor_id is distinct from eu or r.apagado or not privado.pode_conversar(r.conteudo_id) then
    raise exception 'sem_acesso';
  end if;
  perform privado.comentario_remover(comentario);
end;
$$;

-- Denunciar comentário de outra pessoa (uma vez por comentário).
create or replace function privado.comentario_denunciar(comentario uuid, motivo text default null)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  eu uuid := (select auth.uid());
  m text := nullif(left(btrim(coalesce(motivo, '')), 500), '');
  r record;
begin
  select c.autor_id, c.conteudo_id, c.oculto, c.apagado into r from public.comentarios c where c.id = comentario;
  if not found or eu is null or r.apagado or r.oculto or not privado.pode_conversar(r.conteudo_id) then
    raise exception 'sem_acesso';
  end if;
  if r.autor_id = eu then
    raise exception 'denuncia_propria';
  end if;
  if exists (select 1 from public.comentario_denuncias d where d.comentario_id = comentario and d.autor_id = eu) then
    raise exception 'denuncia_repetida';
  end if;
  insert into public.comentario_denuncias (comentario_id, autor_id, motivo) values (comentario, eu, m);
end;
$$;

-- Moderação (admin com MFA): ocultar, mostrar, fixar, desafixar, excluir. Sempre auditada.
create or replace function privado.admin_moderar_comentario(comentario uuid, acao text)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  r record;
begin
  if not (select privado.is_admin()) then
    raise exception 'sem_acesso';
  end if;
  if acao not in ('ocultar', 'mostrar', 'fixar', 'desafixar', 'excluir') then
    raise exception 'acao_invalida';
  end if;
  select c.conteudo_id, c.autor_nome, left(coalesce(c.texto, ''), 200) as trecho into r from public.comentarios c where c.id = comentario;
  if not found then
    raise exception 'nao_encontrado';
  end if;
  if acao = 'ocultar' then update public.comentarios c set oculto = true, fixado = false where c.id = comentario;
  elsif acao = 'mostrar' then update public.comentarios c set oculto = false where c.id = comentario;
  elsif acao = 'fixar' then update public.comentarios c set fixado = true where c.id = comentario and c.pai_id is null and not c.apagado;
  elsif acao = 'desafixar' then update public.comentarios c set fixado = false where c.id = comentario;
  else
    -- Excluir pela moderação: sai com as respostas.
    delete from public.comentarios c where c.id = comentario;
  end if;
  insert into public.auditoria (quem, acao, alvo, detalhes)
  values (privado.ator(), 'comentario_' || acao, comentario::text,
          jsonb_build_object('aula', r.conteudo_id, 'autor', r.autor_nome, 'trecho', r.trecho));
end;
$$;

-- LGPD: quando o perfil é excluído (exclusão da conta), os comentários da pessoa saem.
create or replace function privado.apagar_comentarios_do_perfil()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  c record;
begin
  -- Respostas primeiro, depois os comentários principais.
  for c in select x.id from public.comentarios x where x.autor_id = old.id order by (x.pai_id is null), x.criado_em loop
    perform privado.comentario_remover(c.id);
  end loop;
  return old;
end;
$$;
drop trigger if exists profiles_apagar_comentarios on public.profiles;
create trigger profiles_apagar_comentarios before delete on public.profiles
  for each row execute function privado.apagar_comentarios_do_perfil();

-- Funções públicas (SECURITY INVOKER: só repassam para as privadas)
create or replace function public.comentarios_listar(aula uuid)
returns table (
  id uuid, pai_id uuid, autor_nome text, autor_equipe boolean, texto text,
  criado_em timestamptz, editado_em timestamptz, fixado boolean, apagado boolean, oculto boolean,
  meu boolean, denunciei boolean, pode_editar boolean, denuncias bigint
)
language sql stable security invoker set search_path = ''
as $$ select * from privado.comentarios_listar(aula); $$;

create or replace function public.comentarios_contagem()
returns table (conteudo_id uuid, total bigint)
language sql stable security invoker set search_path = ''
as $$ select * from privado.comentarios_contagem(); $$;

create or replace function public.comentario_publicar(aula uuid, texto text, pai uuid default null)
returns uuid language sql volatile security invoker set search_path = ''
as $$ select privado.comentario_publicar(aula, texto, pai); $$;

create or replace function public.comentario_editar(comentario uuid, texto text)
returns void language sql volatile security invoker set search_path = ''
as $$ select privado.comentario_editar(comentario, texto); $$;

create or replace function public.comentario_apagar(comentario uuid)
returns void language sql volatile security invoker set search_path = ''
as $$ select privado.comentario_apagar(comentario); $$;

create or replace function public.comentario_denunciar(comentario uuid, motivo text default null)
returns void language sql volatile security invoker set search_path = ''
as $$ select privado.comentario_denunciar(comentario, motivo); $$;

create or replace function public.admin_moderar_comentario(comentario uuid, acao text)
returns void language sql volatile security invoker set search_path = ''
as $$ select privado.admin_moderar_comentario(comentario, acao); $$;

-- ---------------------------------------------------------------------
-- Privilégios (mínimos)
-- ---------------------------------------------------------------------
-- Só as funções desta migration (NÃO usar "all functions in schema privado": isso tiraria do
-- anon o privado.evento_publico, de que a página pública de inscrição depende).
revoke execute on function privado.impedir_excluir_trilha_com_aulas()            from public, anon;
revoke execute on function privado.material_visivel(text)                        from public, anon;
revoke execute on function privado.auditar_documento_trilha()                    from public, anon;
revoke execute on function privado.nome_exibicao(uuid)                           from public, anon;
revoke execute on function privado.pode_conversar(uuid)                          from public, anon;
revoke execute on function privado.comentarios_listar(uuid)                      from public, anon;
revoke execute on function privado.comentarios_contagem()                        from public, anon;
revoke execute on function privado.comentario_publicar(uuid, text, uuid)         from public, anon;
revoke execute on function privado.comentario_editar(uuid, text)                 from public, anon;
revoke execute on function privado.comentario_remover(uuid)                      from public, anon;
revoke execute on function privado.comentario_apagar(uuid)                       from public, anon;
revoke execute on function privado.comentario_denunciar(uuid, text)              from public, anon;
revoke execute on function privado.admin_moderar_comentario(uuid, text)          from public, anon;
revoke execute on function privado.apagar_comentarios_do_perfil()                from public, anon;
-- Garantia (caso uma versão anterior desta migration já tenha rodado): a inscrição pública continua.
grant execute on function privado.evento_publico(text) to anon, authenticated, service_role;
revoke execute on function privado.impedir_excluir_trilha_com_aulas() from authenticated;
revoke execute on function privado.auditar_documento_trilha()         from authenticated;
revoke execute on function privado.apagar_comentarios_do_perfil()     from authenticated;
revoke execute on function privado.comentario_remover(uuid)           from authenticated;
revoke execute on function privado.nome_exibicao(uuid)                from authenticated;
grant execute on function privado.material_visivel(text)                    to authenticated, service_role;
grant execute on function privado.pode_conversar(uuid)                      to authenticated;
grant execute on function privado.comentarios_listar(uuid)                  to authenticated;
grant execute on function privado.comentarios_contagem()                    to authenticated;
grant execute on function privado.comentario_publicar(uuid, text, uuid)     to authenticated;
grant execute on function privado.comentario_editar(uuid, text)             to authenticated;
grant execute on function privado.comentario_apagar(uuid)                   to authenticated;
grant execute on function privado.comentario_denunciar(uuid, text)          to authenticated;
grant execute on function privado.admin_moderar_comentario(uuid, text)      to authenticated;

revoke execute on function public.comentarios_listar(uuid)                 from public, anon;
revoke execute on function public.comentarios_contagem()                   from public, anon;
revoke execute on function public.comentario_publicar(uuid, text, uuid)    from public, anon;
revoke execute on function public.comentario_editar(uuid, text)            from public, anon;
revoke execute on function public.comentario_apagar(uuid)                  from public, anon;
revoke execute on function public.comentario_denunciar(uuid, text)         from public, anon;
revoke execute on function public.admin_moderar_comentario(uuid, text)     from public, anon;
grant execute on function public.comentarios_listar(uuid)                  to authenticated;
grant execute on function public.comentarios_contagem()                    to authenticated;
grant execute on function public.comentario_publicar(uuid, text, uuid)     to authenticated;
grant execute on function public.comentario_editar(uuid, text)             to authenticated;
grant execute on function public.comentario_apagar(uuid)                   to authenticated;
grant execute on function public.comentario_denunciar(uuid, text)          to authenticated;
grant execute on function public.admin_moderar_comentario(uuid, text)      to authenticated;

-- Tabelas: aluno não lê nem grava direto. Admin só LÊ (a RLS libera só para admin com MFA);
-- toda escrita passa pelas funções acima.
revoke all on table public.comentarios          from public, anon, authenticated;
revoke all on table public.comentario_denuncias from public, anon, authenticated;
grant select on table public.comentarios          to authenticated;
grant select on table public.comentario_denuncias to authenticated;
grant all on table public.comentarios, public.comentario_denuncias to service_role;

drop policy if exists comentarios_select on public.comentarios;
create policy comentarios_select on public.comentarios for select to authenticated
  using ((select privado.is_admin()));
drop policy if exists comentario_denuncias_select on public.comentario_denuncias;
create policy comentario_denuncias_select on public.comentario_denuncias for select to authenticated
  using ((select privado.is_admin()));

-- ---------------------------------------------------------------------
-- Resultado: aulas despublicadas por não terem trilha (vazio = nenhuma)
-- ---------------------------------------------------------------------
select a.quando, a.alvo as aula_id, a.detalhes ->> 'titulo' as titulo
  from public.auditoria a
 where a.acao = 'despublicar_aula_sem_trilha'
 order by a.quando;
