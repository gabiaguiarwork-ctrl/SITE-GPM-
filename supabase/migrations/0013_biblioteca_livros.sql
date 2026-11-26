-- =====================================================================
-- Área do Aluno · Academia de Virtudes
-- 0013 · Biblioteca GPM: vitrine de livros recomendados (link para a Amazon)
--
-- Rodar no SQL Editor DEPOIS da 0012. Idempotente (pode rodar de novo).
-- Depois, rodar o seed supabase/seed/biblioteca_livros.sql (12 livros, como rascunho).
--
-- Regras
-- - Aluno ATIVO e com CADASTRO COMPLETO lê só os livros publicados; admin com MFA lê e grava tudo.
-- - Link de compra: só https:// em domínios da Amazon (amazon.com.br, amazon.com, amzn.to,
--   com ou sem "www."), conferido aqui e no painel. Sem preço.
-- - Capa no bucket público "capas" (só o caminho, nunca uma URL livre).
-- - Auditoria: criar, editar, publicar, despublicar e excluir.
-- =====================================================================

create table if not exists public.livros (
  id            uuid primary key default gen_random_uuid(),
  titulo        text not null check (char_length(titulo) between 1 and 160),
  autor         text not null check (char_length(autor) between 1 and 120),
  palavra       text check (palavra is null or char_length(palavra) between 1 and 40),
  categoria     text not null check (char_length(categoria) between 1 and 60),
  descricao     text check (descricao is null or char_length(descricao) <= 1200),
  capa_path     text check (capa_path is null or capa_path ~ '^[a-z0-9][a-z0-9/_.-]{0,200}\.(jpg|jpeg|png|webp)$'),
  link_amazon   text,
  ordem         integer not null default 0,
  publicado     boolean not null default false,
  criado_em     timestamptz not null default now(),
  atualizado_em timestamptz not null default now()
);
comment on table public.livros is 'Biblioteca GPM: livros recomendados, com link de associado da Amazon (sem preço).';

-- Link: https + domínio da Amazon (o host termina exatamente no domínio; sem usuário/senha, sem espaço)
alter table public.livros drop constraint if exists livros_link_amazon_check;
alter table public.livros add constraint livros_link_amazon_check check (
  link_amazon is null or (
    char_length(link_amazon) <= 600
    and link_amazon ~ '^https://(www\.)?(amazon\.com\.br|amazon\.com|amzn\.to)(/[^[:space:]]*)?$'
  )
);
create index if not exists livros_ordem_idx on public.livros (ordem);
alter table public.livros enable row level security;

drop trigger if exists livros_atualizado on public.livros;
create trigger livros_atualizado before update on public.livros
  for each row execute function privado.tocar_atualizado_em();

-- Auditoria
create or replace function privado.auditar_livro()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    insert into public.auditoria (quem, acao, alvo, detalhes)
    values (privado.ator(), 'criar_livro', new.id::text, jsonb_build_object('titulo', new.titulo, 'publicado', new.publicado));
    return new;
  elsif tg_op = 'UPDATE' then
    if new.publicado is distinct from old.publicado then
      insert into public.auditoria (quem, acao, alvo, detalhes)
      values (privado.ator(), case when new.publicado then 'publicar_livro' else 'despublicar_livro' end, new.id::text, jsonb_build_object('titulo', new.titulo));
    end if;
    if (new.titulo, new.autor, new.palavra, new.categoria, new.descricao, new.capa_path, new.link_amazon)
       is distinct from (old.titulo, old.autor, old.palavra, old.categoria, old.descricao, old.capa_path, old.link_amazon) then
      insert into public.auditoria (quem, acao, alvo, detalhes)
      values (privado.ator(), 'editar_livro', new.id::text, jsonb_build_object('titulo', new.titulo));
    end if;
    return new;
  else
    insert into public.auditoria (quem, acao, alvo, detalhes)
    values (privado.ator(), 'excluir_livro', old.id::text, jsonb_build_object('titulo', old.titulo));
    return old;
  end if;
end;
$$;
drop trigger if exists livros_auditar on public.livros;
create trigger livros_auditar after insert or update or delete on public.livros
  for each row execute function privado.auditar_livro();

-- Privilégios (escrita: só admin com MFA, pela RLS)
revoke execute on function privado.auditar_livro() from public, anon, authenticated;
revoke all on table public.livros from public, anon, authenticated;
grant select, insert, update, delete on table public.livros to authenticated;
grant all on table public.livros to service_role;

-- RLS
drop policy if exists livros_select on public.livros;
create policy livros_select on public.livros for select to authenticated
  using ((select privado.is_admin()) or (publicado and (select privado.pode_ver_conteudo())));
drop policy if exists livros_insert on public.livros;
create policy livros_insert on public.livros for insert to authenticated
  with check ((select privado.is_admin()));
drop policy if exists livros_update on public.livros;
create policy livros_update on public.livros for update to authenticated
  using ((select privado.is_admin())) with check ((select privado.is_admin()));
drop policy if exists livros_delete on public.livros;
create policy livros_delete on public.livros for delete to authenticated
  using ((select privado.is_admin()));
