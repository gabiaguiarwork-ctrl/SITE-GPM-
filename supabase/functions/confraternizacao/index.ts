// confraternizacao · confirmação de presença na festa de fim de ano do Grupo GPM.
// Página: /confraternizacao/ (pública, sem login). Migration 0016 (evento "confraternizacao-2026", tipo festa).
//
// Corpo: { nome, whatsapp, email, resposta: "sim" | "nao", acompanhante_nome?, captchaToken, _gotcha? }
// Resposta: { ok: true, situacao: "inscrito" | "lista_espera" | "nao_vai" }
//        ou { ok: false, erro: "dados" | "captcha" | "limite" | "encerradas" | "lotado" | "ja_inscrito" | "interno", mensagem }
// Uma resposta por WhatsApp (0017). Depois de gravar, manda o e-mail de confirmação (Resend) em segundo plano.
// Logs sem dados pessoais.
import { resposta, servidor } from '../_shared/comum.ts';
import { captchaValido, chaveOrigem, emSegundoPlano, iniciarPublico } from '../_shared/publico.ts';
import { enviarConfirmacao } from '../_shared/email.ts';

const EVENTO = 'confraternizacao-2026';
const EMAIL = /^[^\s@]{1,64}@[^\s@]{1,190}\.[^\s@]{2,}$/;

const MENSAGENS: Record<string, string> = {
  dados: 'Algum dado não está no formato esperado. Confira e envie de novo.',
  captcha: 'Não foi possível confirmar que você não é um robô. Tente de novo.',
  limite: 'Muitas tentativas em pouco tempo. Aguarde alguns minutos e tente de novo.',
  encerradas: 'As confirmações para a festa estão encerradas.',
  lotado: 'Os lugares da festa se esgotaram.',
  ja_inscrito: 'Este WhatsApp já respondeu ao convite.',
  interno: 'Não conseguimos registrar agora. Tente de novo em instantes.',
};
function falha(req: Request, status: number, erro: string) {
  return resposta(req, status, { ok: false, erro, mensagem: MENSAGENS[erro] ?? MENSAGENS.interno });
}
function txt(v: unknown, max: number): string {
  return typeof v === 'string' ? v.replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, max) : '';
}
function digitos(v: unknown): string {
  let d = typeof v === 'string' ? v.replace(/\D/g, '') : '';
  if (/^55[1-9][1-9]\d{8,9}$/.test(d)) d = d.slice(2);
  return /^[1-9][1-9](\d{8}|9\d{8})$/.test(d) ? d : '';
}

Deno.serve(async (req) => {
  try {
    const c = await iniciarPublico(req, 4_000);
    if (c instanceof Response) return c;

    // Robô preencheu o campo escondido: responde como sucesso e não grava nada.
    if (txt(c._gotcha, 200) || txt(c.website, 200)) return resposta(req, 200, { ok: true, situacao: 'inscrito' });

    const dados = {
      evento: EVENTO,
      nome: txt(c.nome, 120),
      whatsapp: digitos(c.whatsapp),
      email: txt(c.email, 254).toLowerCase(),
      resposta: c.resposta === 'sim' ? 'sim' : c.resposta === 'nao' ? 'nao' : '',
      acompanhante_nome: c.resposta === 'sim' ? txt(c.acompanhante_nome, 120) : '',
    };
    if (dados.nome.length < 3 || !dados.whatsapp || !dados.resposta || !EMAIL.test(dados.email)
        || (dados.acompanhante_nome && dados.acompanhante_nome.length < 3)) return falha(req, 400, 'dados');

    if (!(await captchaValido(req, c.captchaToken, 'confraternizacao'))) return falha(req, 403, 'captcha');

    const sb = servidor();
    const { data: permitido, error: el } = await sb.rpc('permitir_envio', {
      chave: await chaveOrigem(req), acao: 'festa', maximo: 30, janela_segundos: 600,
    });
    if (el) throw new Error('limite: ' + el.code);
    if (permitido !== true) return falha(req, 429, 'limite');

    const r = await sb.rpc('festa_responder', { dados });
    if (r.error || !r.data) throw new Error('registrar: ' + (r.error?.code ?? 'vazio'));
    if (r.data.ok !== true) {
      const erro = ['dados', 'encerradas', 'lotado', 'ja_inscrito'].includes(r.data.erro) ? r.data.erro : 'interno';
      return falha(req, erro === 'dados' ? 400 : 409, erro);
    }
    if (typeof r.data.id === 'string') {
      emSegundoPlano(enviarConfirmacao(sb, r.data.id, { forcar: false, ator: null }).catch((e) => {
        console.error('confraternizacao: e-mail falhou', (e as Error).message);
      }));
    }
    return resposta(req, 200, { ok: true, situacao: r.data.situacao });
  } catch (e) {
    console.error('confraternizacao: erro interno', (e as Error).message);
    return falha(req, 500, 'interno');
  }
});
