/*
  Painel · aba Comentários (moderação depois da publicação)
  - Os mais recentes, com filtro por trilha e aula; denunciados primeiro.
  - Ações: Ocultar / Mostrar / Fixar no topo / Excluir (função admin_moderar_comentario,
    que confere admin com MFA e registra na auditoria) e Responder como Equipe GPM.
  - O admin lê as tabelas comentarios e comentario_denuncias direto (a RLS só libera admin com MFA).
  Tudo com textContent; nenhum dado vira HTML.
*/
(function () {
  'use strict';

  var AC = window.AC;
  var ADM = window.AcademiaAdmin;
  var C = window.AcademiaConteudo;
  var CFG = window.ACADEMIA_CONFIG;
  var h = AC.h;
  var $ = AC.$;
  var LIMITE = 500;
  var dados = { comentarios: [], denuncias: {}, carregado: false };

  function sb() { return ADM.sb(); }
  function ok(r) { if (r.error) throw r.error; return r.data; }

  function carregar() {
    $('#co-lista').setAttribute('aria-busy', 'true');
    return Promise.all([
      sb().from('comentarios').select('id, conteudo_id, autor_nome, autor_equipe, pai_id, texto, criado_em, editado_em, oculto, fixado, apagado')
        .order('criado_em', { ascending: false }).limit(LIMITE).then(ok),
      sb().from('comentario_denuncias').select('comentario_id, motivo, criado_em').then(ok)
    ]).then(function (r) {
      dados.comentarios = r[0] || [];
      dados.denuncias = {};
      (r[1] || []).forEach(function (d) { (dados.denuncias[d.comentario_id] = dados.denuncias[d.comentario_id] || []).push(d); });
      dados.carregado = true;
      preencherFiltros();
      listar();
    }).catch(ADM.falha).then(function () { $('#co-lista').removeAttribute('aria-busy'); });
  }

  function aulaDe(c) { return ADM.estado.conteudos.filter(function (a) { return a.id === c.conteudo_id; })[0] || null; }

  function preencherFiltros() {
    var selT = $('#co-trilha'), atualT = selT.value;
    AC.limpar(selT);
    selT.appendChild(h('option', { value: '' }, 'Todas as trilhas'));
    ADM.estado.modulos.forEach(function (m) { selT.appendChild(h('option', { value: m.id }, m.titulo)); });
    selT.value = atualT;
    preencherAulas();
  }
  function preencherAulas() {
    var trilha = $('#co-trilha').value;
    var selA = $('#co-aula'), atualA = selA.value;
    AC.limpar(selA);
    selA.appendChild(h('option', { value: '' }, 'Todas as aulas'));
    var comConversa = {};
    dados.comentarios.forEach(function (c) { comConversa[c.conteudo_id] = true; });
    ADM.estado.conteudos.filter(function (a) { return comConversa[a.id] && (!trilha || a.modulo_id === trilha); })
      .forEach(function (a) { selA.appendChild(h('option', { value: a.id }, a.titulo)); });
    if (AC.$$('option', selA).some(function (o) { return o.value === atualA; })) selA.value = atualA;
  }

  function listar() {
    var ul = AC.limpar($('#co-lista'));
    var trilha = $('#co-trilha').value, aula = $('#co-aula').value, so = $('#co-so-denunciados').checked;
    var lista = dados.comentarios.filter(function (c) {
      var a = aulaDe(c);
      if (aula && c.conteudo_id !== aula) return false;
      if (trilha && (!a || a.modulo_id !== trilha)) return false;
      if (so && !(dados.denuncias[c.id] || []).length) return false;
      return true;
    });
    // Denunciados (ainda visíveis) primeiro; depois os mais recentes
    lista.sort(function (x, y) {
      var dx = (dados.denuncias[x.id] || []).length && !x.oculto ? 1 : 0;
      var dy = (dados.denuncias[y.id] || []).length && !y.oculto ? 1 : 0;
      if (dx !== dy) return dy - dx;
      return String(y.criado_em).localeCompare(String(x.criado_em));
    });
    var pendentes = dados.comentarios.filter(function (c) { return (dados.denuncias[c.id] || []).length && !c.oculto; }).length;
    $('#co-resumo').textContent = dados.comentarios.length + ' comentário' + (dados.comentarios.length === 1 ? '' : 's') +
      (dados.comentarios.length >= LIMITE ? ' (os ' + LIMITE + ' mais recentes)' : '') +
      ' · ' + pendentes + ' denunciado' + (pendentes === 1 ? '' : 's') + ' aguardando análise';
    if (!lista.length) { ul.appendChild(h('li', null, C.vazio(dados.comentarios.length ? 'Nenhum comentário com esses filtros.' : 'Nenhum comentário ainda.'))); return; }
    lista.forEach(function (c) { ul.appendChild(linha(c)); });
  }

  function linha(c) {
    var a = aulaDe(c);
    var t = a ? ADM.trilhaDe(a) : null;
    var den = dados.denuncias[c.id] || [];
    var espaco = h('div', { class: 'co-resposta' });
    function acao(rotulo, nome, classe, confirmar) {
      var b = h('button', { type: 'button', class: 'ac-btn ac-btn--mini ' + (classe || 'ac-btn--contorno') }, rotulo);
      b.addEventListener('click', function () {
        if (confirmar && !ADM.confirmar(confirmar)) return;
        AC.ocupado(b, true, 'Salvando…');
        sb().rpc('admin_moderar_comentario', { comentario: c.id, acao: nome }).then(ok)
          .then(function () { ADM.msg('Pronto: ' + rotulo.toLowerCase() + '.', 'ok'); return carregar(); })
          .catch(function (e) { AC.ocupado(b, false); ADM.falha(e); });
      });
      return b;
    }
    var responder = h('button', { type: 'button', class: 'ac-btn ac-btn--mini' }, 'Responder como Equipe GPM');
    responder.addEventListener('click', function () {
      AC.limpar(espaco);
      var id = 'co-resp-' + c.id;
      var campo = h('textarea', { class: 'ac-input ac-textarea', id: id, maxlength: '2000', rows: '3' });
      var enviar = h('button', { type: 'submit', class: 'ac-btn ac-btn--mini' }, 'Publicar resposta');
      var cancelar = h('button', { type: 'button', class: 'ac-btn ac-btn--mini ac-btn--contorno' }, 'Cancelar');
      cancelar.addEventListener('click', function () { AC.limpar(espaco); responder.focus(); });
      var form = h('form', { class: 'co-form', novalidate: true },
        h('label', { for: id, class: 'ac-rotulo' }, 'Resposta da Equipe GPM (aparece com o selo "Equipe GPM")'), campo,
        h('div', { class: 'ac-linha-acoes ac-linha-acoes--compacta' }, enviar, cancelar));
      form.addEventListener('submit', function (e) {
        e.preventDefault();
        var texto = campo.value.trim();
        if (!texto) { campo.focus(); return; }
        AC.ocupado(enviar, true, 'Publicando…');
        // Responde sempre no primeiro nível (a conversa tem um nível de respostas)
        sb().rpc('comentario_publicar', { aula: c.conteudo_id, texto: texto, pai: c.pai_id || c.id }).then(ok)
          .then(function () { ADM.msg('Resposta publicada.', 'ok'); return carregar(); })
          .catch(function (err) { AC.ocupado(enviar, false); ADM.falha(err); });
      });
      espaco.appendChild(form);
      campo.focus();
    });
    var selos = h('span', { class: 'in-selos' },
      c.pai_id ? h('span', { class: 'ac-selo ac-selo--mini' }, 'Resposta') : null,
      c.autor_equipe ? h('span', { class: 'ac-selo ac-selo--mini ac-selo--equipe' }, 'Equipe GPM') : null,
      c.fixado ? h('span', { class: 'ac-selo ac-selo--mini' }, 'Fixado') : null,
      c.oculto ? h('span', { class: 'ac-selo ac-selo--mini ac-selo--alerta' }, 'Oculto') : null,
      c.apagado ? h('span', { class: 'ac-selo ac-selo--mini' }, 'Removido pelo autor') : null,
      den.length ? h('span', { class: 'ac-selo ac-selo--mini ac-selo--alerta' }, den.length + (den.length === 1 ? ' denúncia' : ' denúncias')) : null);
    var motivos = den.filter(function (d) { return d.motivo; }).map(function (d) { return d.motivo; });
    return h('li', { class: 'ac-linha-admin co-linha' + (den.length && !c.oculto ? ' co-linha--denunciado' : '') },
      h('div', { class: 'ac-linha-admin__texto' },
        h('p', { class: 'ac-meta' }, (t ? t.titulo + ' · ' : '') + (a ? a.titulo : 'Aula excluída') + ' · ' + C.data(c.criado_em, true) + (c.editado_em ? ' (editado)' : '')),
        h('p', { class: 'co-autor' }, h('strong', null, c.autor_nome || '—'), ' ', selos),
        c.texto ? h('p', { class: 'co-texto' }, c.texto) : null,
        motivos.length ? h('p', { class: 'ac-meta' }, 'Motivo das denúncias: ' + motivos.join(' · ')) : null,
        espaco),
      h('div', { class: 'ac-acoes-linha' },
        a ? h('a', { class: 'ac-btn ac-btn--mini ac-btn--contorno', href: CFG.rotas.aula + '?id=' + encodeURIComponent(a.id) + '#comentario-' + c.id, target: '_blank', rel: 'noopener noreferrer' }, 'Ver na aula') : null,
        c.apagado ? null : (c.oculto ? acao('Mostrar', 'mostrar') : acao('Ocultar', 'ocultar')),
        !c.pai_id && !c.apagado && !c.oculto ? (c.fixado ? acao('Desafixar', 'desafixar') : acao('Fixar no topo', 'fixar')) : null,
        !c.apagado && !c.oculto ? responder : null,
        acao('Excluir', 'excluir', 'ac-btn--perigo', 'Excluir este comentário' + (c.pai_id ? '' : ' e as respostas dele') + '? Não dá para desfazer.')));
  }

  ADM.registrar('comentarios', {
    iniciar: function () {
      $('#co-trilha').addEventListener('change', function () { preencherAulas(); listar(); });
      $('#co-aula').addEventListener('change', listar);
      $('#co-so-denunciados').addEventListener('change', listar);
      $('#co-atualizar').addEventListener('click', carregar);
    },
    mostrar: function () { if (!dados.carregado) carregar(); else listar(); },
    recarregar: carregar
  });
})();
