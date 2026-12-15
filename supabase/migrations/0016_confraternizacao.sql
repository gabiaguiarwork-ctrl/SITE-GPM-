-- =====================================================================
-- 0016 · Confraternização de fim de ano no portal (evento do tipo "festa")
-- Página /confraternizacao/ → Edge Function "confraternizacao" → festa_responder().
-- Rodar DEPOIS da 0014 e da 0015.
--
-- O que muda
-- - eventos ganha "tipo" ('encontro' = Academia, padrão; 'festa') e "inscricoes_ate"
--   (prazo das respostas; vazio = até o início do evento).
-- - Inscrição de festa não tem e-mail, empresa nem cargo, e o acompanhante não precisa
--   de WhatsApp. As colunas passam a aceitar vazio, mas um gatilho continua exigindo
--   tudo isso nos eventos do tipo 'encontro' (a Academia não muda).
-- - email_confirmacao_status ganha 'sem_email' (festa): nenhum e-mail é enviado.
-- - festa_responder(dados): grava ou atualiza a resposta (mesmo WhatsApp = mesma linha).
--   "Sim" → status inscrito + confirmação "sim" (conta lugar; se lotar, lista de espera).
--   "Não" → confirmação "não vai" (não conta lugar). Cada resposta vai para a auditoria.
-- - checkin_lista devolve o tipo do evento (a recepção esconde a fralda na festa).
-- - Cria o evento "confraternizacao-2026": 21/12/2026 12h, Casa 387 (Joá), 45 lugares,
--   respostas até 17/12/2026 23h59.
--
-- Segurança
-- - festa_responder só executa com service_role (Edge Function). RLS das tabelas não muda.
-- - Nada de dado pessoal volta para a página: só {ok, situacao}.
-- Pode rodar de novo sem erro.
-- =====================================================================

-- ---------------------------------------------------------------------
-- Eventos: tipo e prazo
-- ---------------------------------------------------------------------
alter table public.eventos add column if not exists tipo text not null default 'encontro';
alter table public.eventos drop constraint if exists eventos_tipo_check;
alter table public.eventos add constraint eventos_tipo_check check (tipo in ('encontro', 'festa'));
alter table public.eventos add column if not exists inscricoes_ate timestamptz;

-- ---------------------------------------------------------------------
-- Inscrições: campos da Academia passam a aceitar vazio (exigidos por gatilho)
-- ---------------------------------------------------------------------
alter table public.inscricoes alter column email   drop not null;
alter table public.inscricoes alter column empresa drop not null;
alter table public.inscricoes alter column cargo   drop not null;

alter table public.inscricoes drop constraint if exists inscricoes_acompanhante_completo;
alter table public.inscricoes add constraint inscricoes_acompanhante_completo check (
  (acompanhante and acompanhante_nome is not null)
  or (not acompanhante and acompanhante_nome is null and acompanhante_whatsapp is null
      and acompanhante_doacao_tamanho is null and acompanhante_checkin_em is null)
);

alter table public.inscricoes drop constraint if exists inscricoes_email_confirmacao_status;
alter table public.inscricoes add constraint inscricoes_email_confirmacao_status
  check (email_confirmacao_status in ('enviado', 'falhou', 'nao_enviado', 'sem_email'));

-- Normalização: igual à da 0009, mas empresa/cargo vazios ficam nulos (antes viravam '').
create or replace function privado.normalizar_inscricao()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  new.nome          := privado.texto_limpo(new.nome, 0, 200);
  new.email         := nullif(lower(btrim(new.email)), '');
  new.whatsapp      := coalesce(privado.whatsapp_limpo(new.whatsapp), privado.so_digitos(new.whatsapp));
  new.empresa       := nullif(privado.texto_limpo(new.empresa, 0, 200), '');
  new.cargo         := nullif(privado.texto_limpo(new.cargo, 0, 200), '');
  new.convidado_por := privado.texto_limpo(new.convidado_por, 1, 200);
  if new.acompanhante then
    new.acompanhante_nome     := privado.texto_limpo(new.acompanhante_nome, 0, 200);
    new.acompanhante_whatsapp := coalesce(privado.whatsapp_limpo(new.acompanhante_whatsapp), privado.so_digitos(new.acompanhante_whatsapp));
    new.acompanhante_whatsapp := nullif(new.acompanhante_whatsapp, '');
  else
    new.acompanhante_nome := null; new.acompanhante_whatsapp := null;
    new.acompanhante_doacao_tamanho := null; new.acompanhante_checkin_em := null;
  end if;
  if tg_op = 'INSERT' or new.confirmacao is distinct from old.confirmacao then
    new.confirmado_em := case when new.confirmacao <> 'aguardando' then now() end;
  end if;
  if tg_op = 'INSERT' or new.aceite_comunicacoes is distinct from old.aceite_comunicacoes then
    new.aceite_comunicacoes_em := case when new.aceite_comunicacoes then now() end;
  end if;
  if tg_op = 'UPDATE' then
    new.token_confirmacao := old.token_confirmacao;   -- o link individual nunca muda
    new.criado_em := old.criado_em;
    new.consentimento_dados_em := old.consentimento_dados_em;
    new.atualizado_em := now();
  end if;
  return new;
end;
$$;

-- Encontro da Academia continua exigindo e-mail, empresa, cargo e WhatsApp do acompanhante.
-- Festa: sem e-mail, o status do e-mail fica 'sem_email'.
-- "y" no nome: roda depois da normalização e antes da conferência de vagas ("z").
create or replace function privado.conferir_tipo_evento()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  t text;
begin
  select e.tipo into t from public.eventos e where e.id = new.evento_id;
  if t = 'encontro' and (new.email is null or new.empresa is null or new.cargo is null
                         or (new.acompanhante and new.acompanhante_whatsapp is null)) then
    raise exception 'campos obrigatórios do encontro' using errcode = '23514';
  end if;
  if new.email is null then
    new.email_confirmacao_status := 'sem_email';
  elsif new.email_confirmacao_status = 'sem_email' then
    new.email_confirmacao_status := 'nao_enviado';
  end if;
  return new;
end;
$$;
drop trigger if exists inscricoes_y_tipo on public.inscricoes;
create trigger inscricoes_y_tipo before insert or update on public.inscricoes
  for each row execute function privado.conferir_tipo_evento();

-- E-mail de confirmação: nunca reserva envio para quem não tem e-mail.
create or replace function privado.email_confirmacao_reservar(inscricao uuid, forcar boolean)
returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  i public.inscricoes;
  e public.eventos;
begin
  update public.inscricoes x set email_confirmacao_em = now()
   where x.id = inscricao and x.status <> 'cancelado' and x.email is not null
     and (forcar or x.email_confirmacao_em is null or x.email_confirmacao_em < now() - interval '10 minutes')
  returning * into i;
  if not found then
    return null;
  end if;
  select * into e from public.eventos where id = i.evento_id;
  return jsonb_build_object(
    'id', i.id,
    'email', i.email,
    'primeiro_nome', split_part(i.nome, ' ', 1),
    'situacao', i.status,
    'acompanhante_nome', case when i.acompanhante then i.acompanhante_nome end,
    'tamanhos', case when i.status = 'inscrito'
                     then to_jsonb(array_remove(array[i.doacao_tamanho, case when i.acompanhante then i.acompanhante_doacao_tamanho end], null))
                     else '[]'::jsonb end,
    'evento', jsonb_build_object('slug', e.slug, 'titulo', e.titulo, 'data_inicio', e.data_inicio, 'data_fim', e.data_fim,
                                 'local', e.local, 'doacao_marca', e.doacao_marca));
end;
$$;

-- ---------------------------------------------------------------------
-- Limite de envios: ação da festa
-- ---------------------------------------------------------------------
alter table privado.limites_envio drop constraint if exists limites_envio_acao_check;
alter table privado.limites_envio add constraint limites_envio_acao_check
  check (acao in ('inscricao', 'presenca', 'avaliacao_avaliacao', 'avaliacao_pre_inscricao', 'checkin', 'festa'));

-- ---------------------------------------------------------------------
-- Resposta da festa (só pela Edge Function "confraternizacao")
-- dados: {evento, nome, whatsapp, resposta: 'sim'|'nao', acompanhante_nome?}
-- Devolve {ok:true, situacao:'inscrito'|'lista_espera'|'nao_vai'} ou {ok:false, erro}.
-- ---------------------------------------------------------------------
create or replace function privado.festa_responder(dados jsonb)
returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  ev       public.eventos;
  antiga   public.inscricoes;
  nova     public.inscricoes;
  zap      text;
  vai      boolean;
  acomp    boolean;
  livres   integer;
  situacao text;
begin
  if jsonb_typeof(dados) is distinct from 'object' or (dados ->> 'resposta') is null
     or (dados ->> 'resposta') not in ('sim', 'nao') then
    return jsonb_build_object('ok', false, 'erro', 'dados');
  end if;
  zap := privado.whatsapp_limpo(dados ->> 'whatsapp');
  if zap is null then
    return jsonb_build_object('ok', false, 'erro', 'dados');
  end if;
  vai := (dados ->> 'resposta') = 'sim';
  acomp := vai and coalesce(btrim(dados ->> 'acompanhante_nome'), '') <> '';

  -- Trava o evento: lugares decididos numa fila só.
  select * into ev from public.eventos e where e.slug = dados ->> 'evento' and e.tipo = 'festa' for update;
  if not found or not ev.inscricoes_abertas or ev.data_inicio < now()
     or (ev.inscricoes_ate is not null and now() > ev.inscricoes_ate) then
    return jsonb_build_object('ok', false, 'erro', 'encerradas');
  end if;

  select * into antiga from public.inscricoes i where i.evento_id = ev.id and i.whatsapp = zap for update;

  if vai then
    select ev.capacidade - ev.reservados - coalesce(sum(i.pessoas), 0) into livres
      from public.inscricoes i
     where i.evento_id = ev.id and i.id is distinct from antiga.id and privado.inscricao_conta(i.status, i.confirmacao);
    if livres >= (case when acomp then 2 else 1 end) then
      situacao := 'inscrito';
    elsif ev.lista_espera then
      situacao := 'lista_espera';
    else
      return jsonb_build_object('ok', false, 'erro', 'lotado');
    end if;
  else
    situacao := 'inscrito';   -- "não vai" não conta lugar (inscricao_conta)
  end if;

  if antiga.id is null then
    insert into public.inscricoes (evento_id, nome, whatsapp, email, empresa, cargo, acompanhante, acompanhante_nome,
                                   origem, status, confirmacao)
    values (ev.id,
            privado.texto_validado(dados ->> 'nome', 3, 120, 'nome'),
            zap, null, null, null,
            acomp,
            case when acomp then privado.texto_validado(dados ->> 'acompanhante_nome', 3, 120, 'acompanhante_nome') end,
            'site-confraternizacao', situacao,
            case when vai then 'sim' else 'nao_vai' end)
    returning * into nova;
  else
    update public.inscricoes i set
      nome                    = privado.texto_validado(dados ->> 'nome', 3, 120, 'nome'),
      acompanhante            = acomp,
      acompanhante_nome       = case when acomp then privado.texto_validado(dados ->> 'acompanhante_nome', 3, 120, 'acompanhante_nome') end,
      acompanhante_checkin_em = case when acomp then i.acompanhante_checkin_em end,
      acompanhante_fralda_entregue_em = case when acomp then i.acompanhante_fralda_entregue_em end,
      status                  = situacao,
      confirmacao             = case when vai then 'sim' else 'nao_vai' end,
      envios                  = i.envios + 1
     where i.id = antiga.id
    returning * into nova;
  end if;

  insert into public.auditoria (quem, acao, alvo, detalhes)
  values (null, 'festa_resposta', nova.id::text,
          jsonb_build_object('evento', ev.id, 'resposta', dados ->> 'resposta', 'acompanhante', acomp,
                             'situacao', nova.status, 'envio', nova.envios));

  return jsonb_build_object('ok', true, 'situacao', case when vai then nova.status else 'nao_vai' end);
exception
  when check_violation or not_null_violation or invalid_text_representation then
    return jsonb_build_object('ok', false, 'erro', 'dados');
  when raise_exception then
    if sqlerrm = 'sem_vaga' then
      return jsonb_build_object('ok', false, 'erro', 'lotado');
    end if;
    raise;
end;
$$;

create or replace function public.festa_responder(dados jsonb)
returns jsonb
language sql volatile security invoker set search_path = ''
as $$ select privado.festa_responder(dados); $$;

-- ---------------------------------------------------------------------
-- Recepção: devolve também o tipo do evento
-- ---------------------------------------------------------------------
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
                                        'doacao_marca', e.doacao_marca, 'tipo', e.tipo),
           'expira_em', l.expira_em,
           'pessoas', coalesce((select jsonb_agg(privado.checkin_pessoa(i) order by lower(i.nome))
                                  from public.inscricoes i
                                 where i.evento_id = e.id and i.status <> 'cancelado'), '[]'::jsonb))
    into r
    from public.eventos e where e.id = l.evento_id;
  return r;
end;
$$;

-- ---------------------------------------------------------------------
-- Permissões
-- ---------------------------------------------------------------------
revoke execute on function privado.conferir_tipo_evento()   from public, anon, authenticated;
revoke execute on function privado.festa_responder(jsonb)   from public, anon, authenticated;
revoke execute on function public.festa_responder(jsonb)    from public, anon, authenticated;
grant  execute on function privado.festa_responder(jsonb)   to service_role;
grant  execute on function public.festa_responder(jsonb)    to service_role;
revoke execute on function privado.checkin_lista(text)      from public, anon, authenticated;
grant  execute on function privado.checkin_lista(text)      to service_role;
revoke execute on function privado.email_confirmacao_reservar(uuid, boolean) from public, anon, authenticated;
grant  execute on function privado.email_confirmacao_reservar(uuid, boolean) to service_role;
revoke execute on function privado.normalizar_inscricao()   from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- O evento
-- ---------------------------------------------------------------------
insert into public.eventos (slug, titulo, tipo, data_inicio, local, capacidade, reservados,
                            inscricoes_abertas, lista_espera, inscricoes_ate, mensagem_whatsapp)
values ('confraternizacao-2026', 'Confraternização Grupo GPM 2026', 'festa', '2026-12-21 12:00:00-03',
        'Casa 387 · Rua Professor Júlio Lohman, 387, Joá, Rio de Janeiro (RJ)', 45, 0,
        true, true, '2026-12-17 23:59:59-03', null)
on conflict (slug) do nothing;

-- Conferência:
-- select slug, tipo, capacidade, inscricoes_abertas, inscricoes_ate from public.eventos where slug = 'confraternizacao-2026';
