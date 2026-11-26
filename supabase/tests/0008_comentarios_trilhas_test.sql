-- =====================================================================
-- Teste da migration 0012 (trilha obrigatória, página da trilha, conversa da aula)
-- Rodar no SQL Editor DEPOIS da 0012.
--
-- Cria usuários, trilhas e aulas de teste, simula cada perfil com "set role" + JWT
-- simulado, confere as regras e APAGA tudo no fim.
-- Resultado: uma tabela em que todas as linhas devem ter ok = true.
--
-- Usuários: …a1 aluno Ana Teste (completo) · …a2 aluno Bruno Exemplo (completo)
--           …a3 incompleto (sem CPF) · …a4 inativo · …a5 admin
-- Trilhas:  …b1 com aula publicada · …b2 só com rascunho
-- Aulas:    …c1 publicada (trilha b1) · …c2 rascunho (b1) · …c3 agendada (b1) · …c4 rascunho sem trilha
-- Docs:     …d1 da trilha b1 · …d2 da trilha b2
-- =====================================================================

-- Limpeza de uma execução anterior
select set_config('request.jwt.claims', '{}', false);
reset role;
delete from public.comentarios where conteudo_id::text like '00000000-0000-4000-8000-0000000012c%';
delete from public.conteudos where id::text like '00000000-0000-4000-8000-0000000012c%';
delete from public.modulos   where id::text like '00000000-0000-4000-8000-0000000012b%';
delete from public.auditoria where alvo like '00000000-0000-4000-8000-0000000012%';
delete from auth.users where email like 'teste-rls12-%@exemplo.invalid';

drop table if exists pg_temp._r;
create temp table _r (quando timestamptz not null default clock_timestamp(), teste text, esperado text, obtido text);
grant all on _r to authenticated, anon;
drop table if exists pg_temp._ids;
create temp table _ids (nome text primary key, id uuid);
grant all on _ids to authenticated, anon;

insert into auth.users (instance_id, id, aud, role, email, raw_user_meta_data, email_confirmed_at) values
  ('00000000-0000-0000-0000-000000000000', '00000000-0000-4000-8000-0000000012a1', 'authenticated', 'authenticated', 'teste-rls12-ana@exemplo.invalid',
   '{"nome":"Ana","sobrenome":"Teste","whatsapp":"21999990000","cpf":"52998224725","empresa":"Empresa Secreta","cargo":"Cargo"}', now()),
  ('00000000-0000-0000-0000-000000000000', '00000000-0000-4000-8000-0000000012a2', 'authenticated', 'authenticated', 'teste-rls12-bruno@exemplo.invalid',
   '{"nome":"Bruno Carlos","sobrenome":"Exemplo","whatsapp":"21999990001","cpf":"11144477735","empresa":"Empresa","cargo":"Cargo"}', now()),
  ('00000000-0000-0000-0000-000000000000', '00000000-0000-4000-8000-0000000012a3', 'authenticated', 'authenticated', 'teste-rls12-incompleto@exemplo.invalid',
   '{"nome":"Sem","sobrenome":"CPF","whatsapp":"21999990002","empresa":"Empresa","cargo":"Cargo"}', now()),
  ('00000000-0000-0000-0000-000000000000', '00000000-0000-4000-8000-0000000012a4', 'authenticated', 'authenticated', 'teste-rls12-inativo@exemplo.invalid',
   '{"nome":"Ina","sobrenome":"Tivo","whatsapp":"21999990003","cpf":"39053344705","empresa":"Empresa","cargo":"Cargo"}', now()),
  ('00000000-0000-0000-0000-000000000000', '00000000-0000-4000-8000-0000000012a5', 'authenticated', 'authenticated', 'teste-rls12-admin@exemplo.invalid',
   '{"nome":"Admin","sobrenome":"Gpm"}', now());
update public.profiles set aceite_privacidade_em = now(), aceite_privacidade_versao = '2026-11'
 where id::text like '00000000-0000-4000-8000-0000000012a%';
update public.profiles set ativo = false where id = '00000000-0000-4000-8000-0000000012a4';
update public.profiles set role = 'admin' where id = '00000000-0000-4000-8000-0000000012a5';

insert into public.modulos (id, titulo, ordem) values
  ('00000000-0000-4000-8000-0000000012b1', 'TESTE12 trilha com aula', 9121),
  ('00000000-0000-4000-8000-0000000012b2', 'TESTE12 trilha só rascunho', 9122);
insert into public.conteudos (id, modulo_id, titulo, tipo, provedor, video_id, ordem, publicado, liberado_em) values
  ('00000000-0000-4000-8000-0000000012c1', '00000000-0000-4000-8000-0000000012b1', 'TESTE12 publicada', 'video', 'youtube', 'dQw4w9WgXcQ', 91210, true, null),
  ('00000000-0000-4000-8000-0000000012c2', '00000000-0000-4000-8000-0000000012b1', 'TESTE12 rascunho', 'video', 'youtube', 'dQw4w9WgXcQ', 91220, false, null),
  ('00000000-0000-4000-8000-0000000012c3', '00000000-0000-4000-8000-0000000012b1', 'TESTE12 agendada', 'video', 'youtube', 'dQw4w9WgXcQ', 91230, true, now() + interval '3 days'),
  ('00000000-0000-4000-8000-0000000012c4', null, 'TESTE12 rascunho sem trilha', 'video', 'youtube', 'dQw4w9WgXcQ', 91240, false, null);
update public.conteudos set modulo_id = '00000000-0000-4000-8000-0000000012b2' where id = '00000000-0000-4000-8000-0000000012c2';
insert into public.trilha_documentos (id, modulo_id, nome, descricao, arquivo_path, tamanho, ordem) values
  ('00000000-0000-4000-8000-0000000012d1', '00000000-0000-4000-8000-0000000012b1', 'Guia da trilha', 'Leitura de apoio', 'teste12/guia.pdf', 2048, 1),
  ('00000000-0000-4000-8000-0000000012d2', '00000000-0000-4000-8000-0000000012b2', 'Rascunho', null, 'teste12/rascunho.pdf', 1024, 1);

-- ---------------------------------------------------------------------
-- 1) Trilha obrigatória (como dono do banco: vale para qualquer origem)
-- ---------------------------------------------------------------------
insert into _r (teste, esperado, obtido)
select 'a migration deixou nenhuma aula publicada sem trilha', '0', count(*)::text from public.conteudos where publicado and modulo_id is null;
do $$ begin
  begin
    update public.conteudos set publicado = true where id = '00000000-0000-4000-8000-0000000012c4';
    insert into _r values (default, 'aula sem trilha não pode ser publicada', 'erro', 'aceitou');
  exception when check_violation then insert into _r values (default, 'aula sem trilha não pode ser publicada', 'erro', 'erro'); end;
  begin
    update public.conteudos set publicado = true, liberado_em = now() + interval '5 days' where id = '00000000-0000-4000-8000-0000000012c4';
    insert into _r values (default, 'aula sem trilha não pode ser agendada', 'erro', 'aceitou');
  exception when check_violation then insert into _r values (default, 'aula sem trilha não pode ser agendada', 'erro', 'erro'); end;
  begin
    insert into public.conteudos (titulo, tipo, provedor, video_id, publicado) values ('TESTE12 x', 'video', 'youtube', 'dQw4w9WgXcQ', true);
    insert into _r values (default, 'criar aula já publicada sem trilha é recusado', 'erro', 'aceitou');
  exception when check_violation then insert into _r values (default, 'criar aula já publicada sem trilha é recusado', 'erro', 'erro'); end;
  begin
    delete from public.modulos where id = '00000000-0000-4000-8000-0000000012b1';
    insert into _r values (default, 'excluir trilha com aula publicada é recusado', 'erro', 'aceitou');
  exception when others then
    insert into _r values (default, 'excluir trilha com aula publicada é recusado', 'erro', case when sqlerrm = 'trilha_com_aulas_publicadas' then 'erro' else sqlerrm end);
  end;
  begin
    update public.modulos set video_id = 'abc' where id = '00000000-0000-4000-8000-0000000012b1';
    insert into _r values (default, 'vídeo de introdução: ID do YouTube inválido é recusado', 'erro', 'aceitou');
  exception when check_violation then insert into _r values (default, 'vídeo de introdução: ID do YouTube inválido é recusado', 'erro', 'erro'); end;
  begin
    insert into public.trilha_documentos (modulo_id, nome, arquivo_path) values ('00000000-0000-4000-8000-0000000012b1', 'x', '../fora.pdf');
    insert into _r values (default, 'documento da trilha: caminho sem ".."', 'erro', 'aceitou');
  exception when check_violation then insert into _r values (default, 'documento da trilha: caminho sem ".."', 'erro', 'erro'); end;
end $$;
insert into _r (teste, esperado, obtido)
select 'rascunho sem trilha continua existindo', '1', count(*)::text from public.conteudos where id = '00000000-0000-4000-8000-0000000012c4' and not publicado and modulo_id is null;

-- ---------------------------------------------------------------------
-- 2) Página da trilha (aluno Ana)
-- ---------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000012a1","role":"authenticated","aal":"aal1"}', false);
set role authenticated;
insert into _r (teste, esperado, obtido)
select 'aluno vê só os documentos da trilha visível', 'd1', string_agg(right(id::text, 2), ',' order by id) from public.trilha_documentos where id::text like '00000000-0000-4000-8000-0000000012d%';
insert into _r (teste, esperado, obtido)
select 'aluno pode abrir o PDF do documento da trilha visível (e não o da trilha só com rascunho)', 'sim/não',
       (case when privado.material_visivel('teste12/guia.pdf') then 'sim' else 'não' end) || '/' ||
       (case when privado.material_visivel('teste12/rascunho.pdf') then 'sim' else 'não' end);
do $$ begin
  begin
    insert into public.trilha_documentos (modulo_id, nome, arquivo_path) values ('00000000-0000-4000-8000-0000000012b1', 'invasor', 'teste12/x.pdf');
    insert into _r values (default, 'aluno não grava documento da trilha', 'erro', 'aceitou');
  exception when others then insert into _r values (default, 'aluno não grava documento da trilha', 'erro', 'erro'); end;
end $$;

-- ---------------------------------------------------------------------
-- 3) Conversa: aluno Ana publica, Bruno responde
-- ---------------------------------------------------------------------
insert into _ids select 'ana1', public.comentario_publicar('00000000-0000-4000-8000-0000000012c1', E'  Primeira reflexão\ncom quebra de linha  ');
insert into _r (teste, esperado, obtido)
select 'nome de exibição gravado pelo servidor (primeiro nome + inicial)', 'Ana T.', autor_nome from public.comentarios_listar('00000000-0000-4000-8000-0000000012c1') where id = (select id from _ids where nome = 'ana1');
insert into _r (teste, esperado, obtido)
select 'texto sem espaços nas pontas e com a quebra de linha', E'Primeira reflexão\ncom quebra de linha', texto from public.comentarios_listar('00000000-0000-4000-8000-0000000012c1') where id = (select id from _ids where nome = 'ana1');
insert into _r (teste, esperado, obtido)
select 'aluno não lê a tabela de comentários direto (só pela função)', '0', count(*)::text from public.comentarios;
do $$ begin
  begin
    insert into public.comentarios (conteudo_id, autor_id, autor_nome, texto)
    values ('00000000-0000-4000-8000-0000000012c1', '00000000-0000-4000-8000-0000000012a2', 'Bruno E.', 'forjado');
    insert into _r values (default, 'aluno não grava comentário direto (nem como outra pessoa / outro nome)', 'erro', 'aceitou');
  exception when others then insert into _r values (default, 'aluno não grava comentário direto (nem como outra pessoa / outro nome)', 'erro', 'erro'); end;
  begin
    perform public.comentario_publicar('00000000-0000-4000-8000-0000000012c2', 'em rascunho');
    insert into _r values (default, 'aluno não comenta em aula rascunho', 'erro', 'aceitou');
  exception when others then insert into _r values (default, 'aluno não comenta em aula rascunho', 'erro', 'erro'); end;
  begin
    perform public.comentario_publicar('00000000-0000-4000-8000-0000000012c3', 'em agendada');
    insert into _r values (default, 'aluno não comenta em aula agendada', 'erro', 'aceitou');
  exception when others then insert into _r values (default, 'aluno não comenta em aula agendada', 'erro', 'erro'); end;
  begin
    perform public.comentario_publicar('00000000-0000-4000-8000-0000000012c1', '   ');
    insert into _r values (default, 'comentário vazio é recusado', 'erro', 'aceitou');
  exception when others then insert into _r values (default, 'comentário vazio é recusado', 'erro', 'erro'); end;
  begin
    perform public.comentario_publicar('00000000-0000-4000-8000-0000000012c1', repeat('a', 2001));
    insert into _r values (default, 'comentário com mais de 2.000 caracteres é recusado', 'erro', 'aceitou');
  exception when others then insert into _r values (default, 'comentário com mais de 2.000 caracteres é recusado', 'erro', 'erro'); end;
end $$;

select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000012a2","role":"authenticated","aal":"aal1"}', false);
insert into _ids select 'bruno1', public.comentario_publicar('00000000-0000-4000-8000-0000000012c1', 'Resposta do Bruno', (select id from _ids where nome = 'ana1'));
insert into _r (teste, esperado, obtido)
select 'Bruno vê o comentário da Ana só com o nome de exibição (sem e-mail, CPF ou empresa)', 'Ana T.|false',
       autor_nome || '|' || meu::text from public.comentarios_listar('00000000-0000-4000-8000-0000000012c1') where id = (select id from _ids where nome = 'ana1');
insert into _r (teste, esperado, obtido)
select 'a lista não tem coluna de autor, e-mail, CPF ou empresa', '0',
       count(*)::text from information_schema.routines r join information_schema.parameters p on p.specific_name = r.specific_name
 where r.routine_schema = 'public' and r.routine_name = 'comentarios_listar' and p.parameter_mode = 'OUT'
   and p.parameter_name in ('autor_id', 'email', 'cpf', 'empresa', 'cargo', 'whatsapp');
insert into _r (teste, esperado, obtido)
select 'nome de exibição usa só o primeiro nome (Bruno Carlos Exemplo → Bruno E.)', 'Bruno E.', autor_nome
  from public.comentarios_listar('00000000-0000-4000-8000-0000000012c1') where id = (select id from _ids where nome = 'bruno1');
do $$ begin
  begin
    perform public.comentario_publicar('00000000-0000-4000-8000-0000000012c1', 'resposta da resposta', (select id from _ids where nome = 'bruno1'));
    insert into _r values (default, 'resposta tem um nível só', 'erro', 'aceitou');
  exception when others then insert into _r values (default, 'resposta tem um nível só', 'erro', 'erro'); end;
  begin
    perform public.comentario_editar((select id from _ids where nome = 'ana1'), 'editado pelo Bruno');
    insert into _r values (default, 'aluno não edita comentário de outra pessoa', 'erro', 'aceitou');
  exception when others then insert into _r values (default, 'aluno não edita comentário de outra pessoa', 'erro', 'erro'); end;
  begin
    perform public.comentario_apagar((select id from _ids where nome = 'ana1'));
    insert into _r values (default, 'aluno não apaga comentário de outra pessoa', 'erro', 'aceitou');
  exception when others then insert into _r values (default, 'aluno não apaga comentário de outra pessoa', 'erro', 'erro'); end;
end $$;
-- Denúncia
select public.comentario_denunciar((select id from _ids where nome = 'ana1'), 'teste');
do $$ begin
  begin
    perform public.comentario_denunciar((select id from _ids where nome = 'ana1'), 'de novo');
    insert into _r values (default, 'denúncia repetida é recusada', 'erro', 'aceitou');
  exception when others then insert into _r values (default, 'denúncia repetida é recusada', 'erro', case when sqlerrm = 'denuncia_repetida' then 'erro' else sqlerrm end); end;
  begin
    perform public.comentario_denunciar((select id from _ids where nome = 'bruno1'), 'o meu');
    insert into _r values (default, 'ninguém denuncia o próprio comentário', 'erro', 'aceitou');
  exception when others then insert into _r values (default, 'ninguém denuncia o próprio comentário', 'erro', 'erro'); end;
end $$;
insert into _r (teste, esperado, obtido)
select 'aluno não lê as denúncias', '0', count(*)::text from public.comentario_denuncias;

-- Editar: dentro dos 15 min pode; depois, não
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000012a1","role":"authenticated","aal":"aal1"}', false);
select public.comentario_editar((select id from _ids where nome = 'ana1'), 'Primeira reflexão (editada)');
insert into _r (teste, esperado, obtido)
select 'autor edita nos primeiros 15 min (e fica marcado como editado)', 'Primeira reflexão (editada)|sim',
       texto || '|' || case when editado_em is not null then 'sim' else 'não' end
  from public.comentarios_listar('00000000-0000-4000-8000-0000000012c1') where id = (select id from _ids where nome = 'ana1');
reset role;
update public.comentarios set criado_em = now() - interval '16 minutes' where id = (select id from _ids where nome = 'ana1');
set role authenticated;
do $$ begin
  begin
    perform public.comentario_editar((select id from _ids where nome = 'ana1'), 'tarde demais');
    insert into _r values (default, 'autor não edita depois de 15 min', 'erro', 'aceitou');
  exception when others then insert into _r values (default, 'autor não edita depois de 15 min', 'erro', case when sqlerrm = 'prazo_edicao' then 'erro' else sqlerrm end); end;
end $$;

-- Limite: 5 em 10 minutos (Ana já tem 1 há 16 min, que não conta)
do $$ declare i int; begin
  for i in 1..5 loop perform public.comentario_publicar('00000000-0000-4000-8000-0000000012c1', 'série ' || i); end loop;
  insert into _r values (default, '5 comentários em 10 min são aceitos', 'ok', 'ok');
  begin
    perform public.comentario_publicar('00000000-0000-4000-8000-0000000012c1', 'sexto');
    insert into _r values (default, '6º comentário em 10 min é recusado', 'erro', 'aceitou');
  exception when others then insert into _r values (default, '6º comentário em 10 min é recusado', 'erro', case when sqlerrm = 'limite_comentarios' then 'erro' else sqlerrm end); end;
exception when others then insert into _r values (default, '5 comentários em 10 min são aceitos', 'ok', sqlerrm);
end $$;

-- ---------------------------------------------------------------------
-- 4) Incompleto e inativo: não leem nem comentam
-- ---------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000012a3","role":"authenticated","aal":"aal1"}', false);
insert into _r (teste, esperado, obtido)
select 'cadastro incompleto não lê comentários', '0', count(*)::text from public.comentarios_listar('00000000-0000-4000-8000-0000000012c1');
do $$ begin
  begin
    perform public.comentario_publicar('00000000-0000-4000-8000-0000000012c1', 'incompleto');
    insert into _r values (default, 'cadastro incompleto não comenta', 'erro', 'aceitou');
  exception when others then insert into _r values (default, 'cadastro incompleto não comenta', 'erro', 'erro'); end;
end $$;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000012a4","role":"authenticated","aal":"aal1"}', false);
insert into _r (teste, esperado, obtido)
select 'inativo não lê comentários', '0', count(*)::text from public.comentarios_listar('00000000-0000-4000-8000-0000000012c1');
do $$ begin
  begin
    perform public.comentario_publicar('00000000-0000-4000-8000-0000000012c1', 'inativo');
    insert into _r values (default, 'inativo não comenta', 'erro', 'aceitou');
  exception when others then insert into _r values (default, 'inativo não comenta', 'erro', 'erro'); end;
end $$;

-- ---------------------------------------------------------------------
-- 5) Moderação
-- ---------------------------------------------------------------------
-- Admin SEM MFA (aal1)
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000012a5","role":"authenticated","aal":"aal1"}', false);
do $$ begin
  begin
    perform public.admin_moderar_comentario((select id from _ids where nome = 'ana1'), 'ocultar');
    insert into _r values (default, 'admin sem MFA não modera', 'erro', 'aceitou');
  exception when others then insert into _r values (default, 'admin sem MFA não modera', 'erro', 'erro'); end;
end $$;
insert into _r (teste, esperado, obtido)
select 'admin sem MFA não lê a tabela de comentários', '0', count(*)::text from public.comentarios;

-- Admin COM MFA
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000012a5","role":"authenticated","aal":"aal2"}', false);
select public.admin_moderar_comentario((select id from _ids where nome = 'ana1'), 'ocultar');
insert into _r (teste, esperado, obtido)
select 'admin vê o oculto (marcado) e o número de denúncias', 'oculto|1', case when oculto then 'oculto' else 'visível' end || '|' || denuncias
  from public.comentarios_listar('00000000-0000-4000-8000-0000000012c1') where id = (select id from _ids where nome = 'ana1');
insert into _r (teste, esperado, obtido)
select 'admin lê as denúncias', '1', count(*)::text from public.comentario_denuncias where comentario_id = (select id from _ids where nome = 'ana1');
insert into _ids select 'equipe', public.comentario_publicar('00000000-0000-4000-8000-0000000012c2', 'Resposta da Equipe em aula rascunho');
insert into _r (teste, esperado, obtido)
select 'admin comenta (até em rascunho) com o selo Equipe GPM', 'Admin G.|true', autor_nome || '|' || autor_equipe::text
  from public.comentarios_listar('00000000-0000-4000-8000-0000000012c2') where id = (select id from _ids where nome = 'equipe');
do $$ begin
  begin
    perform public.admin_moderar_comentario((select id from _ids where nome = 'ana1'), 'apagar_tudo');
    insert into _r values (default, 'ação de moderação desconhecida é recusada', 'erro', 'aceitou');
  exception when others then insert into _r values (default, 'ação de moderação desconhecida é recusada', 'erro', 'erro'); end;
end $$;

-- Aluno: o oculto (e a resposta dele) somem
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000012a2","role":"authenticated","aal":"aal1"}', false);
insert into _r (teste, esperado, obtido)
select 'comentário oculto e a resposta dele somem para o aluno', '0', count(*)::text
  from public.comentarios_listar('00000000-0000-4000-8000-0000000012c1')
 where id in ((select id from _ids where nome = 'ana1'), (select id from _ids where nome = 'bruno1'));
insert into _r (teste, esperado, obtido)
select 'contagem do cartão não conta oculto nem a resposta dele', '5', coalesce((select total::text from public.comentarios_contagem() where conteudo_id = '00000000-0000-4000-8000-0000000012c1'), '0');

-- Mostrar de novo, fixar
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000012a5","role":"authenticated","aal":"aal2"}', false);
select public.admin_moderar_comentario((select id from _ids where nome = 'ana1'), 'mostrar');
select public.admin_moderar_comentario((select id from _ids where nome = 'ana1'), 'fixar');
reset role;
insert into _r (teste, esperado, obtido)
select 'moderação registrada na auditoria (ocultar, mostrar, fixar)', '3', count(*)::text
  from public.auditoria where alvo = (select id::text from _ids where nome = 'ana1') and acao in ('comentario_ocultar', 'comentario_mostrar', 'comentario_fixar');

-- ---------------------------------------------------------------------
-- 6) Apagar pelo autor: com resposta, vira "removido"
-- ---------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000012a1","role":"authenticated","aal":"aal1"}', false);
set role authenticated;
select public.comentario_apagar((select id from _ids where nome = 'ana1'));
insert into _r (teste, esperado, obtido)
select 'comentário com resposta apagado vira "removido" sem texto nem autor', 'apagado||',
       case when apagado then 'apagado' else 'ativo' end || '|' || coalesce(texto, '') || '|' || coalesce(autor_nome, '')
  from public.comentarios_listar('00000000-0000-4000-8000-0000000012c1') where id = (select id from _ids where nome = 'ana1');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000012a2","role":"authenticated","aal":"aal1"}', false);
select public.comentario_apagar((select id from _ids where nome = 'bruno1'));
reset role;
insert into _r (teste, esperado, obtido)
select 'removido sem respostas sai de vez', '0', count(*)::text from public.comentarios
 where id in ((select id from _ids where nome = 'ana1'), (select id from _ids where nome = 'bruno1'));

-- ---------------------------------------------------------------------
-- 7) LGPD: excluir a conta apaga os comentários da pessoa
-- ---------------------------------------------------------------------
-- Bruno comenta; Ana responde; a conta do Bruno é excluída.
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000012a2","role":"authenticated","aal":"aal1"}', false);
set role authenticated;
insert into _ids select 'bruno2', public.comentario_publicar('00000000-0000-4000-8000-0000000012c1', 'Comentário do Bruno antes de sair');
insert into _ids select 'bruno3', public.comentario_publicar('00000000-0000-4000-8000-0000000012c1', 'Outro do Bruno, sem resposta');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000012a5","role":"authenticated","aal":"aal2"}', false);
insert into _ids select 'resp_bruno2', public.comentario_publicar('00000000-0000-4000-8000-0000000012c1', 'Resposta da equipe', (select id from _ids where nome = 'bruno2'));
reset role;
select set_config('request.jwt.claims', '{}', false);
delete from auth.users where id = '00000000-0000-4000-8000-0000000012a2';
insert into _r (teste, esperado, obtido)
select 'conta excluída: nenhum comentário com texto ou autor da pessoa fica', '0', count(*)::text from public.comentarios
 where (autor_id = '00000000-0000-4000-8000-0000000012a2')
    or (id in ((select id from _ids where nome = 'bruno2'), (select id from _ids where nome = 'bruno3')) and (texto is not null or autor_nome is not null));
insert into _r (teste, esperado, obtido)
select 'conta excluída: o comentário com resposta vira "removido" e a resposta da equipe continua', 'apagado|1',
       (select case when apagado then 'apagado' else 'ativo' end from public.comentarios where id = (select id from _ids where nome = 'bruno2')) || '|' ||
       (select count(*)::text from public.comentarios where id = (select id from _ids where nome = 'resp_bruno2'));

-- ---------------------------------------------------------------------
-- Anônimo: a página pública de inscrição continua funcionando (evento_publico),
-- e a conversa continua fechada para quem não está logado
-- ---------------------------------------------------------------------
reset role;
select set_config('request.jwt.claims', '{"role":"anon"}', false);
set role anon;
do $$ begin
  begin
    perform * from public.evento_publico('nao-existe');
    insert into _r values (default, 'anon continua executando public.evento_publico (inscrição pública)', 'executa', 'executa');
  exception when insufficient_privilege then
    insert into _r values (default, 'anon continua executando public.evento_publico (inscrição pública)', 'executa', 'sem permissão');
  end;
  begin
    perform public.comentarios_contagem();
    insert into _r values (default, 'anon não executa as funções da conversa', 'sem permissão', 'executa');
  exception when insufficient_privilege then
    insert into _r values (default, 'anon não executa as funções da conversa', 'sem permissão', 'sem permissão');
  end;
end $$;

-- ---------------------------------------------------------------------
-- Resultado e limpeza
-- ---------------------------------------------------------------------
reset role;
select set_config('request.jwt.claims', '{}', false);
create temp table _resultado as select teste, esperado, obtido, esperado = obtido as ok from _r order by quando;
delete from public.comentarios where conteudo_id::text like '00000000-0000-4000-8000-0000000012c%';
delete from public.conteudos where id::text like '00000000-0000-4000-8000-0000000012c%';
delete from public.modulos   where id::text like '00000000-0000-4000-8000-0000000012b%';
delete from public.auditoria where alvo like '00000000-0000-4000-8000-0000000012%'
   or alvo in (select id::text from _ids);
delete from auth.users where email like 'teste-rls12-%@exemplo.invalid';
select * from _resultado;
