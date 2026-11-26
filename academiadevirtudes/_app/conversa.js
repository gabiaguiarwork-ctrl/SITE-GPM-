/*
  Área do Aluno · Academia de Virtudes
  "Conversa da aula": comentários e respostas (um nível) abaixo do vídeo/PDF.

  - Tudo passa pelas funções do banco (0012): comentarios_listar, comentario_publicar,
    comentario_editar, comentario_apagar e comentario_denunciar. O nome de exibição
    ("Gabriela A.") é gravado pelo servidor; a tela nunca envia nome.
  - Texto puro: entra por textContent (quebras de linha preservadas pelo CSS);
    links aparecem como texto, não clicáveis.
  - Novos comentários de outras pessoas: consulta a cada 60 s com a aba visível e mostra
    o botão "Ver novos comentários" (sem Realtime).
  Uso: AcademiaConversa.montar(elementoPai, { aulaId, admin, previa })
*/
(function () {
  'use strict';

  var AC = window.AC;
  var A = window.AcademiaAuth;
  var h = AC.h;
  var MAX = 2000;
  var INTERVALO = 60000;
  var CHAVE_AVISO = 'ac-conversa-aviso-visto';

  function rpc(nome, args) {
    return A.cliente().rpc(nome, args).then(function (r) { if (r.error) throw r.error; return r.data; });
  }

  // "agora", "há 5 min", "há 2 h", "ontem", "há 3 dias", senão a data
  function relativo(iso) {
    var s = Math.max(0, (Date.now() - new Date(iso).getTime()) / 1000);
    if (s < 60) return 'agora';
    if (s < 3600) return 'há ' + Math.floor(s / 60) + ' min';
    if (s < 86400) return 'há ' + Math.floor(s / 3600) + ' h';
    if (s < 172800) return 'ontem';
    if (s < 7 * 86400) return 'há ' + Math.floor(s / 86400) + ' dias';
    return new Intl.DateTimeFormat('pt-BR', { timeZone: 'America/Sao_Paulo', day: '2-digit', month: 'short', year: 'numeric' }).format(new Date(iso));
  }
  function dataCompleta(iso) {
    return new Intl.DateTimeFormat('pt-BR', { timeZone: 'America/Sao_Paulo', dateStyle: 'long', timeStyle: 'short' }).format(new Date(iso));
  }
  function avisoVisto() { try { return localStorage.getItem(CHAVE_AVISO) === '1'; } catch (e) { return false; } }
  function marcarAvisoVisto() { try { localStorage.setItem(CHAVE_AVISO, '1'); } catch (e) { /* sem armazenamento: o aviso volta a aparecer */ } }

  function montar(pai, opcoes) {
    var aulaId = opcoes.aulaId;
    var estado = { lista: [], ordem: 'recentes', ids: {}, carregando: false };
    var idsVistos = {};

    var titulo = h('h2', { class: 'ac-conversa__titulo', id: 'conversa-titulo' }, 'Conversa da aula');
    var contagem = h('span', { class: 'ac-conversa__contagem' });
    var ordem = h('select', { class: 'ac-select ac-select--mini', id: 'conversa-ordem', 'aria-label': 'Ordem dos comentários' },
      h('option', { value: 'recentes' }, 'Mais recentes primeiro'),
      h('option', { value: 'antigos' }, 'Mais antigos primeiro'));
    var novos = h('button', { type: 'button', class: 'ac-btn ac-btn--mini ac-btn--contorno ac-conversa__novos', hidden: true }, 'Ver novos comentários');
    var msg = h('p', { class: 'ac-msg', role: 'status', 'aria-live': 'polite', hidden: true });
    var lista = h('ol', { class: 'ac-conversa__lista', 'aria-labelledby': 'conversa-titulo' });
    var vazio = h('p', { class: 'ac-conversa__vazio', hidden: true }, 'Ainda não há comentários. Que tal começar a conversa?');

    var secao = h('section', { class: 'ac-conversa', 'aria-labelledby': 'conversa-titulo' },
      h('div', { class: 'ac-conversa__topo' }, h('div', null, titulo, contagem), ordem),
      opcoes.previa ? h('p', { class: 'ac-msg ac-msg--info' }, 'Pré-visualização: alunos ainda não veem esta aula nem a conversa dela.') : null,
      formulario(null),
      msg, novos, vazio, lista);
    pai.appendChild(secao);

    ordem.addEventListener('change', function () { estado.ordem = ordem.value; desenhar(); });
    novos.addEventListener('click', function () { novos.hidden = true; carregar(); });

    carregar();
    // Novos comentários de outras pessoas: só avisa (não muda a lista enquanto a pessoa lê)
    setInterval(function () {
      if (document.hidden || estado.carregando) return;
      rpc('comentarios_listar', { aula: aulaId }).then(function (dados) {
        var n = (dados || []).filter(function (c) { return !idsVistos[c.id] && !c.meu; }).length;
        novos.hidden = n === 0;
        novos.textContent = n === 1 ? 'Ver 1 comentário novo' : 'Ver ' + n + ' comentários novos';
      }, function () { /* tenta de novo no próximo ciclo */ });
    }, INTERVALO);

    function mensagem(texto, tipo) { AC.mensagem(msg, texto, tipo); }

    function carregar() {
      estado.carregando = true;
      return rpc('comentarios_listar', { aula: aulaId }).then(function (dados) {
        estado.lista = dados || [];
        idsVistos = {};
        estado.lista.forEach(function (c) { idsVistos[c.id] = true; });
        desenhar();
        // Link do painel ("Ver na aula"): rola até o comentário
        if (/^#comentario-[0-9a-f-]{36}$/.test(location.hash) && !estado.rolou) {
          estado.rolou = true;
          var alvo = document.getElementById(location.hash.slice(1));
          if (alvo) { alvo.classList.add('ac-comentario--destacado'); alvo.scrollIntoView({ block: 'center' }); }
        }
      }).catch(function (err) { mensagem(A.mensagemErro(err), 'erro'); })
        .then(function () { estado.carregando = false; });
    }

    /* ---------- Formulário (novo comentário, resposta ou edição) ---------- */
    // pai: null (comentário) ou o comentário respondido; edicao: o comentário editado
    function formulario(paiComentario, edicao, aoCancelar) {
      var idCampo = 'conversa-' + (edicao ? 'editar-' + edicao.id : paiComentario ? 'responder-' + paiComentario.id : 'novo');
      var campo = h('textarea', {
        class: 'ac-input ac-textarea ac-conversa__campo', id: idCampo, maxlength: String(MAX), rows: paiComentario || edicao ? '3' : '3',
        placeholder: paiComentario ? 'Escreva sua resposta.' : 'Compartilhe uma reflexão ou uma pergunta sobre esta aula.'
      });
      if (edicao) campo.value = edicao.texto || '';
      var conta = h('span', { class: 'ac-conversa__conta', 'aria-live': 'polite' });
      var aviso = !edicao && !avisoVisto() && !opcoes.admin
        ? h('p', { class: 'ac-ajuda ac-conversa__aviso' }, 'Seu nome e sobrenome abreviado aparecem para os outros alunos.') : null;
      var erro = h('p', { class: 'ac-erro-campo', role: 'alert', hidden: true });
      var botao = h('button', { type: 'submit', class: 'ac-btn ac-btn--mini' }, edicao ? 'Salvar' : paiComentario ? 'Responder' : 'Publicar');
      var cancelar = aoCancelar ? h('button', { type: 'button', class: 'ac-btn ac-btn--mini ac-btn--contorno' }, 'Cancelar') : null;
      function contar() { conta.textContent = campo.value.length > MAX - 200 ? campo.value.length + ' de ' + MAX : ''; }
      campo.addEventListener('input', function () { contar(); erro.hidden = true; });
      if (cancelar) cancelar.addEventListener('click', aoCancelar);
      var form = h('form', { class: 'ac-conversa__form' + (paiComentario || edicao ? ' ac-conversa__form--inline' : ''), novalidate: true },
        h('label', { class: paiComentario || edicao ? 'ac-sr-only' : 'ac-rotulo', for: idCampo }, edicao ? 'Editar comentário' : paiComentario ? 'Responder a ' + (paiComentario.autor_nome || 'comentário') : 'Escreva um comentário'),
        campo, aviso, erro,
        h('div', { class: 'ac-conversa__form-acoes' }, conta, cancelar, botao));
      form.addEventListener('submit', function (e) {
        e.preventDefault();
        var texto = campo.value.trim();
        if (!texto) { erro.textContent = 'Escreva alguma coisa antes de enviar.'; erro.hidden = false; campo.focus(); return; }
        if (texto.length > MAX) { erro.textContent = 'Use no máximo 2.000 caracteres.'; erro.hidden = false; campo.focus(); return; }
        AC.ocupado(botao, true, 'Enviando…');
        var acao = edicao
          ? rpc('comentario_editar', { comentario: edicao.id, texto: texto })
          : rpc('comentario_publicar', { aula: aulaId, texto: texto, pai: paiComentario ? paiComentario.id : null });
        acao.then(function () {
          if (!edicao) marcarAvisoVisto();
          campo.value = ''; contar();
          if (aviso) aviso.hidden = true;
          mensagem('', '');
          return carregar();
        }).catch(function (err) {
          erro.textContent = A.mensagemErro(err); erro.hidden = false;
        }).then(function () { AC.ocupado(botao, false); });
      });
      return form;
    }

    /* ---------- Lista ---------- */
    function desenhar() {
      AC.limpar(lista);
      var todos = estado.lista;
      var principais = todos.filter(function (c) { return !c.pai_id; });
      var respostas = {};
      todos.forEach(function (c) { if (c.pai_id) (respostas[c.pai_id] = respostas[c.pai_id] || []).push(c); });
      var antes = function (a, b) { return String(a.criado_em).localeCompare(String(b.criado_em)); };
      principais.sort(function (a, b) {
        if (a.fixado !== b.fixado) return a.fixado ? -1 : 1;
        return estado.ordem === 'antigos' ? antes(a, b) : antes(b, a);
      });
      var total = todos.filter(function (c) { return !c.apagado; }).length;
      contagem.textContent = total ? ' · ' + total + (total === 1 ? ' comentário' : ' comentários') : '';
      vazio.hidden = principais.length > 0;
      principais.forEach(function (c) {
        var filhos = (respostas[c.id] || []).sort(antes);
        var li = item(c, false);
        if (filhos.length) {
          var ul = h('ol', { class: 'ac-conversa__respostas' });
          filhos.forEach(function (r) { ul.appendChild(item(r, true)); });
          li.appendChild(ul);
        }
        lista.appendChild(li);
      });
    }

    function item(c, resposta) {
      var li = h('li', { class: 'ac-comentario' + (resposta ? ' ac-comentario--resposta' : '') + (c.oculto ? ' ac-comentario--oculto' : '') + (c.fixado ? ' ac-comentario--fixado' : ''), id: 'comentario-' + c.id });
      if (c.apagado) {
        li.appendChild(h('p', { class: 'ac-comentario__removido' }, 'Comentário removido pelo autor.'));
        return li;
      }
      var cabeca = h('p', { class: 'ac-comentario__cabeca' },
        h('strong', { class: 'ac-comentario__nome' }, c.autor_nome || 'Aluno'),
        c.autor_equipe ? h('span', { class: 'ac-selo ac-selo--mini ac-selo--equipe' }, 'Equipe GPM') : null,
        c.fixado ? h('span', { class: 'ac-selo ac-selo--mini' }, 'Fixado') : null,
        c.oculto ? h('span', { class: 'ac-selo ac-selo--mini ac-selo--alerta' }, 'Oculto para os alunos') : null,
        h('time', { class: 'ac-comentario__quando', datetime: c.criado_em, title: dataCompleta(c.criado_em) }, relativo(c.criado_em)),
        c.editado_em ? h('span', { class: 'ac-comentario__editado' }, '(editado)') : null);
      var texto = h('p', { class: 'ac-comentario__texto' }, c.texto);
      var acoes = h('div', { class: 'ac-comentario__acoes' });
      var espaco = h('div', { class: 'ac-comentario__espaco' });
      function acao(rotulo, fn, extra) {
        var b = h('button', { type: 'button', class: 'ac-link ac-comentario__acao' + (extra ? ' ' + extra : '') }, rotulo);
        b.addEventListener('click', function () { fn(b); });
        acoes.appendChild(b);
        return b;
      }
      if (!resposta && !c.oculto) {
        acao('Responder', function (b) {
          AC.limpar(espaco);
          var f = formulario(c, null, function () { AC.limpar(espaco); b.focus(); });
          espaco.appendChild(f);
          f.querySelector('textarea').focus();
        });
      }
      if (c.meu && c.pode_editar) {
        acao('Editar', function (b) {
          AC.limpar(espaco);
          texto.hidden = true;
          var f = formulario(null, c, function () { AC.limpar(espaco); texto.hidden = false; b.focus(); });
          espaco.appendChild(f);
          f.querySelector('textarea').focus();
        });
      }
      if (c.meu) {
        acao('Apagar', function (b) {
          if (!window.confirm('Apagar este comentário? Ele some para todos.')) return;
          AC.ocupado(b, true, 'Apagando…');
          rpc('comentario_apagar', { comentario: c.id }).then(carregar)
            .catch(function (err) { AC.ocupado(b, false); mensagem(A.mensagemErro(err), 'erro'); });
        }, 'ac-comentario__acao--perigo');
      }
      if (!c.meu && !c.oculto) {
        if (c.denunciei) {
          acoes.appendChild(h('span', { class: 'ac-comentario__denunciado' }, 'Denunciado. A equipe vai analisar.'));
        } else {
          acao('Denunciar', function (b) {
            if (!window.confirm('Denunciar este comentário para a equipe da GPM?')) return;
            AC.ocupado(b, true, 'Enviando…');
            rpc('comentario_denunciar', { comentario: c.id, motivo: null }).then(function () {
              mensagem('Obrigado. A equipe vai analisar o comentário.', 'ok');
              return carregar();
            }).catch(function (err) { AC.ocupado(b, false); mensagem(A.mensagemErro(err), 'erro'); });
          });
        }
      }
      li.appendChild(cabeca);
      li.appendChild(texto);
      li.appendChild(acoes);
      li.appendChild(espaco);
      return li;
    }
  }

  window.AcademiaConversa = Object.freeze({ montar: montar });
})();
