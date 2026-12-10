/*
  Painel · aba Avaliações (migration 0014)
  - Avaliação das aulas (anônima): NPS da Academia, média de cada aula, comentários.
  - Pré-inscrições do próximo ciclo (identificadas): lista e CSV.
  Os dados chegam pela página /academiadevirtudes/avaliacao/ (Edge Function "avaliacao").
  Só leitura: admin com MFA (RLS). A exportação de CSV fica registrada na auditoria.
  Tudo por textContent / criação de elementos.
*/
(function () {
  'use strict';

  var AC = window.AC;
  var ADM = window.AcademiaAdmin;
  var h = AC.h;
  var $ = AC.$;
  var AULAS = [
    { n: 1, campo: 'nota_aula1', titulo: 'Aula 1 · Os quatro perfis diante da IA' },
    { n: 2, campo: 'nota_aula2', titulo: 'Aula 2 · Essência humana' },
    { n: 3, campo: 'nota_aula3', titulo: 'Aula 3 · Potencial artificial' }
  ];
  var dados = { avaliacoes: [], pre: [] };

  function sb() { return ADM.sb(); }
  function ok(r) { if (r.error) throw r.error; return r.data; }
  function plural(n, um, varios) { return n + ' ' + (n === 1 ? um : varios); }
  function numero(valor, rotulo) { return h('div', { class: 'ac-numero' }, h('strong', null, String(valor)), h('span', null, rotulo)); }
  function telefone(d) {
    d = String(d || '');
    if (d.length === 11) return '(' + d.slice(0, 2) + ') ' + d.slice(2, 7) + '-' + d.slice(7);
    if (d.length === 10) return '(' + d.slice(0, 2) + ') ' + d.slice(2, 6) + '-' + d.slice(6);
    return d;
  }
  function dataHora(iso) {
    return iso ? new Intl.DateTimeFormat('pt-BR', { day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit', timeZone: 'America/Sao_Paulo' }).format(new Date(iso)) : '';
  }
  function media(lista) {
    if (!lista.length) return '–';
    return (lista.reduce(function (s, x) { return s + x; }, 0) / lista.length).toFixed(1).replace('.', ',');
  }

  function carregar() {
    $('#av-resumo').textContent = 'Carregando…';
    return Promise.all([
      sb().from('avaliacoes_academia').select('*').order('criado_em', { ascending: false }).then(ok),
      sb().from('pre_inscricoes').select('*').order('criado_em', { ascending: false }).then(ok)
    ]).then(function (r) {
      dados.avaliacoes = r[0] || [];
      dados.pre = r[1] || [];
      mostrar();
    }).catch(function (err) {
      $('#av-resumo').textContent = '';
      if (err && (err.code === '42P01' || err.code === 'PGRST205' || /does not exist|schema cache/i.test(err.message || ''))) {
        ADM.msg('As tabelas de avaliação ainda não existem no banco. Rode a migration 0014 no Supabase.', 'erro');
      } else ADM.falha(err);
    });
  }

  function mostrar() {
    var av = dados.avaliacoes, pre = dados.pre;
    var notas = av.map(function (a) { return a.nota_nps; });
    var prom = notas.filter(function (n) { return n >= 9; }).length;
    var detr = notas.filter(function (n) { return n <= 6; }).length;
    var nps = notas.length ? Math.round((prom - detr) * 100 / notas.length) : '–';
    $('#av-resumo').textContent = plural(av.length, 'avaliação recebida', 'avaliações recebidas') + ' · ' + plural(pre.length, 'pré-inscrição', 'pré-inscrições') + '.';

    var caixa = AC.limpar($('#av-numeros'));
    caixa.appendChild(numero(nps, 'NPS da Academia (' + plural(notas.length, 'resposta', 'respostas') + ')'));
    caixa.appendChild(numero(media(notas), 'Nota média de recomendação'));
    caixa.appendChild(numero(prom + ' / ' + (notas.length - prom - detr) + ' / ' + detr, 'Promotores / neutros / detratores'));
    caixa.appendChild(numero(pre.length, 'Pré-inscrições 2027'));

    var aulas = AC.limpar($('#av-aulas'));
    AULAS.forEach(function (x) {
      var vals = av.map(function (a) { return a[x.campo]; }).filter(function (v) { return typeof v === 'number'; });
      var faltou = av.filter(function (a) { return (a.nao_participou || []).indexOf(x.n) >= 0; }).length;
      aulas.appendChild(numero(media(vals), x.titulo + ' · ' + plural(vals.length, 'nota', 'notas') + (faltou ? ' · ' + faltou + ' não participou' : '')));
    });

    var com = AC.limpar($('#av-comentarios'));
    var comTexto = av.filter(function (a) { return a.comentario; });
    if (!comTexto.length) com.appendChild(h('li', { class: 'ac-meta' }, 'Nenhum comentário ainda.'));
    comTexto.forEach(function (a) {
      com.appendChild(h('li', { class: 'ac-linha-admin' },
        h('div', { class: 'ac-linha-admin__texto' },
          h('strong', null, 'Nota ' + a.nota_nps), ' ',
          h('span', { class: 'ac-meta' }, dataHora(a.criado_em)),
          h('p', { class: 'co-texto' }, a.comentario))));
    });

    var lista = AC.limpar($('#av-pre-lista'));
    if (!pre.length) lista.appendChild(h('li', { class: 'ac-meta' }, 'Nenhuma pré-inscrição ainda.'));
    pre.forEach(function (p) {
      lista.appendChild(h('li', { class: 'ac-linha-admin' },
        h('div', { class: 'ac-linha-admin__texto' },
          h('strong', null, p.nome), h('br'),
          h('span', { class: 'ac-meta' }, [telefone(p.whatsapp), p.email, p.empresa, dataHora(p.criado_em), p.envios > 1 ? p.envios + ' envios' : ''].filter(Boolean).join(' · ')))));
    });
  }

  function exportar(lista, botao) {
    var linhas;
    if (lista === 'avaliacoes') {
      linhas = [['Recebida em', 'Nota da Academia (NPS)', 'Categoria'].concat(AULAS.map(function (x) { return x.titulo; })).concat(['Comentário'])];
      dados.avaliacoes.forEach(function (a) {
        var cat = a.nota_nps >= 9 ? 'Promotor' : a.nota_nps >= 7 ? 'Neutro' : 'Detrator';
        linhas.push([dataHora(a.criado_em), a.nota_nps, cat].concat(AULAS.map(function (x) {
          return (a.nao_participou || []).indexOf(x.n) >= 0 ? 'Não participou' : (typeof a[x.campo] === 'number' ? a[x.campo] : '');
        })).concat([a.comentario || '']));
      });
    } else {
      linhas = [['Nome', 'WhatsApp', 'E-mail', 'Empresa', 'Pré-inscrito em', 'Envios', 'Consentimento em']];
      dados.pre.forEach(function (p) {
        linhas.push([p.nome, telefone(p.whatsapp), p.email, p.empresa || '', dataHora(p.criado_em), p.envios, dataHora(p.consentimento_em)]);
      });
    }
    AC.ocupado(botao, true, 'Exportando…');
    sb().rpc('admin_registrar_exportacao_avaliacoes', { lista: lista, linhas: linhas.length - 1 }).then(ok).then(function () {
      ADM.csv((lista === 'avaliacoes' ? 'avaliacoes-academia-2026-' : 'pre-inscricoes-2027-') + new Date().toISOString().slice(0, 10) + '.csv', linhas);
      ADM.msg('CSV exportado (' + plural(linhas.length - 1, 'linha', 'linhas') + '). A exportação ficou registrada na auditoria.', 'ok');
    }).catch(ADM.falha).then(function () { AC.ocupado(botao, false); });
  }

  ADM.registrar('avaliacoes', {
    iniciar: function () {
      $('#av-atualizar').addEventListener('click', carregar);
      $('#av-csv-avaliacoes').addEventListener('click', function () { exportar('avaliacoes', this); });
      $('#av-csv-pre').addEventListener('click', function () { exportar('pre_inscricoes', this); });
    },
    mostrar: carregar,
    recarregar: carregar
  });
})();
