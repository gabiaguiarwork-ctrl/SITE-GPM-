-- Teste da 0019 (registro da exportação de alunos). Postgres de teste com 0001–0019; tudo desfeito no fim.
begin;
set local client_min_messages = warning;
create temp table _r (n serial, nome text, ok boolean);
grant all on _r to authenticated, anon;
grant usage on sequence _r_n_seq to authenticated, anon;
insert into auth.users (instance_id, id, aud, role, email, raw_user_meta_data, email_confirmed_at) values
  ('00000000-0000-0000-0000-000000000000', '00000000-0000-4000-8000-0000000019a1', 'authenticated', 'authenticated', 'teste-0019-aluno@exemplo.invalid', '{"nome":"Aluna"}', now()),
  ('00000000-0000-0000-0000-000000000000', '00000000-0000-4000-8000-0000000019a4', 'authenticated', 'authenticated', 'teste-0019-admin@exemplo.invalid', '{"nome":"Admin"}', now());
update public.profiles set role = 'admin' where id = '00000000-0000-4000-8000-0000000019a4';

create function pg_temp.tenta(sql text) returns text language plpgsql as
$$ begin execute sql; return 'ok'; exception when others then return sqlstate; end $$;
grant execute on function pg_temp.tenta(text) to authenticated, anon;

set local role anon;
select set_config('request.jwt.claims', '{"role":"anon"}', true);
insert into _r (nome, ok) values ('anon não chama', pg_temp.tenta('select public.admin_registrar_exportacao_alunos(1)') = '42501');
reset role;

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000019a1","role":"authenticated","aal":"aal2"}', true);
insert into _r (nome, ok) values ('aluno é recusado', pg_temp.tenta('select public.admin_registrar_exportacao_alunos(1)') = '42501');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000019a4","role":"authenticated","aal":"aal1"}', true);
insert into _r (nome, ok) values ('admin sem MFA é recusado', pg_temp.tenta('select public.admin_registrar_exportacao_alunos(1)') = '42501');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000019a4","role":"authenticated","aal":"aal2"}', true);
insert into _r (nome, ok) values ('linhas negativas recusadas', pg_temp.tenta('select public.admin_registrar_exportacao_alunos(-1)') = '22023');
insert into _r (nome, ok) values ('admin com MFA registra', pg_temp.tenta('select public.admin_registrar_exportacao_alunos(37)') = 'ok');
reset role;

insert into _r (nome, ok) values ('auditoria tem quem, ação e linhas, sem dados pessoais',
  (select count(*) = 1 from public.auditoria where acao = 'exportar_alunos' and quem = '00000000-0000-4000-8000-0000000019a4'
     and (detalhes ->> 'linhas')::int = 37 and detalhes::text not like '%@%'));

select n, nome, ok from _r order by n;
select count(*) filter (where not ok) as falhas, count(*) as total from _r;
rollback;
