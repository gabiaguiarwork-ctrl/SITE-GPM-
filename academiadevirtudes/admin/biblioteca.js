/*
  Painel · aba Biblioteca (Biblioteca GPM: livros com link para a Amazon, 0013)
  Lista com capa, título, autor, categoria, situação e ordem (setas); formulário "Novo livro"/"Editar".
  - Link: só https em domínios da Amazon (a mesma regra do banco, conferida antes de salvar).
  - Capa: JPG/PNG/WebP até 2 MB no bucket público "capas" (livros/<id>/…), 2:3 recomendada.
  Tudo exige admin com MFA (RLS) e fica na auditoria (gatilho da 0013).
*/
(function () {
  'use strict';

  var AC = window.AC;
  var ADM = window.AcademiaAdmin;
  var C = window.AcademiaConteudo;
  var h = AC.h;
  var $ = AC.$;
  var IMAGENS = ['image/jpeg', 'image/png', 'image/webp'];
  var EXT = { 'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp' };
  var MAX_CAPA = 2 * 1048576;
  var CATEGORIAS = ['Eficácia e método', 'Equipes e cultura', 'Mercado', 'Decisão e risco', 'Caráter'];
  var NOVA = '__nova';
  var livros = [];

  function sb() { return ADM.sb(); }
  function ok(r) { if (r.error) throw r.error; return r.data; }
  function botao(texto, fn, classe, rotulo) {
    var b = h('button', { type: 'button', class: 'ac-btn ac-btn--mini ' + (classe || 'ac-btn--contorno'), 'aria-label': rotulo || null }, texto);
    b.addEventListener('click', function () { fn(b); });
    return b;
  }

  function carregar() {
    return sb().from('livros').select('*').order('ordem').order('titulo').then(ok).then(function (d) {
      livros = d || [];
      listar();
      preencherCategorias();
    }).catch(ADM.falha);
  }

  function listar() {
    var ul = AC.limpar($('#bi-lista'));
    var pub = livros.filter(function (l) { return l.publicado; }).length;
    $('#bi-resumo').textContent = livros.length + (livros.length === 1 ? ' livro' : ' livros') + ' · ' + pub + (pub === 1 ? ' publicado' : ' publicados');
    if (!livros.length) { ul.appendChild(h('li', null, C.vazio('Nenhum livro ainda. Clique em "Novo livro" (ou rode o seed da 0013).'))); return; }
    livros.forEach(function (l, i) {
      var capa = C.capaUrl(l.capa_path)
        ? h('img', { class: 'bi-miniatura', src: C.capaUrl(l.capa_path), alt: '', loading: 'lazy' })
        : h('span', { class: 'bi-miniatura bi-miniatura--vazia', 'aria-hidden': 'true' }, 'sem capa');
      var link = C.linkAmazon(l.link_amazon);
      ul.appendChild(h('li', { class: 'ac-linha-admin bi-linha' },
        capa,
        h('div', { class: 'ac-linha-admin__texto' },
          h('strong', null, l.titulo), h('br'),
          h('span', { class: 'ac-selo ac-selo--mini ' + (l.publicado ? 'ac-situacao--publicada' : 'ac-situacao--rascunho') }, l.publicado ? 'Publicado' : 'Rascunho'), ' ',
          link ? null : h('span', { class: 'ac-selo ac-selo--mini ac-selo--alerta' }, 'Sem link da Amazon'), link ? null : ' ',
          h('span', { class: 'ac-meta' }, [l.autor, l.categoria, l.palavra ? 'Palavra: ' + l.palavra : ''].filter(Boolean).join(' · '))),
        h('div', { class: 'ac-acoes-linha' },
          botao('↑', function () { mover(i, i - 1); }, '', 'Subir ' + l.titulo),
          botao('↓', function () { mover(i, i + 1); }, '', 'Descer ' + l.titulo),
          botao('Editar', function () { editar(l); }),
          botao(l.publicado ? 'Despublicar' : 'Publicar', function (b) { publicar(l, b); }),
          botao('Excluir', function (b) { excluir(l, b); }, 'ac-btn--perigo'))));
    });
  }

  function mover(de, para) {
    if (para < 0 || para >= livros.length) return;
    var lista = livros.slice();
    var x = lista.splice(de, 1)[0];
    lista.splice(para, 0, x);
    Promise.all(lista.map(function (l, k) {
      var ordem = (k + 1) * 10;
      return l.ordem === ordem ? null : sb().from('livros').update({ ordem: ordem }).eq('id', l.id).then(ok);
    })).then(function () { ADM.msg('Ordem salva.', 'ok'); return carregar(); }).catch(ADM.falha);
  }
  function publicar(l, b) {
    AC.ocupado(b, true, 'Salvando…');
    sb().from('livros').update({ publicado: !l.publicado }).eq('id', l.id).then(ok)
      .then(function () { ADM.msg(l.publicado ? 'Livro voltou a ser rascunho.' : 'Livro publicado na Biblioteca GPM.', 'ok'); return carregar(); })
      .catch(function (e) { AC.ocupado(b, false); ADM.falha(e); });
  }
  function excluir(l, b) {
    if (!ADM.confirmar('Excluir o livro "' + l.titulo + '"? Não dá para desfazer.')) return;
    AC.ocupado(b, true, 'Excluindo…');
    sb().from('livros').delete().eq('id', l.id).then(ok)
      .then(function () { if (l.capa_path) return ADM.removerArquivo('capas', l.capa_path); })
      .then(function () { ADM.msg('Livro excluído.', 'ok'); return carregar(); })
      .catch(function (e) { AC.ocupado(b, false); ADM.falha(e); });
  }

  /* ---------- Formulário ---------- */
  function preencherCategorias() {
    var s = $('#bi-categoria'), atual = s.value;
    AC.limpar(s);
    var todas = CATEGORIAS.slice();
    livros.forEach(function (l) { if (todas.indexOf(l.categoria) < 0) todas.push(l.categoria); });
    todas.forEach(function (c) { s.appendChild(h('option', { value: c }, c)); });
    s.appendChild(h('option', { value: NOVA }, '+ Nova categoria…'));
    if (atual && AC.$$('option', s).some(function (o) { return o.value === atual; })) s.value = atual;
  }
  function abrirForm(titulo) {
    var f = $('#form-livro');
    $('#t-form-livro').textContent = titulo;
    f.hidden = false;
    f.scrollIntoView({ block: 'start', behavior: 'smooth' });
    $('#bi-titulo-campo').focus({ preventScroll: true });
  }
  function limpar() {
    $('#form-livro').reset();
    $('#bi-id').value = '';
    $('#campo-bi-categoria-nova').hidden = true;
    $('#campo-bi-capa-remover').hidden = true;
    ['#bi-titulo-campo', '#bi-autor', '#bi-link', '#bi-categoria-nova', '#bi-descricao'].forEach(function (s) { AC.erroCampo($(s), ''); });
    contar();
  }
  function novo() { limpar(); preencherCategorias(); abrirForm('Novo livro'); }
  function editar(l) {
    limpar();
    preencherCategorias();
    $('#bi-id').value = l.id;
    $('#bi-titulo-campo').value = l.titulo || '';
    $('#bi-autor').value = l.autor || '';
    $('#bi-palavra').value = l.palavra || '';
    $('#bi-categoria').value = l.categoria;
    $('#bi-descricao').value = l.descricao || '';
    $('#bi-link').value = l.link_amazon || '';
    $('#bi-publicado').checked = !!l.publicado;
    $('#campo-bi-capa-remover').hidden = !l.capa_path;
    contar();
    abrirForm('Editar livro');
  }
  function contar() { var n = $('#bi-descricao').value.length; $('#bi-descricao-conta').textContent = n + ' de 1.200 caracteres'; }

  function salvar(e) {
    e.preventDefault();
    var id = $('#bi-id').value;
    var atual = id ? livros.filter(function (l) { return l.id === id; })[0] : null;
    var primeiro = null;
    function erro(campo, texto) { AC.erroCampo(campo, texto); if (texto && !primeiro) primeiro = campo; }
    var titulo = $('#bi-titulo-campo').value.trim(), autor = $('#bi-autor').value.trim();
    var catSel = $('#bi-categoria').value, catNova = $('#bi-categoria-nova').value.trim();
    var categoria = catSel === NOVA ? catNova : catSel;
    var linkTexto = $('#bi-link').value.trim();
    var link = linkTexto ? C.linkAmazon(linkTexto) : null;
    erro($('#bi-titulo-campo'), titulo ? '' : 'Informe o título do livro.');
    erro($('#bi-autor'), autor ? '' : 'Informe o autor.');
    erro($('#bi-categoria-nova'), catSel === NOVA && !catNova ? 'Escreva o nome da nova categoria.' : '');
    erro($('#bi-link'), linkTexto && !link ? 'Use o link da página do livro na Amazon (https://www.amazon.com.br/…, https://amzn.to/… ou amazon.com).' : '');
    if (primeiro) { primeiro.focus(); return; }
    var dados = {
      titulo: titulo.slice(0, 160), autor: autor.slice(0, 120), palavra: $('#bi-palavra').value.trim().slice(0, 40) || null,
      categoria: categoria.slice(0, 60), descricao: $('#bi-descricao').value.trim().slice(0, 1200) || null,
      link_amazon: link || null, publicado: $('#bi-publicado').checked
    };
    var capa = $('#bi-capa').files[0], removerCapa = $('#bi-capa-remover').checked;
    var btn = $('#btn-livro');
    AC.ocupado(btn, true, 'Salvando…');
    var ultima = livros.reduce(function (m, x) { return Math.max(m, x.ordem || 0); }, 0);
    var passo = id
      ? sb().from('livros').update(dados).eq('id', id).select('id').then(ok)
      : sb().from('livros').insert(Object.assign({ ordem: ultima + 10 }, dados)).select('id').then(ok);
    var enviada = null;
    passo.then(function (linhas) {
      var lid = id || linhas[0].id;
      if (capa) {
        var caminho = 'livros/' + lid + '/' + ADM.slug(dados.titulo) + '-' + Date.now() + '.' + EXT[capa.type];
        return ADM.enviarArquivo('capas', caminho, capa, IMAGENS, MAX_CAPA).then(function () {
          enviada = caminho;
          return sb().from('livros').update({ capa_path: caminho }).eq('id', lid).then(ok);
        }).then(function () { if (atual && atual.capa_path) ADM.removerArquivo('capas', atual.capa_path); });
      }
      if (removerCapa && atual && atual.capa_path) {
        return sb().from('livros').update({ capa_path: null }).eq('id', lid).then(ok)
          .then(function () { ADM.removerArquivo('capas', atual.capa_path); });
      }
    }).then(function () {
      $('#form-livro').hidden = true;
      ADM.msg('Livro salvo.', 'ok');
      return carregar();
    }).catch(function (err) {
      if (enviada) ADM.removerArquivo('capas', enviada);
      ADM.falha(err);
    }).then(function () { AC.ocupado(btn, false); });
  }

  ADM.registrar('biblioteca', {
    iniciar: function () {
      $('#novo-livro').addEventListener('click', novo);
      $('#form-livro').addEventListener('submit', salvar);
      ADM.ligarCapa($('#bi-capa'), IMAGENS, MAX_CAPA);
      $('#bi-descricao').addEventListener('input', contar);
      $('#bi-categoria').addEventListener('change', function () {
        var nova = this.value === NOVA;
        $('#campo-bi-categoria-nova').hidden = !nova;
        if (nova) $('#bi-categoria-nova').focus();
      });
    },
    mostrar: carregar,
    recarregar: carregar
  });
})();
