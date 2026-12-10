-- =====================================================================
-- 0014 · Avaliação das aulas da Academia + pré-inscrição para o próximo ciclo
-- Página pública /academiadevirtudes/avaliacao/ (QR code do slide final do Encontro 3).
--
-- Duas tabelas SEPARADAS, de propósito: a avaliação é anônima (nenhum dado pessoal,
-- nem IP, nem ligação com a pré-inscrição); a pré-inscrição é identificada.
--
-- Segurança
-- - RLS ligada; nenhuma política para anon ou aluno. Admin com MFA só LÊ (select).
-- - Gravação só pela Edge Function "avaliacao" (service_role), que confere o CAPTCHA
--   e o limite por IP (privado.permitir_envio, da 0009) antes de chamar as funções abaixo.
-- - Exportação de CSV pelo painel fica registrada na auditoria.
-- Pode rodar de novo sem erro.
-- =====================================================================

-- ---------------------------------------------------------------------
-- Limite de envios: a regra da 0009 só aceitava 'inscricao' e 'presenca'.
-- (A 0015 repete este ajuste, com 'checkin' também.)
-- ---------------------------------------------------------------------
alter table privado.limites_envio drop constraint if exists limites_envio_acao_check;
alter table privado.limites_envio add constraint limites_envio_acao_check
  check (acao in ('inscricao', 'presenca', 'avaliacao_avaliacao', 'avaliacao_pre_inscricao', 'checkin'));

-- ---------------------------------------------------------------------
-- Tabelas
-- ---------------------------------------------------------------------
create table if not exists public.avaliacoes_academia (
  id              uuid primary key default gen_random_uuid(),
  ciclo           text not null default '2026' check (ciclo ~ '^[0-9]{4}$'),
  nota_aula1      smallint check (nota_aula1 between 0 and 10),
  nota_aula2      smallint check (nota_aula2 between 0 and 10),
  nota_aula3      smallint check (nota_aula3 between 0 and 10),
  -- aulas em que a pessoa marcou "Não participei" (1, 2, 3)
  nao_participou  smallint[] not null default '{}' check (nao_participou <@ array[1,2,3]::smallint[]),
  nota_nps        smallint not null check (nota_nps between 0 and 10),
  comentario      text check (char_length(comentario) <= 1500),
  origem          text not null default 'site' check (char_length(origem) <= 60),
  criado_em       timestamptz not null default now()
);
create index if not exists avaliacoes_academia_ciclo_idx on public.avaliacoes_academia (ciclo, criado_em desc);

create table if not exists public.pre_inscricoes (
  id               uuid primary key default gen_random_uuid(),
  ciclo            text not null default '2027' check (ciclo ~ '^[0-9]{4}$'),
  nome             text not null check (char_length(nome) between 3 and 120),
  whatsapp         text not null check (whatsapp ~ '^[1-9][1-9]([0-9]{8}|9[0-9]{8})$'),
  email            text not null check (char_length(email) <= 254 and email ~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]{2,}$'),
  empresa          text check (char_length(empresa) <= 120),
  consentimento_em timestamptz not null,
  envios           integer not null default 1,
  origem           text not null default 'site' check (char_length(origem) <= 60),
  criado_em        timestamptz not null default now(),
  atualizado_em    timestamptz not null default now(),
  unique (ciclo, whatsapp)
);
create index if not exists pre_inscricoes_ciclo_idx on public.pre_inscricoes (ciclo, criado_em desc);

alter table public.avaliacoes_academia enable row level security;
alter table public.pre_inscricoes      enable row level security;

drop policy if exists avaliacoes_admin_le on public.avaliacoes_academia;
create policy avaliacoes_admin_le on public.avaliacoes_academia for select to authenticated using (privado.is_admin());
drop policy if exists pre_inscricoes_admin_le on public.pre_inscricoes;
create policy pre_inscricoes_admin_le on public.pre_inscricoes for select to authenticated using (privado.is_admin());

-- ---------------------------------------------------------------------
-- Gravação (só service_role, pela Edge Function "avaliacao")
-- ---------------------------------------------------------------------
create or replace function privado.avaliacao_registrar(dados jsonb)
returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  nota_de constant text := '^(10|[0-9])$';
  n1 smallint; n2 smallint; n3 smallint; nps smallint;
  nao smallint[] := '{}';
  c text;
begin
  if jsonb_typeof(dados) <> 'object' then
    return jsonb_build_object('ok', false, 'erro', 'dados');
  end if;
  if coalesce(dados ->> 'nota_nps', '') !~ nota_de then
    return jsonb_build_object('ok', false, 'erro', 'dados');
  end if;
  nps := (dados ->> 'nota_nps')::smallint;
  if coalesce(dados ->> 'nota_aula1', '') ~ nota_de then n1 := (dados ->> 'nota_aula1')::smallint; end if;
  if coalesce(dados ->> 'nota_aula2', '') ~ nota_de then n2 := (dados ->> 'nota_aula2')::smallint; end if;
  if coalesce(dados ->> 'nota_aula3', '') ~ nota_de then n3 := (dados ->> 'nota_aula3')::smallint; end if;
  if jsonb_typeof(dados -> 'nao_participou') = 'array' then
    select coalesce(array_agg(distinct v::smallint order by v::smallint), '{}')
      into nao
      from jsonb_array_elements_text(dados -> 'nao_participou') v
     where v in ('1', '2', '3');
  end if;
  c := nullif(left(btrim(coalesce(dados ->> 'comentario', '')), 1500), '');
  insert into public.avaliacoes_academia (ciclo, nota_aula1, nota_aula2, nota_aula3, nao_participou, nota_nps, comentario, origem)
  values (coalesce(nullif(dados ->> 'ciclo', ''), '2026'),
          case when 1 = any(nao) then null else n1 end,
          case when 2 = any(nao) then null else n2 end,
          case when 3 = any(nao) then null else n3 end,
          nao, nps, c, left(coalesce(nullif(dados ->> 'origem', ''), 'site'), 60));
  return jsonb_build_object('ok', true);
exception
  when check_violation or invalid_text_representation or numeric_value_out_of_range then
    return jsonb_build_object('ok', false, 'erro', 'dados');
end;
$$;

-- Repetida (mesmo ciclo e WhatsApp): atualiza os dados e conta mais um envio.
create or replace function privado.pre_inscricao_registrar(dados jsonb)
returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
begin
  if jsonb_typeof(dados) <> 'object' or coalesce((dados ->> 'consentimento')::boolean, false) is not true then
    return jsonb_build_object('ok', false, 'erro', 'dados');
  end if;
  insert into public.pre_inscricoes as p (ciclo, nome, whatsapp, email, empresa, consentimento_em, origem)
  values (coalesce(nullif(dados ->> 'ciclo', ''), '2027'),
          btrim(dados ->> 'nome'),
          dados ->> 'whatsapp',
          lower(btrim(dados ->> 'email')),
          nullif(btrim(coalesce(dados ->> 'empresa', '')), ''),
          now(),
          left(coalesce(nullif(dados ->> 'origem', ''), 'site'), 60))
  on conflict (ciclo, whatsapp) do update
     set nome = excluded.nome, email = excluded.email, empresa = coalesce(excluded.empresa, p.empresa),
         consentimento_em = excluded.consentimento_em, envios = p.envios + 1, atualizado_em = now();
  return jsonb_build_object('ok', true);
exception
  when check_violation or not_null_violation or invalid_text_representation then
    return jsonb_build_object('ok', false, 'erro', 'dados');
end;
$$;

create or replace function public.avaliacao_registrar(dados jsonb)
returns jsonb language sql volatile security invoker set search_path = ''
as $$ select privado.avaliacao_registrar(dados); $$;

create or replace function public.pre_inscricao_registrar(dados jsonb)
returns jsonb language sql volatile security invoker set search_path = ''
as $$ select privado.pre_inscricao_registrar(dados); $$;

-- ---------------------------------------------------------------------
-- Painel: registro da exportação de CSV na auditoria
-- ---------------------------------------------------------------------
create or replace function privado.admin_registrar_exportacao_avaliacoes(lista text, linhas integer)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
begin
  if not privado.is_admin() then
    raise exception 'acesso negado' using errcode = '42501';
  end if;
  if lista not in ('avaliacoes', 'pre_inscricoes') then
    raise exception 'lista inválida' using errcode = '22023';
  end if;
  insert into public.auditoria (quem, acao, alvo, detalhes)
  values (privado.ator(), 'exportar_' || lista, lista, jsonb_build_object('linhas', linhas));
end;
$$;

create or replace function public.admin_registrar_exportacao_avaliacoes(lista text, linhas integer)
returns void language sql volatile security invoker set search_path = ''
as $$ select privado.admin_registrar_exportacao_avaliacoes(lista, linhas); $$;

-- ---------------------------------------------------------------------
-- Privilégios (mínimos; só as funções desta migration)
-- ---------------------------------------------------------------------
revoke all on table public.avaliacoes_academia from public, anon, authenticated;
revoke all on table public.pre_inscricoes      from public, anon, authenticated;
grant select on table public.avaliacoes_academia, public.pre_inscricoes to authenticated; -- RLS: só admin com MFA
grant all    on table public.avaliacoes_academia, public.pre_inscricoes to service_role;

revoke execute on function privado.avaliacao_registrar(jsonb)                          from public, anon, authenticated;
revoke execute on function privado.pre_inscricao_registrar(jsonb)                      from public, anon, authenticated;
revoke execute on function public.avaliacao_registrar(jsonb)                           from public, anon, authenticated;
revoke execute on function public.pre_inscricao_registrar(jsonb)                       from public, anon, authenticated;
grant  execute on function privado.avaliacao_registrar(jsonb)                          to service_role;
grant  execute on function privado.pre_inscricao_registrar(jsonb)                      to service_role;
grant  execute on function public.avaliacao_registrar(jsonb)                           to service_role;
grant  execute on function public.pre_inscricao_registrar(jsonb)                       to service_role;

revoke execute on function privado.admin_registrar_exportacao_avaliacoes(text, integer) from public, anon;
revoke execute on function public.admin_registrar_exportacao_avaliacoes(text, integer)  from public, anon;
grant  execute on function privado.admin_registrar_exportacao_avaliacoes(text, integer) to authenticated;
grant  execute on function public.admin_registrar_exportacao_avaliacoes(text, integer)  to authenticated;

select 'ok: 0014 aplicada' as resultado;
