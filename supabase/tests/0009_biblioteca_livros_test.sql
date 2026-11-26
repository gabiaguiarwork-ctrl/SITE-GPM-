-- =====================================================================
-- Teste da migration 0013 (Biblioteca GPM: livros com link da Amazon)
-- Rodar no SQL Editor DEPOIS da 0013. Cria dados de teste, confere e APAGA tudo no fim.
-- Resultado: uma tabela em que todas as linhas devem ter ok = true.
--
-- Usuários: …e1 aluno completo · …e2 incompleto (sem CPF) · …e3 inativo · …e4 admin
-- Livros:   …f1 publicado · …f2 rascunho
-- =====================================================================
select set_config('request.jwt.claims', '{}', false);
reset role;
delete from public.livros where id::text like '00000000-0000-4000-8000-0000000013f%';
delete from public.auditoria where alvo like '00000000-0000-4000-8000-0000000013f%';
delete from auth.users where email like 'teste-rls13-%@exemplo.invalid';

drop table if exists pg_temp._r;
create temp table _r (quando timestamptz not null default clock_timestamp(), teste text, esperado text, obtido text);
grant all on _r to authenticated, anon;

insert into auth.users (instance_id, id, aud, role, email, raw_user_meta_data, email_confirmed_at) values
  ('00000000-0000-0000-0000-000000000000', '00000000-0000-4000-8000-0000000013e1', 'authenticated', 'authenticated', 'teste-rls13-aluno@exemplo.invalid',
   '{"nome":"Aluna","sobrenome":"Treze","whatsapp":"21999990000","cpf":"52998224725","empresa":"Empresa","cargo":"Cargo"}', now()),
  ('00000000-0000-0000-0000-000000000000', '00000000-0000-4000-8000-0000000013e2', 'authenticated', 'authenticated', 'teste-rls13-incompleto@exemplo.invalid',
   '{"nome":"Sem","sobrenome":"CPF","whatsapp":"21999990001","empresa":"Empresa","cargo":"Cargo"}', now()),
  ('00000000-0000-0000-0000-000000000000', '00000000-0000-4000-8000-0000000013e3', 'authenticated', 'authenticated', 'teste-rls13-inativo@exemplo.invalid',
   '{"nome":"Ina","sobrenome":"Tivo","whatsapp":"21999990002","cpf":"11144477735","empresa":"Empresa","cargo":"Cargo"}', now()),
  ('00000000-0000-0000-0000-000000000000', '00000000-0000-4000-8000-0000000013e4', 'authenticated', 'authenticated', 'teste-rls13-admin@exemplo.invalid',
   '{"nome":"Admin"}', now());
update public.profiles set aceite_privacidade_em = now(), aceite_privacidade_versao = '2026-11' where id::text like '00000000-0000-4000-8000-0000000013e%';
update public.profiles set ativo = false where id = '00000000-0000-4000-8000-0000000013e3';
update public.profiles set role = 'admin' where id = '00000000-0000-4000-8000-0000000013e4';

insert into public.livros (id, titulo, autor, palavra, categoria, link_amazon, ordem, publicado) values
  ('00000000-0000-4000-8000-0000000013f1', 'TESTE13 publicado', 'Autor', 'Palavra', 'Caráter', 'https://amzn.to/3abcDEF', 1, true),
  ('00000000-0000-4000-8000-0000000013f2', 'TESTE13 rascunho', 'Autor', 'Palavra', 'Caráter', null, 2, false);

-- 1) Links (como dono do banco: a regra vale para qualquer origem)
do $$
declare
  bons text[] := array['https://www.amazon.com.br/dp/8535909559?tag=gpm-20', 'https://amazon.com.br/dp/X', 'https://amzn.to/3abcDEF', 'https://www.amazon.com/dp/B0'];
  ruins text[] := array['http://www.amazon.com.br/dp/X', 'https://amazon.com.br.golpe.com/dp/X', 'https://golpe.com/?amazon.com.br', 'https://user@amazon.com.br/x',
                        'javascript:alert(1)', 'https://www.amazon.com.br/dp/X com espaço', 'https://evil.amzn.to.com/x', 'https://smile.amazon.com.br.x.io/'];
  u text; n int := 0;
begin
  foreach u in array bons loop
    begin
      update public.livros set link_amazon = u where id = '00000000-0000-4000-8000-0000000013f2';
      n := n + 1;
    exception when check_violation then null; end;
  end loop;
  insert into _r values (default, 'links da Amazon (amazon.com.br, amazon.com, amzn.to) são aceitos', '4', n::text);
  n := 0;
  foreach u in array ruins loop
    begin
      update public.livros set link_amazon = u where id = '00000000-0000-4000-8000-0000000013f2';
    exception when check_violation then n := n + 1; end;
  end loop;
  insert into _r values (default, 'links fora da Amazon (http, outro domínio, usuário@, javascript:, espaço) são recusados', '8', n::text);
  update public.livros set link_amazon = null where id = '00000000-0000-4000-8000-0000000013f2';
end $$;

-- 2) Aluno completo: lê só o publicado; não grava
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000013e1","role":"authenticated","aal":"aal1"}', false);
set role authenticated;
insert into _r (teste, esperado, obtido)
select 'aluno lê só o livro publicado (rascunho é invisível)', 'f1', string_agg(right(id::text, 2), ',' order by id) from public.livros where id::text like '00000000-0000-4000-8000-0000000013f%';
do $$ begin
  begin
    insert into public.livros (titulo, autor, categoria) values ('invasor', 'x', 'y');
    insert into _r values (default, 'aluno não cria livro', 'erro', 'aceitou');
  exception when others then insert into _r values (default, 'aluno não cria livro', 'erro', 'erro'); end;
end $$;
update public.livros set link_amazon = 'https://amzn.to/xyz' where id = '00000000-0000-4000-8000-0000000013f1';
delete from public.livros where id = '00000000-0000-4000-8000-0000000013f1';
reset role;
insert into _r (teste, esperado, obtido)
select 'aluno não altera nem exclui livro', 'https://amzn.to/3abcDEF', coalesce((select link_amazon from public.livros where id = '00000000-0000-4000-8000-0000000013f1'), 'apagado');

-- 3) Incompleto e inativo não leem
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000013e2","role":"authenticated","aal":"aal1"}', false);
set role authenticated;
insert into _r (teste, esperado, obtido)
select 'cadastro incompleto não lê a biblioteca', '0', count(*)::text from public.livros where id::text like '00000000-0000-4000-8000-0000000013f%';
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000013e3","role":"authenticated","aal":"aal1"}', false);
insert into _r (teste, esperado, obtido)
select 'inativo não lê a biblioteca', '0', count(*)::text from public.livros where id::text like '00000000-0000-4000-8000-0000000013f%';

-- 4) Admin sem MFA não grava; com MFA, grava e fica na auditoria
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000013e4","role":"authenticated","aal":"aal1"}', false);
update public.livros set publicado = true where id = '00000000-0000-4000-8000-0000000013f2';
reset role;
insert into _r (teste, esperado, obtido)
select 'admin sem MFA não publica', 'false', publicado::text from public.livros where id = '00000000-0000-4000-8000-0000000013f2';
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000013e4","role":"authenticated","aal":"aal2"}', false);
set role authenticated;
insert into _r (teste, esperado, obtido)
select 'admin com MFA vê rascunho e publicado', '2', count(*)::text from public.livros where id::text like '00000000-0000-4000-8000-0000000013f%';
update public.livros set publicado = true, link_amazon = 'https://www.amazon.com.br/dp/X' where id = '00000000-0000-4000-8000-0000000013f2';
reset role;
insert into _r (teste, esperado, obtido)
select 'auditoria: criar, publicar e editar livro', 'criar_livro,editar_livro,publicar_livro', string_agg(distinct acao, ',' order by acao)
  from public.auditoria where alvo = '00000000-0000-4000-8000-0000000013f2';

-- Resultado e limpeza
select set_config('request.jwt.claims', '{}', false);
create temp table _resultado as select teste, esperado, obtido, esperado = obtido as ok from _r order by quando;
delete from public.livros where id::text like '00000000-0000-4000-8000-0000000013f%';
delete from public.auditoria where alvo like '00000000-0000-4000-8000-0000000013f%';
delete from auth.users where email like 'teste-rls13-%@exemplo.invalid';
select * from _resultado;
