/*
  Área do Aluno · Academia de Virtudes · tema claro / escuro
  Carregado no <head>, SEM defer, antes do CSS: define data-tema no <html> antes de a página
  aparecer (sem "piscar"). Não usa script inline (CSP sem unsafe-inline).
  - Primeira visita: segue o aparelho (prefers-color-scheme) e acompanha se ele mudar.
  - Escolha da pessoa: salva em localStorage ("ac-tema"), vale em todas as páginas e abas.
    Se o armazenamento falhar, segue o aparelho.
  - Seletor "☀ Claro / ☾ Escuro" montado no cabeçalho (ou no canto, nas telas de acesso),
    com aria-pressed; no celular, só os ícones.
*/
(function () {
  'use strict';

  var CHAVE = 'ac-tema';
  var raiz = document.documentElement;
  var consulta = null;
  try { consulta = window.matchMedia('(prefers-color-scheme: dark)'); } catch (e) { consulta = null; }

  function salvo() {
    try { var v = window.localStorage.getItem(CHAVE); return v === 'claro' || v === 'escuro' ? v : null; } catch (e) { return null; }
  }
  function doAparelho() { return consulta && consulta.matches ? 'escuro' : 'claro'; }
  function atual() { return raiz.getAttribute('data-tema') === 'escuro' ? 'escuro' : 'claro'; }

  function aplicar(tema) {
    raiz.setAttribute('data-tema', tema);
    var meta = document.querySelector('meta[name="theme-color"]');
    if (meta) meta.setAttribute('content', tema === 'escuro' ? '#08142E' : '#FAF6EE');
    var botoes = document.querySelectorAll('[data-tema-opcao]');
    for (var i = 0; i < botoes.length; i++) {
      botoes[i].setAttribute('aria-pressed', botoes[i].getAttribute('data-tema-opcao') === tema ? 'true' : 'false');
    }
  }
  function escolher(tema) {
    try { window.localStorage.setItem(CHAVE, tema); } catch (e) { /* sem armazenamento: vale só nesta página */ }
    // Transição suave das cores (o CSS desliga para quem pediu menos movimento)
    raiz.classList.add('ac-tema-transicao');
    aplicar(tema);
    setTimeout(function () { raiz.classList.remove('ac-tema-transicao'); }, 350);
  }

  aplicar(salvo() || doAparelho());

  // Sem escolha salva, acompanha o aparelho
  if (consulta) {
    var mudou = function () { if (!salvo()) aplicar(doAparelho()); };
    if (consulta.addEventListener) consulta.addEventListener('change', mudou);
    else if (consulta.addListener) consulta.addListener(mudou);
  }
  // Outra aba trocou o tema
  window.addEventListener('storage', function (e) { if (e.key === CHAVE) aplicar(salvo() || doAparelho()); });

  function botao(tema, icone, texto) {
    var b = document.createElement('button');
    b.type = 'button';
    b.className = 'ac-tema__opcao';
    b.setAttribute('data-tema-opcao', tema);
    b.setAttribute('aria-label', texto === 'Claro' ? 'Tema claro' : 'Tema escuro');
    var i = document.createElement('span');
    i.setAttribute('aria-hidden', 'true');
    i.textContent = icone;
    var t = document.createElement('span');
    t.className = 'ac-tema__texto';
    t.setAttribute('aria-hidden', 'true');
    t.textContent = texto;
    b.appendChild(i);
    b.appendChild(t);
    b.addEventListener('click', function () { escolher(tema); });
    return b;
  }

  function montarSeletor() {
    if (document.querySelector('.ac-tema')) return;
    var grupo = document.createElement('div');
    grupo.className = 'ac-tema';
    grupo.setAttribute('role', 'group');
    grupo.setAttribute('aria-label', 'Tema da tela');
    grupo.appendChild(botao('claro', '☀', 'Claro'));
    grupo.appendChild(botao('escuro', '☾', 'Escuro'));
    var barra = document.querySelector('.ac-topo__barra');
    var marca = barra && barra.querySelector('.ac-topo__marca');
    if (marca) {
      marca.parentNode.insertBefore(grupo, marca.nextSibling);
    } else {
      grupo.classList.add('ac-tema--canto');
      document.body.insertBefore(grupo, document.body.firstChild);
    }
    aplicar(atual());
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', montarSeletor);
  else montarSeletor();

  window.AcademiaTema = Object.freeze({ atual: atual, escolher: escolher });
})();
