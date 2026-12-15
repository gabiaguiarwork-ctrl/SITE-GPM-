-- Testes da 0016 e 0017 (confraternização). Roda num Postgres de teste com 0001–0018 aplicadas.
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

select pg_temp.t('sim sem acompanhante (devolve id)',
  (privado.festa_responder('{"evento":"festa-teste","email":"x@exemplo.com","nome":"Ana Souza","whatsapp":"21999990001","resposta":"sim"}') ->> 'id') is not null);
select pg_temp.t('linha com e-mail, sem empresa/cargo, e-mail nao_enviado',
  exists (select 1 from public.inscricoes i join public.eventos e on e.id = i.evento_id
           where e.slug = 'festa-teste' and i.whatsapp = '21999990001' and i.email = 'x@exemplo.com' and i.empresa is null
             and i.cargo is null and i.email_confirmacao_status = 'nao_enviado' and i.confirmacao = 'sim'
             and i.origem = 'site-confraternizacao'));
select pg_temp.t('sem e-mail é recusado',
  privado.festa_responder('{"evento":"festa-teste","nome":"Zé Souza","whatsapp":"21999990008","resposta":"sim"}') ->> 'erro' = 'dados');
select pg_temp.t('e-mail inválido é recusado',
  privado.festa_responder('{"evento":"festa-teste","email":"semarroba","nome":"Zé Souza","whatsapp":"21999990008","resposta":"sim"}') ->> 'erro' = 'dados');
select pg_temp.t('sim com acompanhante (sem WhatsApp do acompanhante)',
  privado.festa_responder('{"evento":"festa-teste","email":"x@exemplo.com","nome":"Bruno Lima","whatsapp":"(21) 99999-0002","resposta":"sim","acompanhante_nome":"Carla Dias"}') ->> 'situacao' = 'inscrito');
select pg_temp.t('lotado vai para lista de espera',
  privado.festa_responder('{"evento":"festa-teste","email":"x@exemplo.com","nome":"Davi Rocha","whatsapp":"21999990003","resposta":"sim"}') ->> 'situacao' = 'lista_espera');
select pg_temp.t('mesmo WhatsApp de novo: bloqueado',
  privado.festa_responder('{"evento":"festa-teste","email":"x@exemplo.com","nome":"Ana Souza","whatsapp":"21999990001","resposta":"nao"}') ->> 'erro' = 'ja_inscrito');
select pg_temp.t('mesmo WhatsApp com 55 na frente: bloqueado',
  privado.festa_responder('{"evento":"festa-teste","email":"x@exemplo.com","nome":"Outra Pessoa","whatsapp":"+55 21 99999-0001","resposta":"sim"}') ->> 'erro' = 'ja_inscrito');
select pg_temp.t('bloqueio não altera a linha (1 linha, 1 envio, continua sim)',
  (select count(*) = 1 and max(envios) = 1 and bool_and(confirmacao = 'sim') from public.inscricoes where whatsapp = '21999990001'));
update public.inscricoes set status = 'cancelado' where whatsapp = '21999990001';
select pg_temp.t('cancelada pela equipe: pode responder de novo',
  privado.festa_responder('{"evento":"festa-teste","email":"novo@exemplo.com","nome":"Ana Souza","whatsapp":"21999990001","resposta":"sim"}') ->> 'ok' = 'true');
select pg_temp.t('reaproveita a linha cancelada (1 linha, ativa, e-mail novo)',
  (select count(*) = 1 and bool_and(status <> 'cancelado') and bool_and(email = 'novo@exemplo.com') from public.inscricoes where whatsapp = '21999990001'));
select pg_temp.t('depois de reativada, bloqueia de novo',
  privado.festa_responder('{"evento":"festa-teste","email":"x@exemplo.com","nome":"Ana Souza","whatsapp":"21999990001","resposta":"nao"}') ->> 'erro' = 'ja_inscrito');
select pg_temp.t('não vai: não conta lugar',
  privado.festa_responder('{"evento":"festa-teste","email":"x@exemplo.com","nome":"Eva Melo","whatsapp":"21999990006","resposta":"nao","acompanhante_nome":"Ignorado Silva"}') ->> 'situacao' = 'nao_vai');
select pg_temp.t('não vai ignora acompanhante',
  (select not acompanhante and acompanhante_nome is null from public.inscricoes where whatsapp = '21999990006'));
select pg_temp.t('prazo vencido: encerradas',
  privado.festa_responder('{"evento":"festa-fechada","email":"x@exemplo.com","nome":"Eva Melo","whatsapp":"21999990004","resposta":"sim"}') ->> 'erro' = 'encerradas');
select pg_temp.t('sem lista de espera: lotado',
  privado.festa_responder('{"evento":"festa-sem-espera","email":"x@exemplo.com","nome":"Eva Melo","whatsapp":"21999990004","resposta":"sim","acompanhante_nome":"Fábio Melo"}') ->> 'erro' = 'lotado');
select pg_temp.t('evento de encontro recusado na função da festa',
  privado.festa_responder('{"evento":"encontro-3","email":"x@exemplo.com","nome":"Eva Melo","whatsapp":"21999990004","resposta":"sim"}') ->> 'erro' = 'encerradas');
select pg_temp.t('WhatsApp inválido',
  privado.festa_responder('{"evento":"festa-teste","email":"x@exemplo.com","nome":"Eva Melo","whatsapp":"123","resposta":"sim"}') ->> 'erro' = 'dados');
select pg_temp.t('resposta inválida',
  privado.festa_responder('{"evento":"festa-teste","email":"x@exemplo.com","nome":"Eva Melo","whatsapp":"21999990005","resposta":"talvez"}') ->> 'erro' = 'dados');
select pg_temp.t('nome curto',
  privado.festa_responder('{"evento":"festa-teste","email":"x@exemplo.com","nome":"Ev","whatsapp":"21999990005","resposta":"nao"}') ->> 'erro' = 'dados');
select pg_temp.t('auditoria registrada (respostas e repetidas)',
  (select count(*) >= 4 from public.auditoria where acao = 'festa_resposta')
  and (select count(*) >= 2 from public.auditoria where acao = 'festa_repetida'));
select pg_temp.t('e-mail da festa recebe tipo e confirmação',
  (select (r -> 'evento' ->> 'tipo') = 'festa' and r ->> 'confirmacao' = 'sim'
     from (select privado.email_confirmacao_reservar((select id from public.inscricoes where whatsapp = '21999990001'), true) r) x));
-- inscrição de festa sem e-mail (pelo painel) fica sem_email
insert into public.inscricoes (evento_id, nome, whatsapp) select id, 'Painel Teste', '21999990007' from public.eventos where slug = 'festa-teste';
select pg_temp.t('festa sem e-mail fica sem_email',
  (select email_confirmacao_status = 'sem_email' from public.inscricoes where whatsapp = '21999990007'));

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
  privado.email_confirmacao_reservar((select id from public.inscricoes where whatsapp = '21999990007'), true) is null);

-- Permissões
select pg_temp.t('anon não executa festa_responder', not has_function_privilege('anon', 'public.festa_responder(jsonb)', 'execute'));
select pg_temp.t('authenticated não executa festa_responder', not has_function_privilege('authenticated', 'public.festa_responder(jsonb)', 'execute'));
select pg_temp.t('service_role executa festa_responder', has_function_privilege('service_role', 'public.festa_responder(jsonb)', 'execute'));
select pg_temp.t('limite aceita a ação festa', privado.permitir_envio(repeat('a', 32), 'festa', 5, 60));

select n, case when ok then 'ok' else 'FALHOU' end, nome from _r order by n;
select count(*) filter (where ok) || ' ok, ' || count(*) filter (where not ok) || ' falhas' as resultado from _r;
rollback;
