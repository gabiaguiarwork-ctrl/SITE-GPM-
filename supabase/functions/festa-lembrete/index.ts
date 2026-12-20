// festa-lembrete · painel (admin com MFA): e-mail de lembrete da véspera para quem confirmou presença na festa.
// Corpo: { modo: "contar" | "teste" | "enviar" }
//   contar → { ok, total, ja_enviados, pendentes }   (não envia nada)
//   teste  → manda só para o e-mail do admin que clicou (com nome de exemplo)
//   enviar → manda para quem confirmou e ainda não recebeu: { ok, enviado, falhou }
// Destinatários: evento confraternizacao-2026, status "inscrito" (fora lista de espera e cancelados),
// confirmação diferente de "não vai" e com e-mail. Cada envio fica na auditoria (festa_lembrete, sem dado pessoal),
// e quem já recebeu não recebe de novo se o botão for clicado outra vez. Logs sem dados pessoais.
import { auditar, erro, iniciar, resposta, servidor } from '../_shared/comum.ts';
import { emailConfigurado } from '../_shared/email.ts';
import { montarEmailLembrete } from '../_shared/modelos-email.mjs';

const EVENTO = 'confraternizacao-2026';
const REMETENTE_PADRAO = 'Academia de Virtudes <inscricoes@academia.gpmintegracao.com.br>';
const RESPONDER_PADRAO = 'marketing@gpmintegracao.com.br';

type Pessoa = { id: string; nome: string; email: string; acompanhante_nome: string | null };

function primeiroNome(nome: string): string {
  const p = (nome || '').trim().split(/\s+/)[0] || '';
  return p ? p.charAt(0).toUpperCase() + p.slice(1).toLowerCase() : 'convidado(a)';
}

async function enviar(para: string, dados: { primeiro_nome: string; acompanhante_nome: string | null }): Promise<boolean> {
  const m = montarEmailLembrete(dados);
  const base = Deno.env.get('EMAIL_REMETENTE') || REMETENTE_PADRAO;
  const remetente = 'Grupo GPM <' + (/<([^>]+)>/.exec(base)?.[1] ?? base) + '>';
  try {
    const r = await fetch('https://api.resend.com/emails', {
      method: 'POST',
      headers: { Authorization: 'Bearer ' + Deno.env.get('RESEND_API_KEY'), 'Content-Type': 'application/json' },
      body: JSON.stringify({
        from: remetente, to: [para],
        reply_to: Deno.env.get('EMAIL_RESPONDER_PARA') || RESPONDER_PADRAO,
        subject: m.assunto, html: m.html, text: m.texto,
        tags: [{ name: 'tipo', value: 'lembrete_festa' }],
      }),
      signal: AbortSignal.timeout(10_000),
    });
    if (!r.ok) console.error('festa-lembrete: Resend respondeu', r.status);
    return r.ok;
  } catch (e) {
    console.error('festa-lembrete: erro no envio', (e as Error).name);
    return false;
  }
}

Deno.serve(async (req) => {
  try {
    const ini = await iniciar(req);
    if (ini instanceof Response) return ini;
    const { admin, corpo } = ini;
    const modo = corpo.modo;
    if (modo !== 'contar' && modo !== 'teste' && modo !== 'enviar') return erro(req, 400, 'Modo inválido.');
    const sb = servidor();

    const { data: ev, error: ee } = await sb.from('eventos').select('id').eq('slug', EVENTO).maybeSingle();
    if (ee || !ev) return erro(req, 404, 'Evento da festa não encontrado.');

    const { data: lista, error: el } = await sb.from('inscricoes')
      .select('id, nome, email, acompanhante_nome')
      .eq('evento_id', ev.id).eq('status', 'inscrito').neq('confirmacao', 'nao_vai')
      .not('email', 'is', null).order('criado_em');
    if (el) throw new Error('lista: ' + el.code);
    const pessoas = ((lista ?? []) as Pessoa[]).filter((p) => (p.email || '').includes('@'));

    const { data: feitos, error: ea } = await sb.from('auditoria').select('alvo')
      .eq('acao', 'festa_lembrete').eq('detalhes->>resultado', 'enviado');
    if (ea) throw new Error('auditoria: ' + ea.code);
    const jaRecebeu = new Set((feitos ?? []).map((x: { alvo: string }) => x.alvo));
    const pendentes = pessoas.filter((p) => !jaRecebeu.has(p.id));

    if (modo === 'contar') {
      return resposta(req, 200, { ok: true, total: pessoas.length, ja_enviados: pessoas.length - pendentes.length, pendentes: pendentes.length });
    }
    if (!emailConfigurado()) return erro(req, 503, 'O envio de e-mails não está configurado (Resend). Nada foi enviado.');

    if (modo === 'teste') {
      if (!admin.email) return erro(req, 400, 'Sua conta não tem e-mail para o teste.');
      const ok = await enviar(admin.email, { primeiro_nome: 'Nome', acompanhante_nome: 'Nome do acompanhante' });
      await auditar(sb, admin.id, 'festa_lembrete_teste', 'festa', { resultado: ok ? 'enviado' : 'falhou' });
      return resposta(req, 200, { ok: true, enviado: ok ? 1 : 0, falhou: ok ? 0 : 1 });
    }

    if (pendentes.length > 300) return erro(req, 400, 'Destinatários demais para um envio só.');
    let enviado = 0, falhou = 0;
    for (const p of pendentes) {
      const ok = await enviar(p.email, { primeiro_nome: primeiroNome(p.nome), acompanhante_nome: p.acompanhante_nome });
      if (ok) enviado++; else falhou++;
      await auditar(sb, admin.id, 'festa_lembrete', p.id, { resultado: ok ? 'enviado' : 'falhou' });
      await new Promise((r) => setTimeout(r, 600)); // Resend: até 2 e-mails por segundo
    }
    return resposta(req, 200, { ok: true, enviado, falhou, ja_enviados: pessoas.length - pendentes.length });
  } catch (e) {
    console.error('festa-lembrete: erro interno', (e as Error).message);
    return erro(req, 500, 'Erro interno. Tente de novo em instantes.');
  }
});
