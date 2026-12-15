-- =====================================================================
-- 0018 · Confraternização: inscrição cancelada não bloqueia nova resposta
-- Rodar DEPOIS da 0017.
--
-- Antes: "uma resposta por WhatsApp" contava também as inscrições canceladas pela
-- equipe, e a pessoa ficava presa em "já respondeu". Agora só inscrição ativa bloqueia;
-- se houver uma cancelada do mesmo WhatsApp, a nova resposta reaproveita essa linha.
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
  antiga   public.inscricoes;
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

  -- Uma resposta por WhatsApp (inscrição cancelada pela equipe não conta: a pessoa pode responder de novo).
  if exists (select 1 from public.inscricoes i where i.evento_id = ev.id and i.whatsapp = zap and i.status <> 'cancelado') then
    insert into public.auditoria (quem, acao, alvo, detalhes)
    values (null, 'festa_repetida', ev.id::text, jsonb_build_object('evento', ev.id));
    return jsonb_build_object('ok', false, 'erro', 'ja_inscrito');
  end if;

  select * into antiga from public.inscricoes i
   where i.evento_id = ev.id and i.whatsapp = zap and i.status = 'cancelado'
   order by i.atualizado_em desc limit 1 for update;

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

  if antiga.id is null then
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
  else
    -- Reaproveita a linha cancelada (uma linha por WhatsApp no evento).
    update public.inscricoes i set
      nome = privado.texto_validado(dados ->> 'nome', 3, 120, 'nome'),
      email = mail, acompanhante = acomp,
      acompanhante_nome = case when acomp then privado.texto_validado(dados ->> 'acompanhante_nome', 3, 120, 'acompanhante_nome') end,
      status = situacao, confirmacao = case when vai then 'sim' else 'nao_vai' end,
      checkin_em = null, acompanhante_checkin_em = null,
      email_confirmacao_em = null, envios = i.envios + 1
     where i.id = antiga.id
    returning * into nova;
  end if;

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

revoke execute on function privado.festa_responder(jsonb) from public, anon, authenticated;
grant  execute on function privado.festa_responder(jsonb) to service_role;

select 'ok: 0018 aplicada' as resultado;
