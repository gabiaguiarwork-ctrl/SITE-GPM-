-- =====================================================================
-- 0020 · Painel: exportar a lista de presença do evento (quem fez check-in)
-- Rodar DEPOIS da 0019. Pode rodar de novo sem erro.
--
-- O botão "Exportar lista de presença" (aba Inscrições e Modo check-in) monta no navegador
-- a planilha de quem chegou (titular e acompanhante, com a hora da chegada). Aqui só se
-- amplia o registro de exportação para aceitar o modelo 'presenca'. Nada de dado pessoal
-- vai para a auditoria: só quem exportou, o evento, o modelo e quantas linhas.
-- =====================================================================

create or replace function privado.admin_registrar_exportacao(evento uuid, modelo text, linhas integer)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
begin
  if not privado.is_admin() then
    raise exception 'acesso negado' using errcode = '42501';
  end if;
  if modelo not in ('completo', 'nome_whatsapp', 'presenca') then
    raise exception 'modelo inválido' using errcode = '22023';
  end if;
  insert into public.auditoria (quem, acao, alvo, detalhes)
  values (privado.ator(), 'exportar_inscricoes', evento::text, jsonb_build_object('modelo', modelo, 'linhas', linhas));
end;
$$;

revoke execute on function privado.admin_registrar_exportacao(uuid, text, integer) from public, anon;
grant  execute on function privado.admin_registrar_exportacao(uuid, text, integer) to authenticated;

select 'ok: 0020 aplicada' as resultado;
