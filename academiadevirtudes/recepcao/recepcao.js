/*
  Academia de Virtudes · check-in da recepção (#t=TOKEN)
  - Lê o token do "#", tira da barra de endereços e guarda só nesta aba (sessionStorage).
  - Lista e marcações passam pela Edge Function "checkin" (migration 0015). Tudo fica salvo no portal na hora.
  - A lista se atualiza sozinha a cada 30 s (com a aba visível), para dois aparelhos trabalharem juntos.
  - Nada de innerHTML: elementos criados um a um e textos por textContent.
*/
(function () {
  'use strict';
  var APP = window.ACADEMIA_CONFIG || {};
  var $ = function (s) { return document.querySelector(s); };
  var FUSO = 'America/Sao_Paulo';
  var CHAVE = 'ac-recepcao-token';
  var TESTE = /[?&]teste\b/.test(location.search);

  /* ---------- Token ---------- */
  var token = '';
  var m = /(?:^#|&)t=([A-Za-z0-9_-]{40,64})/.exec(location.hash || '');
  if (m) {
    token = m[1];
    try { sessionStorage.setItem(CHAVE, token); } catch (e) {}
    history.replaceState(null, '', location.pathname + location.search);
  } else {
    try { token = sessionStorage.getItem(CHAVE) || ''; } catch (e) {}
  }
  if (TESTE) { $('#aviso-teste').hidden = false; token = token || 'TESTE_TESTE_TESTE_TESTE_TESTE_TESTE_TESTE_TES'; }

  /* ---------- Estado ---------- */
  var pessoas = [];      // como vêm do servidor
  var filtro = 'todos';
  var festa = false;     // evento do tipo "festa" (0016): sem fralda
  var ocupados = {};     // id|campo → true enquanto salva

  /* ---------- Servidor ---------- */
  var falso = null;
  function dadosTeste() {
    var nomes = [['Ana Beatriz Souza', 'Grupo GPM', 'P', 'Bruno Souza', 'M'], ['Carlos Eduardo Lima', 'Construtora Alfa', 'M'], ['Daniela Rocha', 'Clínica Vida', 'G'],
      ['Eduardo Pitombo', 'Grupo GPM', null], ['Fernanda Alves', 'Escola Nova', 'P'], ['Gabriel Martins', 'Martins & Filhos', 'M', 'Helena Martins', 'P'],
      ['Isabela Costa', 'Hospital Central', 'G'], ['João Pedro Nunes', 'Autônomo', 'M'], ['Larissa Mendes', 'Mendes Advogados', 'G'], ['Marcos Vinícius Teixeira', 'TechRio', 'P']];
    return nomes.map(function (n, i) {
      return { id: '00000000-0000-4000-8000-00000000000' + i, nome: n[0], empresa: n[1], whatsapp_final: String(1000 + i * 137).slice(-4),
        status: i === 8 ? 'lista_espera' : 'inscrito', confirmacao: i === 7 ? 'nao_vai' : (i % 3 ? 'sim' : 'aguardando'), convidado_por: i === 2 ? 'Ana Beatriz Souza' : null,
        doacao_tamanho: n[2], checkin_em: i < 3 ? new Date().toISOString() : null, fralda_entregue_em: i < 2 ? new Date().toISOString() : null,
        acompanhante: !!n[3], acompanhante_nome: n[3] || null, acompanhante_doacao_tamanho: n[4] || null, acompanhante_checkin_em: null, acompanhante_fralda_entregue_em: null };
    });
  }
  function api(corpo) {
    corpo.token = token;
    if (TESTE) {
      if (!falso) falso = dadosTeste();
      return new Promise(function (ok) {
        setTimeout(function () {
          if (corpo.acao === 'listar') return ok({ ok: true, evento: { titulo: 'Encontro 3 · Potencial Artificial', data_inicio: '2026-12-11T12:00:00Z', local: 'Centro Empresarial Office Tower', doacao_marca: 'Pampers ou Huggies', tipo: /[?&]festa\b/.test(location.search) ? 'festa' : 'encontro' },
                                                   pessoas: JSON.parse(JSON.stringify(falso)) });
          var p = falso.filter(function (x) { return x.id === corpo.id; })[0];
          p[corpo.campo] = corpo.marcar ? (p[corpo.campo] || new Date().toISOString()) : null;
          ok({ ok: true, pessoa: JSON.parse(JSON.stringify(p)) });
        }, 250);
      });
    }
    return fetch(APP.supabaseUrl + '/functions/v1/checkin', {
      method: 'POST', headers: { 'Content-Type': 'application/json', Accept: 'application/json' }, body: JSON.stringify(corpo), cache: 'no-store'
    }).then(function (r) { return r.json().catch(function () { return { ok: false, erro: 'interno' }; }); },
            function () { return { ok: false, erro: 'rede' }; });
  }

  /* ---------- Utilidades ---------- */
  function el(tag, attrs, filhos) {
    var e = document.createElement(tag);
    Object.keys(attrs || {}).forEach(function (k) { if (attrs[k] !== null && attrs[k] !== undefined) e.setAttribute(k, attrs[k]); });
    (filhos || []).forEach(function (f) { if (f !== null && f !== undefined) e.appendChild(typeof f === 'string' ? document.createTextNode(f) : f); });
    return e;
  }
  function semAcento(t) { return String(t || '').normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase(); }
  function hora(iso) { return new Intl.DateTimeFormat('pt-BR', { timeZone: FUSO, hour: '2-digit', minute: '2-digit' }).format(new Date(iso)); }
  function dataLonga(iso) {
    var t = new Intl.DateTimeFormat('pt-BR', { timeZone: FUSO, weekday: 'long', day: 'numeric', month: 'long' }).format(new Date(iso));
    return t.charAt(0).toUpperCase() + t.slice(1);
  }
  var toastTimer = null;
  function aviso(texto, erro) {
    var t = $('#toast');
    t.textContent = texto;
    t.className = 'rc-toast' + (erro ? ' rc-toast--erro' : '');
    t.hidden = false;
    clearTimeout(toastTimer);
    toastTimer = setTimeout(function () { t.hidden = true; }, erro ? 6000 : 2500);
  }
  function tela(nome) {
    ['carregando', 'invalido', 'lista'].forEach(function (t) { $('#tela-' + t).hidden = t !== nome; });
    if (nome === 'invalido') $('#tela-invalido').focus();
  }

  /* ---------- Contas ---------- */
  // "Esperados": inscritos que não disseram que não vão (lista de espera e "não vai" ficam fora da conta, mas aparecem na lista).
  function esperado(p) { return p.status === 'inscrito' && p.confirmacao !== 'nao_vai'; }
  function contar() {
    var chegaram = 0, esperados = 0, faltam = 0, fraldas = 0, fraldasPrevistas = 0;
    pessoas.forEach(function (p) {
      var quem = [{ chegou: p.checkin_em, fralda: p.fralda_entregue_em, tam: p.doacao_tamanho }];
      if (p.acompanhante) quem.push({ chegou: p.acompanhante_checkin_em, fralda: p.acompanhante_fralda_entregue_em, tam: p.acompanhante_doacao_tamanho });
      quem.forEach(function (q) {
        if (q.chegou) chegaram++;
        if (q.fralda) fraldas++;
        if (esperado(p)) { esperados++; if (!q.chegou) faltam++; if (q.tam) fraldasPrevistas++; }
      });
    });
    $('#n-chegaram').textContent = chegaram + ' de ' + esperados;
    $('#n-faltam').textContent = String(faltam);
    $('#n-fraldas').textContent = fraldas + ' de ' + fraldasPrevistas;
  }

  /* ---------- Lista ---------- */
  function selo(texto, classe) { return el('span', { class: 'rc-selo ' + classe }, [texto]); }
  function selos(p) {
    var s = [];
    if (p.status === 'lista_espera') s.push(selo('Lista de espera', 'rc-selo--espera'));
    else if (p.confirmacao === 'nao_vai') s.push(selo('Disse que não vinha', 'rc-selo--nao'));
    else if (p.confirmacao === 'sim') s.push(selo('Confirmou presença', 'rc-selo--sim'));
    return s;
  }
  function botao(p, campo, nome, tam) {
    var marcado = !!p[campo], fralda = campo.indexOf('fralda') >= 0;
    var rotulo = fralda ? (marcado ? 'Fralda ' + (tam ? tam + ' ' : '') + '✓ ' + hora(p[campo]) : 'Entregou fralda ' + (tam || ''))
                        : (marcado ? 'Chegou ✓ ' + hora(p[campo]) : 'Marcar chegada');
    var b = el('button', {
      type: 'button', class: 'rc-acao' + (fralda ? ' rc-acao--fralda' : '') + (marcado ? ' rc-acao--sim' : ''),
      'aria-pressed': marcado ? 'true' : 'false', id: 'b-' + campo + '-' + p.id,
      'aria-label': (fralda ? (marcado ? 'Desfazer fralda entregue de ' : 'Marcar fralda entregue de ') : (marcado ? 'Desfazer a chegada de ' : 'Marcar a chegada de ')) + nome
    }, [rotulo.trim()]);
    if (ocupados[p.id + '|' + campo]) b.disabled = true;
    b.addEventListener('click', function () { marcar(p, campo, !marcado, nome); });
    return b;
  }
  function blocoPessoa(p, acomp) {
    var pre = acomp ? 'acompanhante_' : '';
    var nome = acomp ? p.acompanhante_nome : p.nome;
    var tam = acomp ? p.acompanhante_doacao_tamanho : p.doacao_tamanho;
    var detalhes = [];
    if (acomp) detalhes.push('Acompanhante de ' + p.nome.split(' ')[0]);
    else {
      if (p.empresa) detalhes.push(p.empresa);
      if (p.whatsapp_final) detalhes.push('WhatsApp final ' + p.whatsapp_final);
      if (p.convidado_por) detalhes.push('Convite de ' + p.convidado_por);
    }
    if (!festa) detalhes.push(tam ? 'Fralda ' + tam : 'Sem tamanho de fralda');
    var chegou = !!p[pre + 'checkin_em'];
    return el('div', { class: 'rc-pessoa' + (acomp ? ' rc-pessoa--acomp' : '') + (chegou ? ' rc-pessoa--chegou' : '') }, [
      el('div', { class: 'rc-pessoa__info' }, [
        el(acomp ? 'p' : 'h2', { class: 'rc-nome' }, [nome].concat(acomp ? [] : selos(p))),
        el('p', { class: 'rc-detalhe' }, [detalhes.join(' · ')])
      ]),
      el('div', { class: 'rc-pessoa__acoes' }, festa ? [botao(p, pre + 'checkin_em', nome)] : [botao(p, pre + 'checkin_em', nome), botao(p, pre + 'fralda_entregue_em', nome, tam)])
    ]);
  }
  function passaFiltro(p) {
    var gente = [{ c: p.checkin_em, f: p.fralda_entregue_em }];
    if (p.acompanhante) gente.push({ c: p.acompanhante_checkin_em, f: p.acompanhante_fralda_entregue_em });
    if (filtro === 'faltam') return gente.some(function (g) { return !g.c; });
    if (filtro === 'chegaram') return gente.some(function (g) { return g.c; });
    if (filtro === 'fralda') return gente.some(function (g) { return g.c && !g.f; });
    return true;
  }
  function listar() {
    var q = semAcento($('#busca').value.trim());
    var ul = $('#lista');
    while (ul.firstChild) ul.removeChild(ul.firstChild);
    var vis = pessoas.filter(function (p) {
      if (!passaFiltro(p)) return false;
      if (!q) return true;
      return semAcento(p.nome + ' ' + (p.acompanhante_nome || '') + ' ' + (p.empresa || '')).indexOf(q) >= 0;
    });
    vis.forEach(function (p) {
      var li = el('li', { class: 'rc-item' }, [blocoPessoa(p, false)]);
      if (p.acompanhante) li.appendChild(blocoPessoa(p, true));
      ul.appendChild(li);
    });
    $('#vazio').hidden = vis.length > 0;
    $('#contagem').textContent = vis.length === pessoas.length ? pessoas.length + ' inscrições' : vis.length + ' de ' + pessoas.length + ' inscrições';
    contar();
  }

  /* ---------- Marcar ---------- */
  function marcar(p, campo, valor, nome) {
    var fralda = campo.indexOf('fralda') >= 0;
    if (!valor && !window.confirm((fralda ? 'Desfazer a fralda entregue de ' : 'Desfazer a chegada de ') + nome + '?')) return;
    var chave = p.id + '|' + campo;
    if (ocupados[chave]) return;
    ocupados[chave] = true;
    var antes = p[campo];
    p[campo] = valor ? new Date().toISOString() : null;   // mostra na hora; volta se não salvar
    redesenhar(campo, p);
    api({ acao: 'marcar', id: p.id, campo: campo, marcar: valor }).then(function (r) {
      delete ocupados[chave];
      if (r && r.ok && r.pessoa) {
        substituir(r.pessoa);
        if (valor) aviso(fralda ? 'Fralda de ' + nome + ' registrada.' : nome + ' chegou.');
      } else {
        p[campo] = antes;
        redesenhar(campo, p);
        if (r && r.ok === false && !r.erro) { tela('invalido'); return; }
        aviso(r && r.erro === 'rede' ? 'Sem internet: não salvou. Tente de novo.' : 'Não salvou. Tente de novo.', true);
      }
    });
  }
  function substituir(nova) {
    for (var i = 0; i < pessoas.length; i++) if (pessoas[i].id === nova.id) { pessoas[i] = nova; break; }
    redesenhar(null, nova);
  }
  // Redesenha a lista mantendo o foco no mesmo botão (quem usa teclado ou leitor de tela não se perde).
  function redesenhar(campo, p) {
    var foco = document.activeElement && document.activeElement.id;
    listar();
    var alvo = foco && document.getElementById(foco);
    if (alvo) alvo.focus({ preventScroll: true });
  }

  /* ---------- Carregar e atualizar ---------- */
  var carregando = false;
  function carregar(manual) {
    if (carregando) return;
    if (Object.keys(ocupados).length) return;   // não atropela uma marcação em andamento
    carregando = true;
    if (manual) $('#atualizar').disabled = true;
    api({ acao: 'listar' }).then(function (r) {
      carregando = false;
      $('#atualizar').disabled = false;
      if (r && r.ok) {
        var e = r.evento || {};
        festa = e.tipo === 'festa';
        $('#n-fraldas').parentNode.hidden = festa;
        $('.rc-filtro[data-filtro="fralda"]').hidden = festa;
        if (festa && filtro === 'fralda') filtro = 'todos';
        $('#ev-olho').textContent = festa ? 'Check-in · Grupo GPM' : 'Check-in · Academia de Virtudes';
        $('#ev-titulo').textContent = e.titulo || 'Encontro';
        $('#ev-data').textContent = [e.data_inicio ? dataLonga(e.data_inicio) : '', e.local || ''].filter(Boolean).join(' · ');
        document.title = 'Check-in · ' + (e.titulo || (festa ? 'Grupo GPM' : 'Academia de Virtudes'));
        pessoas = (r.pessoas || []).slice().sort(function (a, b) { return semAcento(a.nome).localeCompare(semAcento(b.nome)); });
        if ($('#tela-lista').hidden) tela('lista');
        redesenhar();
        $('#rodape').textContent = 'Lista atualizada às ' + hora(new Date().toISOString()) + '. Ela se atualiza sozinha a cada 30 segundos.';
        if (manual) aviso('Lista atualizada.');
      } else if (r && r.ok === false && !r.erro) {
        tela('invalido');
      } else if ($('#tela-lista').hidden) {
        $('#tela-carregando').querySelector('p').textContent = 'Não conseguimos carregar a lista. Verifique a internet; tentaremos de novo em instantes.';
        setTimeout(carregar, 5000);
      } else if (manual || (r && r.erro === 'rede')) {
        aviso('Sem conexão agora. As marcações já feitas estão salvas.', true);
      }
    });
  }

  if (!token) { tela('invalido'); return; }
  $('#busca').addEventListener('input', listar);
  $('#atualizar').addEventListener('click', function () { carregar(true); });
  Array.prototype.forEach.call(document.querySelectorAll('.rc-filtro'), function (b) {
    b.addEventListener('click', function () {
      filtro = b.getAttribute('data-filtro');
      Array.prototype.forEach.call(document.querySelectorAll('.rc-filtro'), function (x) { x.setAttribute('aria-pressed', x === b ? 'true' : 'false'); });
      listar();
    });
  });
  setInterval(function () { if (!document.hidden) carregar(false); }, 30000);
  document.addEventListener('visibilitychange', function () { if (!document.hidden && !$('#tela-lista').hidden) carregar(false); });
  carregar(false);
})();
