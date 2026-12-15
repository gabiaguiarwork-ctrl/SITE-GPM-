-- Testes da 0016 (confraternização). Roda num Postgres de teste com 0001–0016 aplicadas.
-- Tudo dentro de uma transação desfeita no fim.
begin;
set local client_min_messages = warning;

create temp table _r (n serial, nome text, ok boolean);
create or replace function pg_temp.t(nome text, ok boolean) returns void language sql as
$$ insert into _r (nome, ok) values (nome, coalesce(ok, false)); $$;

-- evento pequeno para testar lotação
insert into public.eventos (slug, titulo, tipo, data_inicio, capacidade, reservados, inscricoes_abertas, lista_espera, inscricoes_ate)
values ('festa-teste', 'Festa teste', 'festa', now() + interval '5 days', 3, 0, true, true, now() + interval '2 days'),
       ('festa-fechada', 'Festa fechada', 'festa', now() + interval '5 days', 10, 0, true, false, now() - interval '1 minute'),
       ('festa-sem-espera', 'Festa sem espera', 'festa', now() + interval '5 days', 1, 0, true, false, null);

select pg_temp.t('evento real criado',
  exists (select 1 from public.eventos where slug = 'confraternizacao-2026' and tipo = 'festa' and capacidade = 45
          and inscricoes_ate = '2026-12-17 23:59:59-03'));

select pg_temp.t('sim sem acompanhante',
  privado.festa_responder('{"evento":"festa-teste","nome":"Ana Souza","whatsapp":"21999990001","resposta":"sim"}') = '{"ok":true,"situacao":"inscrito"}');
select pg_temp.t('linha sem e-mail/empresa e status sem_email',
  exists (select 1 from public.inscricoes i join public.eventos e on e.id = i.evento_id
           where e.slug = 'festa-teste' and i.whatsapp = '21999990001' and i.email is null and i.empresa is null
             and i.cargo is null and i.email_confirmacao_status = 'sem_email' and i.confirmacao = 'sim'
             and i.origem = 'site-confraternizacao'));
select pg_temp.t('sim com acompanhante (sem WhatsApp do acompanhante)',
  privado.festa_responder('{"evento":"festa-teste","nome":"Bruno Lima","whatsapp":"(21) 99999-0002","resposta":"sim","acompanhante_nome":"Carla Dias"}') ->> 'situacao' = 'inscrito');
select pg_temp.t('lotado vai para lista de espera',
  privado.festa_responder('{"evento":"festa-teste","nome":"Davi Rocha","whatsapp":"21999990003","resposta":"sim"}') ->> 'situacao' = 'lista_espera');
select pg_temp.t('não vai: não conta lugar',
  privado.festa_responder('{"evento":"festa-teste","nome":"Ana Souza","whatsapp":"21999990001","resposta":"nao"}') ->> 'situacao' = 'nao_vai');
select pg_temp.t('mesmo WhatsApp atualiza (1 linha, 2 envios)',
  (select count(*) = 1 and max(envios) = 2 from public.inscricoes where whatsapp = '21999990001'));
select pg_temp.t('lugar liberado: lista de espera reenviando entra',
  privado.festa_responder('{"evento":"festa-teste","nome":"Davi Rocha","whatsapp":"21999990003","resposta":"sim"}') ->> 'situacao' = 'inscrito');
select pg_temp.t('tirar acompanhante: resposta ok',
  privado.festa_responder('{"evento":"festa-teste","nome":"Bruno Lima","whatsapp":"21999990002","resposta":"sim"}') ->> 'ok' = 'true');
select pg_temp.t('tirar acompanhante limpa o nome',
  (select acompanhante_nome is null and not acompanhante from public.inscricoes where whatsapp = '21999990002'));
select pg_temp.t('prazo vencido: encerradas',
  privado.festa_responder('{"evento":"festa-fechada","nome":"Eva Melo","whatsapp":"21999990004","resposta":"sim"}') ->> 'erro' = 'encerradas');
select pg_temp.t('sem lista de espera: lotado',
  privado.festa_responder('{"evento":"festa-sem-espera","nome":"Eva Melo","whatsapp":"21999990004","resposta":"sim","acompanhante_nome":"Fábio Melo"}') ->> 'erro' = 'lotado');
select pg_temp.t('evento de encontro recusado na função da festa',
  privado.festa_responder('{"evento":"encontro-3","nome":"Eva Melo","whatsapp":"21999990004","resposta":"sim"}') ->> 'erro' = 'encerradas');
select pg_temp.t('WhatsApp inválido',
  privado.festa_responder('{"evento":"festa-teste","nome":"Eva Melo","whatsapp":"123","resposta":"sim"}') ->> 'erro' = 'dados');
select pg_temp.t('resposta inválida',
  privado.festa_responder('{"evento":"festa-teste","nome":"Eva Melo","whatsapp":"21999990005","resposta":"talvez"}') ->> 'erro' = 'dados');
select pg_temp.t('nome curto',
  privado.festa_responder('{"evento":"festa-teste","nome":"Ev","whatsapp":"21999990005","resposta":"nao"}') ->> 'erro' = 'dados');
select pg_temp.t('auditoria registrada',
  (select count(*) >= 6 from public.auditoria where acao = 'festa_resposta'));

-- Encontro continua exigindo os campos
do $$
begin
  insert into public.inscricoes (evento_id, nome, whatsapp, email, empresa, cargo)
  select id, 'Teste Encontro', '21999990009', null, 'Empresa', 'Cargo' from public.eventos where slug = 'encontro-3';
  perform pg_temp.t('encontro sem e-mail recusado', false);
exception when check_violation then
  perform pg_temp.t('encontro sem e-mail recusado', true);
end $$;
select pg_temp.t('inscrição do encontro pela função antiga continua funcionando',
  (select privado.gravar_inscricao(jsonb_build_object('evento','encontro-3','nome','Gil Prado','whatsapp','21999990010',
     'email','gil@exemplo.com','empresa','X','cargo','Y','consentimento',true,'doacao_tamanho','P'), 'teste', false) ->> 'ok') = 'true');
select pg_temp.t('encontro mantém status de e-mail nao_enviado',
  (select email_confirmacao_status = 'nao_enviado' from public.inscricoes where whatsapp = '21999990010'));
select pg_temp.t('reserva de e-mail ignora quem não tem e-mail',
  privado.email_confirmacao_reservar((select id from public.inscricoes where whatsapp = '21999990002'), true) is null);

-- Permissões
select pg_temp.t('anon não executa festa_responder', not has_function_privilege('anon', 'public.festa_responder(jsonb)', 'execute'));
select pg_temp.t('authenticated não executa festa_responder', not has_function_privilege('authenticated', 'public.festa_responder(jsonb)', 'execute'));
select pg_temp.t('service_role executa festa_responder', has_function_privilege('service_role', 'public.festa_responder(jsonb)', 'execute'));
select pg_temp.t('limite aceita a ação festa', privado.permitir_envio(repeat('a', 32), 'festa', 5, 60));

select n, case when ok then 'ok' else 'FALHOU' end, nome from _r order by n;
select count(*) filter (where ok) || ' ok, ' || count(*) filter (where not ok) || ' falhas' as resultado from _r;
rollback;
