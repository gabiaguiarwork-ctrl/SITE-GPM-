/*
  /academiadevirtudes/colaborador/ · "Sou colaborador"
  Só o menu do celular. A página não tem mais formulário (08/12/2026): o acesso é só para
  colaboradores, cadastrados pela equipe no painel. Nada fica guardado no aparelho.
*/
(function () {
  'use strict';
  // Destino do pedido de acesso (Formspree, mesmo formulário das inscrições; o assunto separa).
  var DESTINO = 'https://formspree.io/f/xoedlyqp';
  var $ = function (s) { return document.querySelector(s); };

  /* Menu do celular (o mesmo da página da Academia) */
  var botao = $('#av-menu-botao'), menu = $('#av-menu-celular');
  if (botao && menu) {
    botao.addEventListener('click', function () {
      var abrir = menu.hidden;
      menu.hidden = !abrir;
      botao.setAttribute('aria-expanded', String(abrir));
      botao.setAttribute('aria-label', abrir ? 'Fechar menu' : 'Abrir menu');
    });
  }

})();
