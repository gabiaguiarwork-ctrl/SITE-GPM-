-- =====================================================================
-- 0017 · Confraternização: uma resposta por WhatsApp + e-mail de confirmação
-- Rodar DEPOIS da 0016.
--
-- O que muda
-- - festa_responder passa a exigir e-mail e NÃO atualiza mais: se o WhatsApp já
--   respondeu a esse evento, devolve {ok:false, erro:'ja_inscrito'} (mudança só pelo
--   painel, com a equipe). Devolve o id da inscrição para a Edge Function mandar o e-mail.
-- - email_confirmacao_reservar devolve também o tipo do evento e a confirmação
--   ('sim' / 'nao_vai'), para o modelo de e-mail da festa.
-- Pode rodar de novo sem erro.
-- =====================================================================

create or replace function privado.festa_responder(dados jsonb)
returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  ev       public.eventos;
  nova     public.inscricoes;
  zap      text;
  mail     text;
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
  mail := lower(btrim(coalesce(dados ->> 'email', '')));
  if zap is null or char_length(mail) > 254 or mail !~ '^[^\s@]{1,64}@[^\s@]{1,190}\.[^\s@]{2,}$' then
    return jsonb_build_object('ok', false, 'erro', 'dados');
  end if;
  vai := (dados ->> 'resposta') = 'sim';
  acomp := vai and coalesce(btrim(dados ->> 'acompanhante_nome'), '') <> '';

  -- Trava o evento: lugares e repetidos decididos numa fila só.
  select * into ev from public.eventos e where e.slug = dados ->> 'evento' and e.tipo = 'festa' for update;
  if not found or not ev.inscricoes_abertas or ev.data_inicio < now()
     or (ev.inscricoes_ate is not null and now() > ev.inscricoes_ate) then
    return jsonb_build_object('ok', false, 'erro', 'encerradas');
  end if;

  -- Uma resposta por WhatsApp.
  if exists (select 1 from public.inscricoes i where i.evento_id = ev.id and i.whatsapp = zap) then
    insert into public.auditoria (quem, acao, alvo, detalhes)
    values (null, 'festa_repetida', ev.id::text, jsonb_build_object('evento', ev.id));
    return jsonb_build_object('ok', false, 'erro', 'ja_inscrito');
  end if;

  if vai then
    select ev.capacidade - ev.reservados - coalesce(sum(i.pessoas), 0) into livres
      from public.inscricoes i
     where i.evento_id = ev.id and privado.inscricao_conta(i.status, i.confirmacao);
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

  insert into public.inscricoes (evento_id, nome, whatsapp, email, empresa, cargo, acompanhante, acompanhante_nome,
                                 origem, status, confirmacao)
  values (ev.id,
          privado.texto_validado(dados ->> 'nome', 3, 120, 'nome'),
          zap, mail, null, null,
          acomp,
          case when acomp then privado.texto_validado(dados ->> 'acompanhante_nome', 3, 120, 'acompanhante_nome') end,
          'site-confraternizacao', situacao,
          case when vai then 'sim' else 'nao_vai' end)
  returning * into nova;

  insert into public.auditoria (quem, acao, alvo, detalhes)
  values (null, 'festa_resposta', nova.id::text,
          jsonb_build_object('evento', ev.id, 'resposta', dados ->> 'resposta', 'acompanhante', acomp, 'situacao', nova.status));

  return jsonb_build_object('ok', true, 'id', nova.id, 'situacao', case when vai then nova.status else 'nao_vai' end);
exception
  when unique_violation then
    return jsonb_build_object('ok', false, 'erro', 'ja_inscrito');
  when check_violation or not_null_violation or invalid_text_representation then
    return jsonb_build_object('ok', false, 'erro', 'dados');
  when raise_exception then
    if sqlerrm = 'sem_vaga' then
      return jsonb_build_object('ok', false, 'erro', 'lotado');
    end if;
    raise;
end;
$$;

-- E-mail de confirmação: + tipo do evento e confirmação (igual à 0016 no resto).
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
    'confirmacao', i.confirmacao,
    'acompanhante_nome', case when i.acompanhante then i.acompanhante_nome end,
    'tamanhos', case when i.status = 'inscrito'
                     then to_jsonb(array_remove(array[i.doacao_tamanho, case when i.acompanhante then i.acompanhante_doacao_tamanho end], null))
                     else '[]'::jsonb end,
    'evento', jsonb_build_object('slug', e.slug, 'titulo', e.titulo, 'tipo', e.tipo, 'data_inicio', e.data_inicio, 'data_fim', e.data_fim,
                                 'local', e.local, 'doacao_marca', e.doacao_marca));
end;
$$;

revoke execute on function privado.festa_responder(jsonb) from public, anon, authenticated;
grant  execute on function privado.festa_responder(jsonb) to service_role;
revoke execute on function privado.email_confirmacao_reservar(uuid, boolean) from public, anon, authenticated;
grant  execute on function privado.email_confirmacao_reservar(uuid, boolean) to service_role;

select 'ok: 0017 aplicada' as resultado;
