-- =====================================================================
-- Teste da migration 0014 (avaliação das aulas + pré-inscrição)
-- Rodar no SQL Editor DEPOIS da 0014. Cria dados de teste, confere e APAGA tudo no fim.
-- Resultado: uma tabela em que todas as linhas devem ter ok = true.
--
-- Usuários: …e1 aluno completo · …e4 admin
-- Dados de teste: ciclo '1999' (avaliação) e '1998' (pré-inscrição), apagados no fim.
-- =====================================================================
select set_config('request.jwt.claims', '{}', false);
reset role;
delete from public.avaliacoes_academia where ciclo = '1999';
delete from public.pre_inscricoes where ciclo = '1998';
delete from public.auditoria where acao like 'exportar_%' and quem = '00000000-0000-4000-8000-0000000014e4';
delete from auth.users where email like 'teste-rls14-%@exemplo.invalid';

drop table if exists pg_temp._r;
create temp table _r (quando timestamptz not null default clock_timestamp(), teste text, esperado text, obtido text);
grant all on _r to authenticated, anon, service_role;

insert into auth.users (instance_id, id, aud, role, email, raw_user_meta_data, email_confirmed_at) values
  ('00000000-0000-0000-0000-000000000000', '00000000-0000-4000-8000-0000000014e1', 'authenticated', 'authenticated', 'teste-rls14-aluno@exemplo.invalid',
   '{"nome":"Aluna","sobrenome":"Catorze","whatsapp":"21999990000","cpf":"52998224725","empresa":"Empresa","cargo":"Cargo"}', now()),
  ('00000000-0000-0000-0000-000000000000', '00000000-0000-4000-8000-0000000014e4', 'authenticated', 'authenticated', 'teste-rls14-admin@exemplo.invalid',
   '{"nome":"Admin"}', now());
update public.profiles set aceite_privacidade_em = now(), aceite_privacidade_versao = '2026-11' where id::text like '00000000-0000-4000-8000-0000000014e%';
update public.profiles set role = 'admin' where id = '00000000-0000-4000-8000-0000000014e4';

-- 1) service_role (Edge Function) grava
set role service_role;
insert into _r (teste, esperado, obtido)
select 'avaliação completa é gravada', 'true', (public.avaliacao_registrar('{"ciclo":"1999","nota_aula1":9,"nota_aula2":7,"nota_aula3":10,"nota_nps":9,"comentario":"Ótimo"}') ->> 'ok');
insert into _r (teste, esperado, obtido)
select '"não participei" anula a nota daquela aula', 'true', (public.avaliacao_registrar('{"ciclo":"1999","nota_aula1":8,"nota_aula2":5,"nao_participou":[2,"9","x"],"nota_nps":6}') ->> 'ok');
insert into _r (teste, esperado, obtido)
select 'avaliação sem nota da Academia é recusada', 'dados', (public.avaliacao_registrar('{"ciclo":"1999","nota_aula1":8}') ->> 'erro');
insert into _r (teste, esperado, obtido)
select 'nota fora de 0 a 10 é recusada', 'dados', (public.avaliacao_registrar('{"ciclo":"1999","nota_nps":11}') ->> 'erro');
insert into _r (teste, esperado, obtido)
select 'pré-inscrição é gravada', 'true', (public.pre_inscricao_registrar('{"ciclo":"1998","nome":"Maria Teste","whatsapp":"21999990011","email":"Maria@Exemplo.com","empresa":"ACME","consentimento":true}') ->> 'ok');
insert into _r (teste, esperado, obtido)
select 'pré-inscrição repetida (mesmo WhatsApp) atualiza', 'true', (public.pre_inscricao_registrar('{"ciclo":"1998","nome":"Maria Teste Silva","whatsapp":"21999990011","email":"maria2@exemplo.com","consentimento":true}') ->> 'ok');
insert into _r (teste, esperado, obtido)
select 'pré-inscrição sem consentimento é recusada', 'dados', (public.pre_inscricao_registrar('{"ciclo":"1998","nome":"Joao Teste","whatsapp":"21999990012","email":"j@exemplo.com"}') ->> 'erro');
insert into _r (teste, esperado, obtido)
select 'pré-inscrição com WhatsApp inválido é recusada', 'dados', (public.pre_inscricao_registrar('{"ciclo":"1998","nome":"Joao Teste","whatsapp":"123","email":"j@exemplo.com","consentimento":true}') ->> 'erro');
reset role;

insert into _r (teste, esperado, obtido)
select 'avaliações gravadas e aula 2 sem nota quando "não participei"', '2|null|{2}',
       (select count(*)::text from public.avaliacoes_academia where ciclo = '1999') || '|' ||
       (select coalesce(nota_aula2::text, 'null') || '|' || nao_participou::text from public.avaliacoes_academia where ciclo = '1999' and nota_nps = 6);
insert into _r (teste, esperado, obtido)
select 'pré-inscrição repetida vira uma linha com 2 envios e dados novos', '1|2|maria2@exemplo.com|ACME',
       (select count(*)::text from public.pre_inscricoes where ciclo = '1998') || '|' ||
       (select envios::text || '|' || email || '|' || coalesce(empresa, '') from public.pre_inscricoes where ciclo = '1998');

-- 2) Anônimo e aluno: não leem nem gravam
select set_config('request.jwt.claims', '{"role":"anon"}', false);
set role anon;
do $$ begin
  begin
    perform 1 from public.pre_inscricoes limit 1;
    insert into _r values (default, 'anon não lê pré-inscrições', 'sem permissão', 'leu');
  exception when insufficient_privilege then insert into _r values (default, 'anon não lê pré-inscrições', 'sem permissão', 'sem permissão'); end;
  begin
    perform public.avaliacao_registrar('{"ciclo":"1999","nota_nps":10}');
    insert into _r values (default, 'anon não grava avaliação direto (só pela Edge Function)', 'sem permissão', 'gravou');
  exception when insufficient_privilege then insert into _r values (default, 'anon não grava avaliação direto (só pela Edge Function)', 'sem permissão', 'sem permissão'); end;
  begin
    perform * from public.evento_publico('nao-existe');
    insert into _r values (default, 'anon continua executando public.evento_publico (inscrição pública)', 'executa', 'executa');
  exception when insufficient_privilege then insert into _r values (default, 'anon continua executando public.evento_publico (inscrição pública)', 'executa', 'sem permissão'); end;
end $$;
reset role;

select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000014e1","role":"authenticated","aal":"aal1"}', false);
set role authenticated;
insert into _r (teste, esperado, obtido)
select 'aluno não vê avaliações nem pré-inscrições', '0|0',
       (select count(*)::text from public.avaliacoes_academia where ciclo = '1999') || '|' || (select count(*)::text from public.pre_inscricoes where ciclo = '1998');
do $$ begin
  begin
    perform public.pre_inscricao_registrar('{"ciclo":"1998","nome":"Aluna Catorze","whatsapp":"21999990013","email":"a@exemplo.com","consentimento":true}');
    insert into _r values (default, 'aluno não grava pré-inscrição direto', 'sem permissão', 'gravou');
  exception when insufficient_privilege then insert into _r values (default, 'aluno não grava pré-inscrição direto', 'sem permissão', 'sem permissão'); end;
  begin
    insert into public.avaliacoes_academia (ciclo, nota_nps) values ('1999', 0);
    insert into _r values (default, 'aluno não insere na tabela de avaliações', 'sem permissão', 'gravou');
  exception when insufficient_privilege then insert into _r values (default, 'aluno não insere na tabela de avaliações', 'sem permissão', 'sem permissão'); end;
end $$;
reset role;

-- 3) Admin: sem MFA não vê; com MFA vê e a exportação vai para a auditoria
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000014e4","role":"authenticated","aal":"aal1"}', false);
set role authenticated;
insert into _r (teste, esperado, obtido)
select 'admin sem MFA não vê', '0|0',
       (select count(*)::text from public.avaliacoes_academia where ciclo = '1999') || '|' || (select count(*)::text from public.pre_inscricoes where ciclo = '1998');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000014e4","role":"authenticated","aal":"aal2"}', false);
insert into _r (teste, esperado, obtido)
select 'admin com MFA vê as duas listas', '2|1',
       (select count(*)::text from public.avaliacoes_academia where ciclo = '1999') || '|' || (select count(*)::text from public.pre_inscricoes where ciclo = '1998');
select public.admin_registrar_exportacao_avaliacoes('pre_inscricoes', 1);
do $$ begin
  begin
    update public.pre_inscricoes set nome = 'Alterado' where ciclo = '1998';
    delete from public.avaliacoes_academia where ciclo = '1999';
    insert into _r values (default, 'admin não altera nem apaga pelo painel', 'sem permissão', 'alterou');
  exception when insufficient_privilege then insert into _r values (default, 'admin não altera nem apaga pelo painel', 'sem permissão', 'sem permissão'); end;
end $$;
reset role;
insert into _r (teste, esperado, obtido)
select 'exportação registrada na auditoria', '1', count(*)::text from public.auditoria
 where acao = 'exportar_pre_inscricoes' and quem = '00000000-0000-4000-8000-0000000014e4';

-- Resultado e limpeza
select set_config('request.jwt.claims', '{}', false);
create temp table _resultado as select teste, esperado, obtido, esperado = obtido as ok from _r order by quando;
delete from public.avaliacoes_academia where ciclo = '1999';
delete from public.pre_inscricoes where ciclo = '1998';
delete from public.auditoria where acao like 'exportar_%' and quem = '00000000-0000-4000-8000-0000000014e4';
delete from auth.users where email like 'teste-rls14-%@exemplo.invalid';
select * from _resultado;
