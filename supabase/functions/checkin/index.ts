// checkin · página da recepção /academiadevirtudes/recepcao/#t=TOKEN (dia do encontro; sem login).
// Migration 0015. O token vem do link criado no painel (aba Inscrições → "Link da recepção");
// no banco fica só o hash. Sem CAPTCHA (a recepção marca dezenas de pessoas seguidas):
// a proteção é o token de 256 bits + o limite por IP.
//
// Corpo: { token, acao: "listar" }
//     ou { token, acao: "marcar", id, campo: "checkin_em" | "fralda_entregue_em" | "acompanhante_checkin_em"
//          | "acompanhante_fralda_entregue_em", marcar: true | false }
// Resposta: listar → { ok: true, evento, expira_em, pessoas: [...] }
//           marcar → { ok: true, pessoa }
//           ou { ok: false, erro?: "dados" | "limite" | "interno" } (link inválido, vencido ou revogado: só { ok: false }).
// Logs sem dados pessoais.
import { resposta, servidor } from '../_shared/comum.ts';
import { chaveOrigem, iniciarPublico } from '../_shared/publico.ts';

const TOKEN = /^[A-Za-z0-9_-]{40,64}$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const CAMPOS = new Set(['checkin_em', 'fralda_entregue_em', 'acompanhante_checkin_em', 'acompanhante_fralda_entregue_em']);

Deno.serve(async (req) => {
  try {
    const c = await iniciarPublico(req, 2_000);
    if (c instanceof Response) return c;

    const token = typeof c.token === 'string' ? c.token : '';
    if (!TOKEN.test(token)) return resposta(req, 200, { ok: false });
    const acao = c.acao === 'marcar' ? 'marcar' : c.acao === 'listar' ? 'listar' : '';
    if (!acao) return resposta(req, 400, { ok: false, erro: 'dados' });

    const sb = servidor();
    // Generoso: a recepção atualiza a lista a cada 30 s e marca muita gente seguida, às vezes em 2 ou 3 aparelhos na mesma rede.
    const { data: permitido, error: el } = await sb.rpc('permitir_envio', {
      chave: await chaveOrigem(req), acao: 'checkin', maximo: 900, janela_segundos: 600,
    });
    if (el) throw new Error('limite: ' + el.code);
    if (permitido !== true) return resposta(req, 429, { ok: false, erro: 'limite' });

    if (acao === 'listar') {
      const { data, error } = await sb.rpc('checkin_lista', { token });
      if (error) throw new Error('listar: ' + error.code);
      return resposta(req, 200, data ?? { ok: false });
    }

    const id = typeof c.id === 'string' && UUID.test(c.id) ? c.id : '';
    const campo = typeof c.campo === 'string' && CAMPOS.has(c.campo) ? c.campo : '';
    if (!id || !campo || typeof c.marcar !== 'boolean') return resposta(req, 400, { ok: false, erro: 'dados' });
    const { data, error } = await sb.rpc('checkin_marcar', { token, inscricao: id, campo, marcar: c.marcar });
    if (error) throw new Error('marcar: ' + error.code);
    return resposta(req, 200, data ?? { ok: false });
  } catch (e) {
    console.error('checkin: erro interno', (e as Error).message);
    return resposta(req, 500, { ok: false, erro: 'interno' });
  }
});
