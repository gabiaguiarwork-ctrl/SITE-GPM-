-- =====================================================================
-- 0019 · Painel: registrar na auditoria a exportação da lista de alunos
-- Rodar DEPOIS da 0018. Pode rodar de novo sem erro.
--
-- O botão "Exportar alunos (CSV)" da aba Alunos baixa nome completo, e-mail, CPF e
-- data de cadastro. Os dados já chegam ao painel pela admin_contas() (só admin com MFA);
-- esta função só grava QUEM exportou, QUANDO e QUANTAS linhas, sem nenhum dado pessoal.
-- O painel só entrega o arquivo depois que este registro dá certo.
-- =====================================================================

create or replace function privado.admin_registrar_exportacao_alunos(linhas integer)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
begin
  if not privado.is_admin() then
    raise exception 'acesso negado' using errcode = '42501';
  end if;
  if linhas is null or linhas < 0 or linhas > 100000 then
    raise exception 'linhas inválidas' using errcode = '22023';
  end if;
  insert into public.auditoria (quem, acao, alvo, detalhes)
  values (privado.ator(), 'exportar_alunos', 'alunos',
          jsonb_build_object('linhas', linhas, 'campos', 'nome, e-mail, CPF, data de cadastro'));
end;
$$;

create or replace function public.admin_registrar_exportacao_alunos(linhas integer)
returns void language sql volatile security invoker set search_path = ''
as $$ select privado.admin_registrar_exportacao_alunos(linhas); $$;

revoke execute on function privado.admin_registrar_exportacao_alunos(integer) from public, anon;
revoke execute on function public.admin_registrar_exportacao_alunos(integer)  from public, anon;
grant  execute on function privado.admin_registrar_exportacao_alunos(integer) to authenticated;
grant  execute on function public.admin_registrar_exportacao_alunos(integer)  to authenticated;

select 'ok: 0019 aplicada' as resultado;
