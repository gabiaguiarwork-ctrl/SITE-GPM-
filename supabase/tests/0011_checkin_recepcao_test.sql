-- =====================================================================
-- Teste da migration 0015 (check-in da recepção + fralda entregue + limite de envios)
-- Rodar no SQL Editor DEPOIS da 0015. Cria dados de teste, confere e APAGA tudo no fim.
-- Resultado: uma tabela em que todas as linhas devem ter ok = true.
--
-- Usuários: …15e1 aluno completo · …15e4 admin
-- Evento de teste: slug 'teste-checkin' (apagado no fim, com as inscrições e os links).
-- =====================================================================
select set_config('request.jwt.claims', '{}', false);
reset role;
delete from public.auditoria where acao in ('checkin_recepcao', 'criar_link_checkin', 'revogar_link_checkin')
   and (detalhes ->> 'evento' = '00000000-0000-4000-8000-0000000015e0' or quem = '00000000-0000-4000-8000-0000000015e4');
delete from public.inscricoes where evento_id in ('00000000-0000-4000-8000-0000000015e0', '00000000-0000-4000-8000-0000000015e9');
delete from public.eventos where slug in ('teste-checkin', 'teste-checkin-velho');
delete from auth.users where email like 'teste-rls15-%@exemplo.invalid';
delete from privado.limites_envio where chave = 'teste-0015-limite-envios';

drop table if exists pg_temp._r;
create temp table _r (quando timestamptz not null default clock_timestamp(), teste text, esperado text, obtido text);
drop table if exists pg_temp._tok;
create temp table _tok (nome text primary key, valor text);
grant all on _r, _tok to authenticated, anon, service_role;

insert into auth.users (instance_id, id, aud, role, email, raw_user_meta_data, email_confirmed_at) values
  ('00000000-0000-0000-0000-000000000000', '00000000-0000-4000-8000-0000000015e1', 'authenticated', 'authenticated', 'teste-rls15-aluno@exemplo.invalid',
   '{"nome":"Aluna","sobrenome":"Quinze","whatsapp":"21999990000","cpf":"52998224725","empresa":"Empresa","cargo":"Cargo"}', now()),
  ('00000000-0000-0000-0000-000000000000', '00000000-0000-4000-8000-0000000015e4', 'authenticated', 'authenticated', 'teste-rls15-admin@exemplo.invalid',
   '{"nome":"Admin"}', now());
update public.profiles set aceite_privacidade_em = now(), aceite_privacidade_versao = '2026-11' where id::text like '00000000-0000-4000-8000-0000000015e%';
update public.profiles set role = 'admin' where id = '00000000-0000-4000-8000-0000000015e4';

insert into public.eventos (id, slug, titulo, data_inicio, local, capacidade, reservados, inscricoes_abertas, lista_espera)
values ('00000000-0000-4000-8000-0000000015e0', 'teste-checkin', 'TESTE Check-in', now() + interval '1 day', 'Auditório de teste', 10, 0, true, true),
       ('00000000-0000-4000-8000-0000000015e9', 'teste-checkin-velho', 'TESTE Velho', now() - interval '3 days', 'Auditório de teste', 10, 0, false, false);
insert into public.inscricoes (id, evento_id, nome, whatsapp, email, empresa, cargo, doacao_tamanho, acompanhante, acompanhante_nome, acompanhante_whatsapp, acompanhante_doacao_tamanho)
values ('00000000-0000-4000-8000-0000000015a1', '00000000-0000-4000-8000-0000000015e0', 'Ana Teste', '21999991501', 'ana@exemplo.invalid', 'ACME', 'C', 'P', true, 'Beto Teste', '21999991502', 'M'),
       ('00000000-0000-4000-8000-0000000015a2', '00000000-0000-4000-8000-0000000015e0', 'Caio Teste', '21999991503', 'caio@exemplo.invalid', 'ACME', 'C', 'G', false, null, null, null);
insert into public.inscricoes (id, evento_id, nome, whatsapp, email, empresa, cargo, status)
values ('00000000-0000-4000-8000-0000000015a3', '00000000-0000-4000-8000-0000000015e0', 'Dora Cancelada', '21999991504', 'dora@exemplo.invalid', 'ACME', 'C', 'cancelado'),
       ('00000000-0000-4000-8000-0000000015a9', '00000000-0000-4000-8000-0000000015e9', 'Eva Outro Evento', '21999991505', 'eva@exemplo.invalid', 'ACME', 'C', 'inscrito');

-- 1) Limite de envios aceita as ações novas (a função "avaliacao" da 0014 dependia disso)
set role service_role;
insert into _r (teste, esperado, obtido)
select 'limite de envios aceita avaliacao_avaliacao, avaliacao_pre_inscricao e checkin', 'true|true|true',
       public.permitir_envio('teste-0015-limite-envios', 'avaliacao_avaliacao', 80, 600)::text || '|' ||
       public.permitir_envio('teste-0015-limite-envios', 'avaliacao_pre_inscricao', 80, 600)::text || '|' ||
       public.permitir_envio('teste-0015-limite-envios', 'checkin', 80, 600)::text;
reset role;

-- 2) Admin: sem MFA não cria link; com MFA cria (token aparece uma vez; no banco só o hash)
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000015e4","role":"authenticated","aal":"aal1"}', false);
set role authenticated;
do $$ begin
  begin
    perform public.admin_checkin_link_criar('00000000-0000-4000-8000-0000000015e0', 'Recepção');
    insert into _r values (default, 'admin sem MFA não cria link', 'acesso negado', 'criou');
  exception when insufficient_privilege then insert into _r values (default, 'admin sem MFA não cria link', 'acesso negado', 'acesso negado'); end;
end $$;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000015e4","role":"authenticated","aal":"aal2"}', false);
insert into _tok select 'bom', public.admin_checkin_link_criar('00000000-0000-4000-8000-0000000015e0', 'Recepção 1') ->> 'token';
insert into _tok select 'revogado', public.admin_checkin_link_criar('00000000-0000-4000-8000-0000000015e0', 'Recepção 2') ->> 'token';
do $$ begin
  begin
    perform public.admin_checkin_link_criar('00000000-0000-4000-8000-0000000015e9', 'Velho');
    insert into _r values (default, 'não cria link de evento que já terminou', 'recusado', 'criou');
  exception when others then insert into _r values (default, 'não cria link de evento que já terminou', 'recusado', 'recusado'); end;
end $$;
insert into _r (teste, esperado, obtido)
select 'admin com MFA vê os links (sem o token)', '2|0',
       (select count(*)::text from public.checkin_links where evento_id = '00000000-0000-4000-8000-0000000015e0') || '|' ||
       (select count(*)::text from public.checkin_links l join _tok t on l.token_hash = t.valor);
select public.admin_checkin_link_revogar((select id from public.checkin_links where rotulo = 'Recepção 2' and evento_id = '00000000-0000-4000-8000-0000000015e0'));
do $$ begin
  begin
    update public.checkin_links set revogado_em = null where evento_id = '00000000-0000-4000-8000-0000000015e0';
    insert into _r values (default, 'admin não altera link direto (só pelas funções)', 'sem permissão', 'alterou');
  exception when insufficient_privilege then insert into _r values (default, 'admin não altera link direto (só pelas funções)', 'sem permissão', 'sem permissão'); end;
end $$;
reset role;
insert into _r (teste, esperado, obtido)
select 'token com 43 caracteres; no banco, só o hash', '43|1',
       (select char_length(valor)::text from _tok where nome = 'bom') || '|' ||
       (select count(*)::text from public.checkin_links l join _tok t on t.nome = 'bom'
         and l.token_hash = encode(extensions.digest(convert_to(t.valor, 'UTF8'), 'sha256'), 'hex'));

-- 3) Recepção (Edge Function, service_role)
set role service_role;
insert into _r (teste, esperado, obtido)
select 'lista: só o evento do link, sem cancelados', 'true|Ana Teste,Caio Teste',
       (r ->> 'ok') || '|' || (select string_agg(p ->> 'nome', ',' order by p ->> 'nome') from jsonb_array_elements(r -> 'pessoas') p)
  from (select public.checkin_lista((select valor from _tok where nome = 'bom')) r) x;
insert into _r (teste, esperado, obtido)
select 'lista não traz e-mail nem WhatsApp completo', 'false|false|1501',
       (p ? 'email')::text || '|' || (p ? 'whatsapp')::text || '|' || (p ->> 'whatsapp_final')
  from (select p from jsonb_array_elements(public.checkin_lista((select valor from _tok where nome = 'bom')) -> 'pessoas') p
         where p ->> 'nome' = 'Ana Teste') x;
insert into _r (teste, esperado, obtido)
select 'link revogado, token errado ou vazio: {ok:false}', 'false|false|false',
       (public.checkin_lista((select valor from _tok where nome = 'revogado')) ->> 'ok') || '|' ||
       (public.checkin_lista('AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA') ->> 'ok') || '|' ||
       (public.checkin_lista('') ->> 'ok');
insert into _r (teste, esperado, obtido)
select 'marca chegada e fralda (titular e acompanhante)', 'true|true|true|true',
       (public.checkin_marcar((select valor from _tok where nome = 'bom'), '00000000-0000-4000-8000-0000000015a1', 'checkin_em', true) ->> 'ok') || '|' ||
       (public.checkin_marcar((select valor from _tok where nome = 'bom'), '00000000-0000-4000-8000-0000000015a1', 'fralda_entregue_em', true) ->> 'ok') || '|' ||
       (public.checkin_marcar((select valor from _tok where nome = 'bom'), '00000000-0000-4000-8000-0000000015a1', 'acompanhante_checkin_em', true) ->> 'ok') || '|' ||
       (public.checkin_marcar((select valor from _tok where nome = 'bom'), '00000000-0000-4000-8000-0000000015a1', 'acompanhante_fralda_entregue_em', true) ->> 'ok');
insert into _r (teste, esperado, obtido)
select 'desmarca a fralda do acompanhante', 'true|null',
       (r ->> 'ok') || '|' || coalesce(r -> 'pessoa' ->> 'acompanhante_fralda_entregue_em', 'null')
  from (select public.checkin_marcar((select valor from _tok where nome = 'bom'), '00000000-0000-4000-8000-0000000015a1', 'acompanhante_fralda_entregue_em', false) r) x;
insert into _r (teste, esperado, obtido)
select 'recusa: acompanhante de quem não tem, cancelado, outro evento, campo inválido, link revogado', 'dados|dados|dados|dados|false',
       (public.checkin_marcar((select valor from _tok where nome = 'bom'), '00000000-0000-4000-8000-0000000015a2', 'acompanhante_checkin_em', true) ->> 'erro') || '|' ||
       (public.checkin_marcar((select valor from _tok where nome = 'bom'), '00000000-0000-4000-8000-0000000015a3', 'checkin_em', true) ->> 'erro') || '|' ||
       (public.checkin_marcar((select valor from _tok where nome = 'bom'), '00000000-0000-4000-8000-0000000015a9', 'checkin_em', true) ->> 'erro') || '|' ||
       (public.checkin_marcar((select valor from _tok where nome = 'bom'), '00000000-0000-4000-8000-0000000015a1', 'email', true) ->> 'erro') || '|' ||
       (public.checkin_marcar((select valor from _tok where nome = 'revogado'), '00000000-0000-4000-8000-0000000015a1', 'checkin_em', false) ->> 'ok');
reset role;
insert into _r (teste, esperado, obtido)
select 'gravado na inscrição', 'sim|sim|sim|não',
       (select case when checkin_em is not null then 'sim' else 'não' end || '|' ||
               case when fralda_entregue_em is not null then 'sim' else 'não' end || '|' ||
               case when acompanhante_checkin_em is not null then 'sim' else 'não' end || '|' ||
               case when acompanhante_fralda_entregue_em is not null then 'sim' else 'não' end
          from public.inscricoes where id = '00000000-0000-4000-8000-0000000015a1');
insert into _r (teste, esperado, obtido)
select 'cada marcação vai para a auditoria', '5', count(*)::text from public.auditoria
 where acao = 'checkin_recepcao' and detalhes ->> 'evento' = '00000000-0000-4000-8000-0000000015e0';
insert into _r (teste, esperado, obtido)
select 'outro evento e cancelado não foram tocados', '0',
       count(*)::text from public.inscricoes
 where id in ('00000000-0000-4000-8000-0000000015a3', '00000000-0000-4000-8000-0000000015a9') and checkin_em is not null;

-- Tirar o acompanhante limpa a fralda dele (e a regra do banco segura)
update public.inscricoes set acompanhante_fralda_entregue_em = now() where id = '00000000-0000-4000-8000-0000000015a1';
update public.inscricoes set acompanhante = false where id = '00000000-0000-4000-8000-0000000015a1';
insert into _r (teste, esperado, obtido)
select 'sem acompanhante, a fralda do acompanhante fica vazia', 'null',
       coalesce((select acompanhante_fralda_entregue_em::text from public.inscricoes where id = '00000000-0000-4000-8000-0000000015a1'), 'null');

-- 4) Anônimo e aluno: nada
select set_config('request.jwt.claims', '{"role":"anon"}', false);
set role anon;
do $$ begin
  begin
    perform public.checkin_lista((select valor from _tok where nome = 'bom'));
    insert into _r values (default, 'anon não chama a lista direto (só pela Edge Function)', 'sem permissão', 'executou');
  exception when insufficient_privilege then insert into _r values (default, 'anon não chama a lista direto (só pela Edge Function)', 'sem permissão', 'sem permissão'); end;
  begin
    perform 1 from public.checkin_links limit 1;
    insert into _r values (default, 'anon não lê os links', 'sem permissão', 'leu');
  exception when insufficient_privilege then insert into _r values (default, 'anon não lê os links', 'sem permissão', 'sem permissão'); end;
  begin
    perform * from public.evento_publico('nao-existe');
    insert into _r values (default, 'anon continua executando public.evento_publico (inscrição pública)', 'executa', 'executa');
  exception when insufficient_privilege then insert into _r values (default, 'anon continua executando public.evento_publico (inscrição pública)', 'executa', 'sem permissão'); end;
end $$;
reset role;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000015e1","role":"authenticated","aal":"aal1"}', false);
set role authenticated;
insert into _r (teste, esperado, obtido)
select 'aluno não vê links', '0', count(*)::text from public.checkin_links where evento_id = '00000000-0000-4000-8000-0000000015e0';
do $$ begin
  begin
    perform public.checkin_marcar((select valor from _tok where nome = 'bom'), '00000000-0000-4000-8000-0000000015a2', 'checkin_em', true);
    insert into _r values (default, 'aluno não marca direto', 'sem permissão', 'marcou');
  exception when insufficient_privilege then insert into _r values (default, 'aluno não marca direto', 'sem permissão', 'sem permissão'); end;
  begin
    perform public.admin_checkin_link_criar('00000000-0000-4000-8000-0000000015e0', 'x');
    insert into _r values (default, 'aluno não cria link', 'acesso negado', 'criou');
  exception when insufficient_privilege then insert into _r values (default, 'aluno não cria link', 'acesso negado', 'acesso negado'); end;
end $$;
reset role;

-- Resultado e limpeza
select set_config('request.jwt.claims', '{}', false);
create temp table _resultado as select teste, esperado, obtido, esperado = obtido as ok from _r order by quando;
delete from public.auditoria where acao in ('checkin_recepcao', 'criar_link_checkin', 'revogar_link_checkin')
   and (detalhes ->> 'evento' = '00000000-0000-4000-8000-0000000015e0' or quem = '00000000-0000-4000-8000-0000000015e4');
delete from public.inscricoes where evento_id in ('00000000-0000-4000-8000-0000000015e0', '00000000-0000-4000-8000-0000000015e9');
delete from public.eventos where slug in ('teste-checkin', 'teste-checkin-velho');
delete from auth.users where email like 'teste-rls15-%@exemplo.invalid';
delete from privado.limites_envio where chave = 'teste-0015-limite-envios';
select * from _resultado;
