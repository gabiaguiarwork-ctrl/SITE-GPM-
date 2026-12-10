-- =====================================================================
-- 0015 · Check-in da recepção (link para a equipe, sem login) + fralda entregue
-- Página /academiadevirtudes/recepcao/#t=TOKEN (dia do encontro).
--
-- O que muda
-- - inscricoes ganha fralda_entregue_em e acompanhante_fralda_entregue_em.
-- - checkin_links: links da recepção. O admin (com MFA) cria o link no painel
--   (aba Inscrições → "Link da recepção"); o token aparece UMA vez e só o hash
--   SHA-256 fica no banco. Vale até 12 h depois do fim do evento ou até ser revogado.
-- - A página fala só com a Edge Function "checkin" (service_role), que chama
--   checkin_lista / checkin_marcar. A recepção vê só nome, empresa, final do
--   WhatsApp, situação, tamanho da fralda e as marcações; nunca e-mail, WhatsApp
--   completo ou outros dados. Cada marcação fica na auditoria (com o link usado).
-- - Corrige privado.limites_envio: a regra só aceitava 'inscricao' e 'presenca',
--   e a função "avaliacao" (0014) grava 'avaliacao_avaliacao' / 'avaliacao_pre_inscricao'.
--
-- Segurança
-- - RLS ligada em checkin_links; só admin com MFA lê. Ninguém grava direto:
--   criar e revogar só pelas funções admin_* (que conferem is_admin()).
-- - Funções da recepção executáveis só por service_role.
-- Pode rodar de novo sem erro.
-- =====================================================================

-- ---------------------------------------------------------------------
-- Limite de envios: ações aceitas
-- ---------------------------------------------------------------------
alter table privado.limites_envio drop constraint if exists limites_envio_acao_check;
alter table privado.limites_envio add constraint limites_envio_acao_check
  check (acao in ('inscricao', 'presenca', 'avaliacao_avaliacao', 'avaliacao_pre_inscricao', 'checkin'));

-- ---------------------------------------------------------------------
-- Fralda entregue
-- ---------------------------------------------------------------------
alter table public.inscricoes add column if not exists fralda_entregue_em timestamptz;
alter table public.inscricoes add column if not exists acompanhante_fralda_entregue_em timestamptz;

-- Sem acompanhante, não há fralda do acompanhante (o gatilho limpa antes da regra conferir).
create or replace function privado.normalizar_fralda_entregue()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if not new.acompanhante then
    new.acompanhante_fralda_entregue_em := null;
  end if;
  return new;
end;
$$;
-- Nome entre "inscricoes_normalizar" e "inscricoes_z_vagas" (gatilhos BEFORE rodam em ordem alfabética).
drop trigger if exists inscricoes_normalizar_fralda on public.inscricoes;
create trigger inscricoes_normalizar_fralda before insert or update on public.inscricoes
  for each row execute function privado.normalizar_fralda_entregue();

alter table public.inscricoes drop constraint if exists inscricoes_fralda_acompanhante;
alter table public.inscricoes add constraint inscricoes_fralda_acompanhante
  check (acompanhante or acompanhante_fralda_entregue_em is null);

-- A lista do painel (select i.*) precisa ser recriada para mostrar as colunas novas.
drop view if exists public.inscricoes_painel;
create view public.inscricoes_painel
with (security_invoker = true)
as
select i.*,
       exists (select 1 from public.inscricoes o
                where o.evento_id = i.evento_id and o.id <> i.id and o.whatsapp <> i.whatsapp
                  and (o.email = i.email or lower(o.nome) = lower(i.nome))) as possivel_repetido,
       exists (select 1 from public.profiles p where lower(p.email) = i.email) as tem_conta_portal
  from public.inscricoes i;
revoke all on table public.inscricoes_painel from public, anon, authenticated;
grant select on table public.inscricoes_painel to authenticated, service_role;

-- ---------------------------------------------------------------------
-- Links da recepção
-- ---------------------------------------------------------------------
create table if not exists public.checkin_links (
  id          uuid primary key default gen_random_uuid(),
  evento_id   uuid not null references public.eventos (id) on delete cascade,
  token_hash  text not null unique check (token_hash ~ '^[0-9a-f]{64}$'),
  rotulo      text not null default 'Recepção' check (char_length(rotulo) between 1 and 60),
  criado_por  uuid,
  criado_em   timestamptz not null default now(),
  expira_em   timestamptz not null,
  revogado_em timestamptz,
  usado_em    timestamptz
);
create index if not exists checkin_links_evento_idx on public.checkin_links (evento_id);
alter table public.checkin_links enable row level security;

drop policy if exists checkin_links_admin_le on public.checkin_links;
create policy checkin_links_admin_le on public.checkin_links for select to authenticated
  using ((select privado.is_admin()));

-- Link válido → id do link (e o evento). Token: 43 caracteres base64url.
create or replace function privado.checkin_link_valido(token text)
returns public.checkin_links
language sql stable security definer set search_path = ''
as $$
  select l.*
    from public.checkin_links l
   where token ~ '^[A-Za-z0-9_-]{40,64}$'
     and l.token_hash = encode(extensions.digest(convert_to(token, 'UTF8'), 'sha256'), 'hex')
     and l.revogado_em is null
     and l.expira_em > now();
$$;

-- Uma pessoa como a recepção vê (sem e-mail nem WhatsApp completo).
create or replace function privado.checkin_pessoa(i public.inscricoes)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object(
    'id', i.id,
    'nome', i.nome,
    'empresa', i.empresa,
    'whatsapp_final', right(i.whatsapp, 4),
    'status', i.status,
    'confirmacao', i.confirmacao,
    'convidado_por', i.convidado_por,
    'doacao_tamanho', i.doacao_tamanho,
    'checkin_em', i.checkin_em,
    'fralda_entregue_em', i.fralda_entregue_em,
    'acompanhante', i.acompanhante,
    'acompanhante_nome', case when i.acompanhante then i.acompanhante_nome end,
    'acompanhante_doacao_tamanho', case when i.acompanhante then i.acompanhante_doacao_tamanho end,
    'acompanhante_checkin_em', case when i.acompanhante then i.acompanhante_checkin_em end,
    'acompanhante_fralda_entregue_em', case when i.acompanhante then i.acompanhante_fralda_entregue_em end
  );
$$;

-- Lista do evento do link (sem as inscrições canceladas). Token inválido: {ok:false}.
create or replace function privado.checkin_lista(token text)
returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  l public.checkin_links;
  r jsonb;
begin
  l := privado.checkin_link_valido(token);
  if l.id is null then
    return jsonb_build_object('ok', false);
  end if;
  update public.checkin_links set usado_em = now() where id = l.id;
  select jsonb_build_object(
           'ok', true,
           'evento', jsonb_build_object('titulo', e.titulo, 'data_inicio', e.data_inicio, 'local', e.local,
                                        'doacao_marca', e.doacao_marca),
           'expira_em', l.expira_em,
           'pessoas', coalesce((select jsonb_agg(privado.checkin_pessoa(i) order by lower(i.nome))
                                  from public.inscricoes i
                                 where i.evento_id = e.id and i.status <> 'cancelado'), '[]'::jsonb))
    into r
    from public.eventos e where e.id = l.evento_id;
  return r;
end;
$$;

-- Marca ou desmarca: chegada / fralda, do titular ou do acompanhante.
create or replace function privado.checkin_marcar(token text, inscricao uuid, campo text, marcar boolean)
returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  l public.checkin_links;
  i public.inscricoes;
  quando timestamptz := case when marcar then now() end;
begin
  if campo not in ('checkin_em', 'fralda_entregue_em', 'acompanhante_checkin_em', 'acompanhante_fralda_entregue_em')
     or marcar is null or inscricao is null then
    return jsonb_build_object('ok', false, 'erro', 'dados');
  end if;
  l := privado.checkin_link_valido(token);
  if l.id is null then
    return jsonb_build_object('ok', false);
  end if;
  select * into i from public.inscricoes x
   where x.id = inscricao and x.evento_id = l.evento_id and x.status <> 'cancelado'
   for update;
  if i.id is null or (campo like 'acompanhante%' and not i.acompanhante) then
    return jsonb_build_object('ok', false, 'erro', 'dados');
  end if;

  -- Marcar de novo não muda a hora da primeira marcação.
  update public.inscricoes x set
    checkin_em = case when campo = 'checkin_em' then coalesce(case when marcar then x.checkin_em end, quando) else x.checkin_em end,
    fralda_entregue_em = case when campo = 'fralda_entregue_em' then coalesce(case when marcar then x.fralda_entregue_em end, quando) else x.fralda_entregue_em end,
    acompanhante_checkin_em = case when campo = 'acompanhante_checkin_em' then coalesce(case when marcar then x.acompanhante_checkin_em end, quando) else x.acompanhante_checkin_em end,
    acompanhante_fralda_entregue_em = case when campo = 'acompanhante_fralda_entregue_em' then coalesce(case when marcar then x.acompanhante_fralda_entregue_em end, quando) else x.acompanhante_fralda_entregue_em end
   where x.id = i.id
  returning * into i;

  insert into public.auditoria (quem, acao, alvo, detalhes)
  values (null, 'checkin_recepcao', i.id::text,
          jsonb_build_object('evento', i.evento_id, 'campo', campo, 'marcar', marcar, 'link', l.id, 'rotulo', l.rotulo));
  update public.checkin_links set usado_em = now() where id = l.id;

  return jsonb_build_object('ok', true, 'pessoa', privado.checkin_pessoa(i));
end;
$$;

create or replace function public.checkin_lista(token text)
returns jsonb language sql volatile security invoker set search_path = ''
as $$ select privado.checkin_lista(token); $$;

create or replace function public.checkin_marcar(token text, inscricao uuid, campo text, marcar boolean)
returns jsonb language sql volatile security invoker set search_path = ''
as $$ select privado.checkin_marcar(token, inscricao, campo, marcar); $$;

-- ---------------------------------------------------------------------
-- Painel (admin com MFA): criar e revogar links
-- ---------------------------------------------------------------------
-- Devolve o token só nesta resposta (no banco fica o hash).
create or replace function privado.admin_checkin_link_criar(evento uuid, rotulo text)
returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  e      public.eventos;
  token  text := rtrim(translate(encode(extensions.gen_random_bytes(32), 'base64'), '+/', '-_'), '=');
  expira timestamptz;
  novo   uuid;
  nome   text := coalesce(nullif(btrim(rotulo), ''), 'Recepção');
begin
  if not privado.is_admin() then
    raise exception 'acesso negado' using errcode = '42501';
  end if;
  select * into e from public.eventos where id = evento;
  if e.id is null then
    raise exception 'evento não encontrado' using errcode = '22023';
  end if;
  expira := coalesce(e.data_fim, e.data_inicio + interval '12 hours') + interval '12 hours';
  if expira <= now() then
    raise exception 'evento já terminou' using errcode = '22023', hint = 'evento_encerrado';
  end if;
  insert into public.checkin_links (evento_id, token_hash, rotulo, criado_por, expira_em)
  values (e.id, encode(extensions.digest(convert_to(token, 'UTF8'), 'sha256'), 'hex'), left(nome, 60), privado.ator(), expira)
  returning id into novo;
  insert into public.auditoria (quem, acao, alvo, detalhes)
  values (privado.ator(), 'criar_link_checkin', novo::text, jsonb_build_object('evento', e.id, 'rotulo', left(nome, 60), 'expira_em', expira));
  return jsonb_build_object('id', novo, 'token', token, 'expira_em', expira);
end;
$$;

create or replace function privado.admin_checkin_link_revogar(link uuid)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
begin
  if not privado.is_admin() then
    raise exception 'acesso negado' using errcode = '42501';
  end if;
  update public.checkin_links set revogado_em = coalesce(revogado_em, now()) where id = link;
  insert into public.auditoria (quem, acao, alvo, detalhes)
  values (privado.ator(), 'revogar_link_checkin', link::text, null);
end;
$$;

create or replace function public.admin_checkin_link_criar(evento uuid, rotulo text)
returns jsonb language sql volatile security invoker set search_path = ''
as $$ select privado.admin_checkin_link_criar(evento, rotulo); $$;

create or replace function public.admin_checkin_link_revogar(link uuid)
returns void language sql volatile security invoker set search_path = ''
as $$ select privado.admin_checkin_link_revogar(link); $$;

-- ---------------------------------------------------------------------
-- Privilégios (mínimos; só as funções desta migration)
-- ---------------------------------------------------------------------
revoke all on table public.checkin_links from public, anon, authenticated;
grant select on table public.checkin_links to authenticated;   -- RLS: só admin com MFA
grant all    on table public.checkin_links to service_role;

revoke execute on function privado.normalizar_fralda_entregue()                 from public, anon, authenticated;
revoke execute on function privado.checkin_link_valido(text)                    from public, anon, authenticated;
revoke execute on function privado.checkin_pessoa(public.inscricoes)            from public, anon, authenticated;
revoke execute on function privado.checkin_lista(text)                          from public, anon, authenticated;
revoke execute on function privado.checkin_marcar(text, uuid, text, boolean)    from public, anon, authenticated;
revoke execute on function public.checkin_lista(text)                           from public, anon, authenticated;
revoke execute on function public.checkin_marcar(text, uuid, text, boolean)     from public, anon, authenticated;
grant  execute on function privado.checkin_lista(text)                          to service_role;
grant  execute on function privado.checkin_marcar(text, uuid, text, boolean)    to service_role;
grant  execute on function public.checkin_lista(text)                           to service_role;
grant  execute on function public.checkin_marcar(text, uuid, text, boolean)     to service_role;

revoke execute on function privado.admin_checkin_link_criar(uuid, text)  from public, anon;
revoke execute on function privado.admin_checkin_link_revogar(uuid)      from public, anon;
revoke execute on function public.admin_checkin_link_criar(uuid, text)   from public, anon;
revoke execute on function public.admin_checkin_link_revogar(uuid)       from public, anon;
grant  execute on function privado.admin_checkin_link_criar(uuid, text)  to authenticated;
grant  execute on function privado.admin_checkin_link_revogar(uuid)      to authenticated;
grant  execute on function public.admin_checkin_link_criar(uuid, text)   to authenticated;
grant  execute on function public.admin_checkin_link_revogar(uuid)       to authenticated;

select 'ok: 0015 aplicada' as resultado;
