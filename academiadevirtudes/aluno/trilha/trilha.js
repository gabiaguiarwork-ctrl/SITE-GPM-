/*
  /academiadevirtudes/aluno/trilha/?id=<uuid>  · página de uma trilha (26/11/2026)
  Capa, nome, descrição, progresso, botão para a próxima aula não concluída,
  introdução (markdown simples, sem HTML) e vídeo de introdução (YouTube sem cookies),
  documentos principais (PDFs: Abrir/Baixar com link de 60 s) e a lista completa das aulas
  em ordem (cartões), com o selo "Continuar" na próxima.
*/
(function () {
  'use strict';

  var AC = window.AC;
  var C = window.AcademiaConteudo;
  var CFG = window.ACADEMIA_CONFIG;
  var h = AC.h;
  var alvo = AC.$('#trilha');
  var id = AC.parametro('id');

  window.AcademiaAuth.proteger().then(function (ctx) {
    window.AcademiaLayout.montar(ctx);
    if (!C.idValido(id)) return naoEncontrada();
    return Promise.all([C.trilhas(), C.aulas(), C.progresso(ctx.perfil.id), C.documentosTrilha(id), C.contagemComentarios()]).then(function (r) {
      var org = C.organizar(r[0], r[1], r[2]);
      var x = org.trilhas.filter(function (y) { return y.trilha.id === id; })[0];
      if (!x) return naoEncontrada();
      montar(x, r[2], r[3] || [], r[4] || {});
    });
  }).catch(function (err) { C.erro(alvo, err); });

  function naoEncontrada() {
    AC.limpar(alvo);
    alvo.appendChild(h('a', { class: 'ac-voltar', href: CFG.rotas.trilhas }, '← Todas as trilhas'));
    alvo.appendChild(h('h1', null, 'Trilha não encontrada'));
    alvo.appendChild(C.vazio('Esta trilha não existe ou ainda não tem aulas disponíveis.'));
  }

  function montar(x, progresso, docs, comentarios) {
    var t = x.trilha;
    var total = x.aulas.length;
    document.title = t.titulo + ' · Área do Aluno · Academia de Virtudes';
    AC.limpar(alvo);
    alvo.appendChild(h('a', { class: 'ac-voltar', href: CFG.rotas.trilhas }, '← Todas as trilhas'));

    var acao = null;
    if (x.proxima) {
      var p = progresso[x.proxima.id];
      var comecou = x.feitas > 0 || (p && p.posicao_seg > 0);
      acao = h('a', { class: 'ac-btn', href: CFG.rotas.aula + '?id=' + encodeURIComponent(x.proxima.id) },
        comecou ? '▶ Continuar: Aula ' + (x.indiceProxima + 1) : '▶ Começar a trilha');
    } else {
      acao = h('a', { class: 'ac-btn ac-btn--contorno', href: CFG.rotas.aula + '?id=' + encodeURIComponent(x.aulas[0].id) }, '✓ Trilha concluída · Rever do início');
    }
    alvo.appendChild(h('section', { class: 'ac-trilha-topo', 'aria-labelledby': 'trilha-titulo' },
      C.imagem(C.capaTrilhaUrl(x), 'ac-trilha-capa'),
      h('div', null,
        h('p', { class: 'ac-rotulo-trilha' }, C.rotuloTrilha(x) + ' · ' + total + (total === 1 ? ' aula' : ' aulas')),
        h('h1', { id: 'trilha-titulo' }, t.titulo),
        t.descricao ? h('p', { class: 'ac-trilha__descricao' }, t.descricao) : null,
        h('div', { class: 'ac-trilha-topo__prog' },
          h('span', null, x.feitas + ' de ' + total + (total === 1 ? ' aula concluída' : ' aulas concluídas') + ' · ' + x.pct + '%'),
          C.barrinha(x.pct, 'Progresso em ' + t.titulo)),
        acao)));

    // Introdução e vídeo de introdução
    if (t.introducao || C.youtubeIdValido(t.video_id)) {
      var intro = h('section', { class: 'ac-trilha-intro', 'aria-labelledby': 'intro-titulo' },
        h('h2', { class: 'ac-secao-titulo', id: 'intro-titulo' }, 'Sobre a trilha'));
      var corpo = h('div', { class: 'ac-trilha-intro__corpo' + (t.introducao && C.youtubeIdValido(t.video_id) ? ' ac-trilha-intro__corpo--duplo' : '') });
      if (C.youtubeIdValido(t.video_id) && window.AcademiaPlayer) {
        var caixa = h('div', { class: 'ac-player' });
        corpo.appendChild(caixa);
        window.AcademiaPlayer.criar(caixa, { provedor: 'youtube', videoId: t.video_id, titulo: 'Introdução: ' + t.titulo, inicio: 0 });
      }
      if (t.introducao) corpo.appendChild(C.markdown(t.introducao));
      intro.appendChild(corpo);
      alvo.appendChild(intro);
    }

    // Documentos principais
    if (docs.length) {
      var lista = h('ul', { class: 'ac-docs' });
      docs.forEach(function (d) {
        lista.appendChild(h('li', { class: 'ac-doc' },
          C.botoesArquivo({ caminho: d.arquivo_path, nome: d.nome, tamanho: d.tamanho }),
          d.descricao ? h('p', { class: 'ac-doc__descricao' }, d.descricao) : null));
      });
      alvo.appendChild(h('section', { class: 'ac-trilha-docs', 'aria-labelledby': 'docs-titulo' },
        h('h2', { class: 'ac-secao-titulo', id: 'docs-titulo' }, 'Documentos principais'),
        h('p', { class: 'ac-sub' }, 'Os materiais de referência desta trilha. Cada link vale por alguns segundos, só para você.'),
        lista));
    }

    var grade = h('ol', { class: 'ac-grade', 'aria-labelledby': 'aulas-titulo' });
    x.aulas.forEach(function (a, i) {
      grade.appendChild(h('li', null, C.cardAula(a, {
        trilha: t, progresso: progresso[a.id], rotulo: 'Aula ' + (i + 1), comentarios: comentarios[a.id],
        continuar: x.proxima && a.id === x.proxima.id && x.feitas > 0
      })));
    });
    alvo.appendChild(h('section', { 'aria-labelledby': 'aulas-titulo' },
      h('h2', { class: 'ac-secao-titulo', id: 'aulas-titulo' }, 'Aulas da trilha'), grade));
    C.ajustarBarras(alvo);
  }
})();
