/*
  /academiadevirtudes/aluno/biblioteca/  · Biblioteca GPM (26/11/2026)
  Vitrine de livros recomendados por Eduardo Pitombo Mesquita, sem preço: cada livro leva para a
  página dele na Amazon (link de associado da GPM). Filtros por categoria, busca por título/autor,
  detalhe do livro num diálogo acessível (também por ?livro=<id>) e, abaixo, os materiais (PDFs)
  da trilha "Biblioteca GPM".
  - Links externos: só https de domínios da Amazon (C.linkAmazon), target _blank e
    rel "sponsored noopener noreferrer". Sem link: "Em breve na loja" (desabilitado).
  - Tudo por textContent; capa sem imagem vira uma capa tipográfica (cor por classe, sem style inline).
*/
(function () {
  'use strict';

  var AC = window.AC;
  var C = window.AcademiaConteudo;
  var CFG = window.ACADEMIA_CONFIG;
  var h = AC.h;
  var $ = AC.$;
  var CATEGORIAS = ['Eficácia e método', 'Equipes e cultura', 'Mercado', 'Decisão e risco', 'Caráter'];
  var REL = 'sponsored noopener noreferrer';
  var estado = { livros: [], filtro: 'Todos', termo: '' };

  window.AcademiaAuth.proteger().then(function (ctx) {
    window.AcademiaLayout.montar(ctx);
    return Promise.all([C.livros(), C.trilhas(), C.aulas(), C.progresso(ctx.perfil.id), C.documentosTrilha().catch(function () { return []; }), C.anexos().catch(function () { return []; })]);
  }).then(function (r) {
    estado.livros = (r[0] || []).filter(function (l) { return l.publicado; });
    montarEstante();
    montarFiltros();
    listar();
    materiais(C.organizar(r[1], r[2], r[3]), r[4] || [], r[5] || []);
    $('#bi-busca').addEventListener('input', function () { estado.termo = C.normalizar(this.value.trim()); listar(); });
    $('#bi-fechar').addEventListener('click', function () { $('#bi-detalhe').close(); });
    $('#bi-detalhe').addEventListener('close', function () {
      if (AC.parametro('livro')) history.replaceState(null, '', location.pathname);
    });
    window.addEventListener('popstate', abrirPeloEndereco);
    abrirPeloEndereco();
  }).catch(function (err) { C.erro($('#bi-grade'), err); });

  /* ---------- Capa: imagem enviada ou capa tipográfica ---------- */
  function corDe(id) {
    var s = 0;
    String(id).split('').forEach(function (c) { s = (s * 31 + c.charCodeAt(0)) >>> 0; });
    return 'ac-livro-capa--c' + (s % 8 + 1);
  }
  function capa(l, grande) {
    var url = C.capaUrl(l.capa_path);
    var caixa = h('span', { class: 'ac-livro-capa' + (grande ? ' ac-livro-capa--grande' : '') + (url ? '' : ' ac-livro-capa--tipo ' + corDe(l.id)) });
    if (url) {
      var img = h('img', { class: 'ac-livro-capa__img', src: url, alt: '', loading: 'lazy', decoding: 'async' });
      img.addEventListener('error', function () {
        AC.limpar(caixa);
        caixa.classList.add('ac-livro-capa--tipo', corDe(l.id));
        tipografica(caixa, l);
      });
      caixa.appendChild(img);
    } else {
      tipografica(caixa, l);
    }
    return caixa;
  }
  function tipografica(caixa, l) {
    caixa.appendChild(h('span', { class: 'ac-livro-capa__titulo', 'aria-hidden': 'true' }, l.titulo));
    caixa.appendChild(h('span', { class: 'ac-livro-capa__autor', 'aria-hidden': 'true' }, l.autor));
  }

  function botaoAmazon(l, rotulo, extra) {
    var url = C.linkAmazon(l.link_amazon);
    if (!url) return h('span', { class: 'ac-btn ac-btn--mini ac-livro__embreve' + (extra ? ' ' + extra : ''), 'aria-disabled': 'true' }, 'Em breve na loja');
    return h('a', { class: 'ac-btn ac-btn--mini ac-livro__amazon' + (extra ? ' ' + extra : ''), href: url, target: '_blank', rel: REL,
      'aria-label': rotulo + ': ' + l.titulo + ' (abre a Amazon em outra aba)' }, rotulo + ' ↗');
  }

  /* ---------- Cabeçalho: pequena estante com 4 capas ---------- */
  function montarEstante() {
    var est = AC.limpar($('#bi-estante'));
    estado.livros.slice(0, 4).forEach(function (l) { est.appendChild(capa(l)); });
    est.hidden = !estado.livros.length;
  }

  /* ---------- Filtros por categoria ---------- */
  function montarFiltros() {
    var caixa = AC.limpar($('#bi-chips'));
    var usadas = {};
    estado.livros.forEach(function (l) { usadas[l.categoria] = true; });
    var lista = ['Todos'].concat(CATEGORIAS.filter(function (c) { return usadas[c]; }))
      .concat(Object.keys(usadas).filter(function (c) { return CATEGORIAS.indexOf(c) < 0; }).sort());
    lista.forEach(function (c) {
      var b = h('button', { type: 'button', class: 'ac-chip', 'aria-pressed': c === estado.filtro ? 'true' : 'false' }, c);
      b.addEventListener('click', function () {
        estado.filtro = c;
        AC.$$('#bi-chips .ac-chip').forEach(function (x) { x.setAttribute('aria-pressed', x === b ? 'true' : 'false'); });
        listar();
      });
      caixa.appendChild(b);
    });
    caixa.hidden = lista.length < 3;
  }

  /* ---------- Grade de livros ---------- */
  function listar() {
    var grade = AC.limpar($('#bi-grade'));
    var lista = estado.livros.filter(function (l) {
      if (estado.filtro !== 'Todos' && l.categoria !== estado.filtro) return false;
      return !estado.termo || C.normalizar(l.titulo + ' ' + l.autor).indexOf(estado.termo) >= 0;
    });
    var n = estado.livros.length;
    $('#bi-titulo').textContent = estado.filtro === 'Todos' ? 'Todos os livros' : estado.filtro;
    $('#bi-conta').textContent = !n ? '' : lista.length + (lista.length === 1 ? ' livro' : ' livros') + ' · clique no livro para ler a descrição e comprar na Amazon.';
    if (!n) { grade.appendChild(h('li', { class: 'ac-livros__vazio' }, C.vazio('Os primeiros livros da Biblioteca GPM aparecem aqui em breve.'))); return; }
    if (!lista.length) { grade.appendChild(h('li', { class: 'ac-livros__vazio' }, C.vazio('Nenhum livro encontrado. Tente outra palavra ou categoria.'))); return; }
    lista.forEach(function (l) {
      var abrirCapa = h('button', { type: 'button', class: 'ac-livro__capa-botao', tabindex: '-1', 'aria-hidden': 'true' }, capa(l));
      var abrirTitulo = h('button', { type: 'button', class: 'ac-livro__titulo', 'aria-haspopup': 'dialog' }, l.titulo);
      [abrirCapa, abrirTitulo].forEach(function (b) { b.addEventListener('click', function () { abrir(l, true); }); });
      grade.appendChild(h('li', { class: 'ac-livro' },
        abrirCapa,
        l.palavra ? h('span', { class: 'ac-livro__palavra' }, l.palavra) : null,
        h('h3', { class: 'ac-livro__h' }, abrirTitulo),
        h('p', { class: 'ac-livro__autor' }, l.autor),
        botaoAmazon(l, 'Ver na Amazon')));
    });
  }

  /* ---------- Detalhe do livro (diálogo; também por ?livro=) ---------- */
  function abrir(l, gravarEndereco) {
    var dlg = $('#bi-detalhe');
    AC.limpar($('#bi-detalhe-capa')).appendChild(capa(l, true));
    $('#bi-detalhe-rotulo').textContent = [l.categoria, l.palavra ? 'Palavra: ' + l.palavra : ''].filter(Boolean).join(' · ');
    $('#bi-detalhe-titulo').textContent = l.titulo;
    $('#bi-detalhe-autor').textContent = l.autor;
    $('#bi-detalhe-descricao').textContent = l.descricao || '';
    var acoes = AC.limpar($('#bi-detalhe-comprar'));
    acoes.appendChild(botaoAmazon(l, 'Comprar na Amazon', 'ac-livro__comprar'));
    if (gravarEndereco) history.pushState({ livro: l.id }, '', location.pathname + '?livro=' + encodeURIComponent(l.id));
    if (!dlg.open) dlg.showModal();
    $('#bi-detalhe-titulo').focus();
  }
  function abrirPeloEndereco() {
    var id = AC.parametro('livro');
    var dlg = $('#bi-detalhe');
    var l = C.idValido(id) ? estado.livros.filter(function (x) { return x.id === id; })[0] : null;
    if (l) abrir(l, false);
    else if (dlg.open) dlg.close();
  }

  /* ---------- Materiais da Biblioteca (PDFs da trilha "Biblioteca GPM") ---------- */
  function materiais(org, docs, anexos) {
    var x = org.trilhas.filter(function (y) { return C.ehBiblioteca(y.trilha); })[0];
    if (!x) return;
    var itens = [];
    docs.filter(function (d) { return d.modulo_id === x.trilha.id; }).forEach(function (d) {
      itens.push({ arq: { caminho: d.arquivo_path, nome: d.nome, tamanho: d.tamanho }, descricao: d.descricao });
    });
    x.aulas.forEach(function (a) {
      if (a.tipo === 'pdf' && a.arquivo_path) itens.push({ arq: { caminho: a.arquivo_path, nome: a.arquivo_nome || a.titulo, tamanho: a.arquivo_tamanho }, aula: a });
      anexos.filter(function (n) { return n.conteudo_id === a.id; }).forEach(function (n) {
        itens.push({ arq: { caminho: n.arquivo_path, nome: n.nome, tamanho: n.tamanho }, aula: a });
      });
    });
    var videos = x.aulas.filter(function (a) { return a.tipo !== 'pdf'; });
    if (!itens.length && !videos.length) return;
    var secao = $('#bi-materiais');
    var ul = h('ul', { class: 'ac-docs' });
    itens.forEach(function (i) {
      ul.appendChild(h('li', { class: 'ac-doc' }, C.botoesArquivo(i.arq),
        i.descricao ? h('p', { class: 'ac-doc__descricao' }, i.descricao) : null,
        i.aula ? h('p', { class: 'ac-doc__descricao' }, h('a', { href: CFG.rotas.aula + '?id=' + encodeURIComponent(i.aula.id) }, 'Ver a aula: ' + i.aula.titulo)) : null));
    });
    if (itens.length) secao.appendChild(ul);
    if (videos.length) {
      var grade = h('ul', { class: 'ac-grade ac-bi-videos' });
      videos.forEach(function (a) { grade.appendChild(h('li', null, C.cardAula(a, { trilha: x.trilha }))); });
      secao.appendChild(grade);
      C.ajustarBarras(grade);
    }
    secao.hidden = false;
  }
})();
