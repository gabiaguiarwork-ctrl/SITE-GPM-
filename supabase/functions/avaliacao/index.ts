// avaliacao · avaliação das aulas da Academia (anônima) e pré-inscrição no próximo ciclo (identificada).
// Página: /academiadevirtudes/avaliacao/ (pública, sem login). Migration 0014.
//
// Corpo: { tipo: "avaliacao", nota_aula1?, nota_aula2?, nota_aula3?, nao_participou?: number[], nota_nps, comentario?, captchaToken }
//     ou { tipo: "pre_inscricao", nome, whatsapp, email, empresa?, consentimento: true, captchaToken, website? }
// Resposta: { ok: true } ou { ok: false, erro: "dados" | "captcha" | "limite" | "interno", mensagem }
// A avaliação não guarda nada que identifique a pessoa (nem IP). Logs sem dados pessoais.
import { resposta, servidor } from '../_shared/comum.ts';
import { captchaValido, chaveOrigem, iniciarPublico } from '../_shared/publico.ts';

const CICLO_AVALIACAO = '2026';
const CICLO_PRE = '2027';
const EMAIL = /^[^\s@]{1,64}@[^\s@]{1,190}\.[^\s@]{2,}$/;

const MENSAGENS: Record<string, string> = {
  dados: 'Algum dado não está no formato esperado. Confira e envie de novo.',
  captcha: 'Não foi possível confirmar que você não é um robô. Tente de novo.',
  limite: 'Muitas tentativas em pouco tempo. Aguarde alguns minutos e tente de novo.',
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
function nota(v: unknown): number | null {
  return typeof v === 'number' && Number.isInteger(v) && v >= 0 && v <= 10 ? v : null;
}

Deno.serve(async (req) => {
  try {
    const c = await iniciarPublico(req, 8_000);
    if (c instanceof Response) return c;
    const tipo = c.tipo === 'pre_inscricao' ? 'pre_inscricao' : c.tipo === 'avaliacao' ? 'avaliacao' : '';
    if (!tipo) return falha(req, 400, 'dados');

    // Robô preencheu o campo escondido: responde como sucesso e não grava nada.
    if (txt(c.website, 200) || txt(c._gotcha, 200)) return resposta(req, 200, { ok: true });

    if (!(await captchaValido(req, c.captchaToken, 'avaliacao'))) return falha(req, 403, 'captcha');

    const sb = servidor();
    // Limite generoso: no dia do encontro, muita gente envia da mesma rede (mesmo IP).
    const { data: permitido, error: el } = await sb.rpc('permitir_envio', {
      chave: await chaveOrigem(req), acao: 'avaliacao_' + tipo, maximo: 80, janela_segundos: 600,
    });
    if (el) throw new Error('limite: ' + el.code);
    if (permitido !== true) return falha(req, 429, 'limite');

    let r;
    if (tipo === 'avaliacao') {
      const nps = nota(c.nota_nps);
      if (nps === null) return falha(req, 400, 'dados');
      const nao = Array.isArray(c.nao_participou)
        ? [...new Set(c.nao_participou.filter((x): x is number => x === 1 || x === 2 || x === 3))]
        : [];
      r = await sb.rpc('avaliacao_registrar', { dados: {
        ciclo: CICLO_AVALIACAO,
        nota_aula1: nota(c.nota_aula1), nota_aula2: nota(c.nota_aula2), nota_aula3: nota(c.nota_aula3),
        nao_participou: nao, nota_nps: nps,
        comentario: typeof c.comentario === 'string' ? c.comentario.replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/g, '').trim().slice(0, 1500) : '',
        origem: 'qr-encontro-3',
      } });
    } else {
      const dados = {
        ciclo: CICLO_PRE,
        nome: txt(c.nome, 120),
        whatsapp: digitos(c.whatsapp),
        email: txt(c.email, 254).toLowerCase(),
        empresa: txt(c.empresa, 120),
        consentimento: c.consentimento === true,
        origem: 'qr-encontro-3',
      };
      if (!dados.consentimento || dados.nome.length < 3 || !dados.whatsapp || !EMAIL.test(dados.email)) return falha(req, 400, 'dados');
      r = await sb.rpc('pre_inscricao_registrar', { dados });
    }
    if (r.error || !r.data) throw new Error('registrar: ' + (r.error?.code ?? 'vazio'));
    if (r.data.ok !== true) return falha(req, 400, 'dados');
    return resposta(req, 200, { ok: true });
  } catch (e) {
    console.error('avaliacao: erro interno', (e as Error).message);
    return falha(req, 500, 'interno');
  }
});
