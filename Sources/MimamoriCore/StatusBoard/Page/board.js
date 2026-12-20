// Mimamori's status board. The Mac sends the agents as they change, and the page draws them.
// Written for Safari 15: plain ES2017, no modules, no Array.at or structuredClone.
(function () {
  'use strict';

  // Wording, durations, states and doubts, from board-core.js.
  var core = window.MimamoriBoard;
  var LABELS = core.LABELS;

  // How often to ask without EventSource, and how soon to reopen a stream the browser gave up on.
  var POLL_MS = 3000;
  var TIMEOUT_MS = 8000;

  var $ = function (id) { return document.getElementById(id); };
  var ui = {
    summary: $('summary'), banner: $('banner'), agents: $('agents'), quiet: $('quiet'),
    time: $('time'), date: $('date'), quietTime: $('quiet-time'),
    list: $('list'), empty: $('empty'), showBoard: $('show-board'), showAgents: $('show-agents'), details: $('details'),
    pair: $('pair'), pairing: $('pairing'), pairingLink: $('pairing-link'), pairingGo: $('pairing-go'),
    pairingCancel: $('pairing-cancel'), pairingNote: $('pairing-note')
  };
  // Pairing, and signing answers, from answers.js.
  var answers = window.MimamoriAnswers;
  // Bumped when an answer's state changes, so the cards are drawn again.
  var answerState = 0;
  // A press under way, and whether a redraw waited for it or for typing to end.
  var pressing = false;
  var drawLater = false;

  // What this browser chose, kept between visits: a private window may keep nothing.
  function stored(name, fallback) {
    try {
      var value = window.localStorage.getItem('mimamori.' + name);
      return value == null ? fallback : JSON.parse(value);
    } catch (e) { return fallback; }
  }
  function store(name, value) {
    try { window.localStorage.setItem('mimamori.' + name, JSON.stringify(value)); } catch (e) {}
  }

  // The board, or the Agents view: until one is chosen, the agents on a phone, the board on a tablet.
  var view = stored('view', null);
  if (view !== 'board' && view !== 'agents') view = core.defaultView(window.innerWidth);
  // The Agents view's cards, detailed or one line each, and the numbers of the groups folded away.
  var detailed = stored('details', true) !== false;
  var folded = stored('folded', []);
  if (!Array.isArray(folded)) folded = [];
  // The agent whose list of actions is open, by id; the last of it seen, for the title once it has
  // gone; what the Mac sent for it; and where the list was scrolled to before it opened.
  var opened = null;
  var openedAgent = null;
  var actions = null;
  var listScroll = 0;
  // Whether opening it added a step to the browser's history, for its Back to take back.
  var pushed = false;

  // The Mac's clock minus the iPad's, so elapsed times don't drift with a wrong iPad clock.
  var clockOffset = 0;
  var failures = 0;
  var latest = null;
  var drawnKey = null;

  function macNow() { return Date.now() / 1000 + clockOffset; }

  function el(tag, cls, text) {
    var node = document.createElement(tag);
    if (cls) node.className = cls;
    if (text != null) node.textContent = text;
    return node;
  }

  function dot() { return el('span', 'dot'); }

  function branchIcon() {
    var ns = 'http://www.w3.org/2000/svg';
    var svg = document.createElementNS(ns, 'svg');
    svg.setAttribute('viewBox', '0 0 16 16');
    svg.setAttribute('aria-hidden', 'true');
    [['circle', { cx: 4, cy: 3.5, r: 1.8 }], ['circle', { cx: 4, cy: 12.5, r: 1.8 }],
     ['circle', { cx: 12, cy: 4.5, r: 1.8 }],
     ['path', { d: 'M4 5.3v5.4M12 6.3c0 3.2-4.2 2.6-7.4 4.7' }]].forEach(function (shape) {
      var node = document.createElementNS(ns, shape[0]);
      Object.keys(shape[1]).forEach(function (k) { node.setAttribute(k, shape[1][k]); });
      svg.appendChild(node);
    });
    return svg;
  }

  function card(agent) {
    var state = core.stateOf(agent);
    var node = el('article', 'card ' + state);

    var edge = el('div', 'edge');
    var color = core.repoColor(agent.repositoryColor);
    if (color) edge.style.background = color;
    node.appendChild(edge);

    var head = el('div', 'head');
    head.appendChild(el('div', 'agent-name', agent.agent || 'Agent'));
    var pill = el('span', 'state ' + state);
    pill.appendChild(dot());
    pill.appendChild(el('span', null, LABELS[state]));
    var since = el('span', 'for');
    since.setAttribute('data-since', agent.since || '');
    pill.appendChild(since);
    head.appendChild(pill);
    node.appendChild(head);

    var where = el('div', 'where');
    var repo = el('span', 'repo');
    var repoDot = dot();
    if (color) repoDot.style.background = color;
    repo.appendChild(repoDot);
    repo.appendChild(el('span', null, agent.repository || ''));
    where.appendChild(repo);
    if (agent.worktree) {
      var branch = el('span', 'branch');
      branch.appendChild(branchIcon());
      branch.appendChild(el('span', null, agent.worktree));
      where.appendChild(branch);
    }
    node.appendChild(where);

    if (state === 'needsYou' && agent.status) {
      node.appendChild(el('div', 'ask', core.capitalized(agent.status)));
    }

    if (agent.task) {
      node.appendChild(el('div', 'task', '\u201C' + agent.task.trim() + '\u201D'));
    }

    var steps = agent.steps || [];
    if (steps.length) {
      var list = el('ul', 'steps');
      steps.forEach(function (step) {
        var item = el('li', 'step' + (step.running ? ' live' : ''));
        item.appendChild(el('span', 'mark'));
        item.appendChild(el('span', 'tool', step.tool || ''));
        if (step.target) item.appendChild(el('span', 'target', step.target));
        list.appendChild(item);
      });
      node.appendChild(list);
    } else if (state !== 'needsYou' && agent.status) {
      node.appendChild(el('div', 'note', core.capitalized(agent.status)));
    }

    if (agent.collision) node.appendChild(el('div', 'note collision', '\u26A0\uFE0E ' + agent.collision));
    if (agent.others > 0) {
      node.appendChild(el('div', 'note', core.othersText(agent.others)));
    }
    return node;
  }

  function summaryChip(state, count) {
    var chip = el('span', 'chip ' + state);
    chip.appendChild(dot());
    chip.appendChild(el('span', null, core.summaryText(state, count)));
    if (state !== 'needsYou') chip.style.color = 'var(--' + (state === 'ended' ? 'ended' : state) + ')';
    return chip;
  }

  // Pressing a button or typing an answer of your own: a redraw would take it from under you,
  // losing the press or the field, so it waits.
  function busy() {
    var active = document.activeElement;
    var typing = !!active && active.tagName === 'INPUT' && active.type === 'text' && ui.list.contains(active);
    return pressing || typing;
  }

  function drawIfWaiting() {
    if (drawLater && !busy()) draw();
  }

  function release() {
    pressing = false;
    drawIfWaiting();
  }

  // How the cards answer requests, for cards.js.
  function answering() {
    return { possible: answers.possible(), can: answers.possible() && answers.paired(), send: answers.send, onChange: redraw };
  }

  // Draws again for an answer's new state, at once, and puts the keyboard on `focus`.
  function redraw(focus) {
    answerState += 1;
    draw(true);
    var target = focus && ui.list.querySelector('[data-focus="' + focus + '"]');
    if (target) target.focus({ preventScroll: true });
  }

  // `now` for what you asked for, drawn at once; what the Mac sends may wait (`busy`).
  function draw(now) {
    if (now !== true && busy()) { drawLater = true; return; }
    drawLater = false;
    var data = latest;
    var agents = (data && data.agents) || [];
    var why = core.doubt(data, failures);
    var key = JSON.stringify([agents, why, view, detailed, folded, opened, actions, answers.paired(), answerState]);
    if (key === drawnKey) return;
    drawnKey = key;

    ui.banner.hidden = !why;
    ui.banner.className = 'banner' + (why && why.alert ? ' alert' : '');
    ui.banner.textContent = why ? why.text : '';

    var counts = core.counts(agents);
    ui.summary.textContent = '';
    core.ORDER.forEach(function (state) {
      if (counts[state]) ui.summary.appendChild(summaryChip(state, counts[state]));
    });

    var board = view === 'board';
    document.body.classList.toggle('view-agents', !board);
    document.body.classList.toggle('view-actions', !board && opened != null);
    ui.showBoard.setAttribute('aria-pressed', board ? 'true' : 'false');
    ui.showAgents.setAttribute('aria-pressed', board ? 'false' : 'true');
    ui.details.hidden = board;
    ui.details.setAttribute('aria-pressed', detailed ? 'true' : 'false');
    ui.details.title = detailed
      ? 'Showing each agent\u2019s task, steps, files, subagents and commands. Press for one line per agent.'
      : 'Show each agent\u2019s task, steps, files, subagents and commands';
    showPairing(board);

    // A redraw replaces the group titles and cards: keep the keyboard on the button it was on.
    var focused = document.activeElement && document.activeElement.getAttribute('data-focus');
    ui.agents.textContent = '';
    if (board) {
      ui.list.textContent = '';
      agents.forEach(function (a) { ui.agents.appendChild(card(a)); });
      ui.agents.className = 'agents' + (agents.length === 1 ? ' one' : '') + (why ? ' dim' : '');
    } else if (opened != null) {
      var agent = agents.filter(function (a) { return a.id === opened; })[0] || null;
      if (agent) openedAgent = agent;
      window.MimamoriCards.drawActions(ui.list, agent, actions,
        { id: opened, last: openedAgent, now: macNow(), onBack: back, answering: answering() });
      ui.list.className = 'list' + (why ? ' dim' : '');
    } else {
      window.MimamoriCards.draw(ui.list, agents,
        { detailed: detailed, folded: folded, now: macNow(), onToggle: fold, onOpen: openActions, answering: answering() });
      ui.list.className = 'list' + (why ? ' dim' : '');
    }
    var again = !board && focused && ui.list.querySelector('[data-focus="' + focused + '"]');
    if (again) again.focus({ preventScroll: true });
    var listed = agents.length > 0 || opened != null;
    ui.agents.hidden = !board || !agents.length;
    ui.quiet.hidden = !board || agents.length > 0 || !data;
    ui.list.hidden = board || !listed;
    ui.empty.hidden = board || listed || !data;

    var needed = counts.needsYou || 0;
    document.body.classList.toggle('attention', needed > 0 && !why);
    document.title = core.title(needed);
    tick();
  }

  // Once a second: the clock and how long each agent has been in its state.
  function tick() {
    var date = new Date();
    var time = date.toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' });
    ui.time.textContent = time;
    ui.quietTime.textContent = time;
    ui.date.textContent = date.toLocaleDateString([], { weekday: 'long', month: 'long', day: 'numeric' });
    var now = macNow();
    var spans = ui.agents.querySelectorAll('[data-since]');
    for (var i = 0; i < spans.length; i++) {
      var since = parseFloat(spans[i].getAttribute('data-since'));
      spans[i].textContent = isNaN(since) ? '' : core.duration(now - since);
    }
    if (view === 'agents') window.MimamoriCards.tick(now);
  }

  // Pair…, where the page could answer: over HTTPS, or on the Mac itself. Paired, it says so,
  // and pairs again with a new link.
  function showPairing(board) {
    ui.pair.hidden = board || !answers.possible();
    if (ui.pair.hidden) ui.pairing.hidden = true;
    ui.pair.setAttribute('aria-expanded', ui.pairing.hidden ? 'false' : 'true');
    var paired = answers.paired();
    ui.pair.textContent = paired ? 'Paired' : 'Pair\u2026';
    ui.pair.classList.toggle('paired', paired);
    ui.pair.setAttribute('aria-label', paired ? 'Paired to answer requests. Pair again' : 'Pair this browser to answer requests');
    ui.pair.title = paired
      ? 'This browser can answer your agents\u2019 requests. Press to paste a new pairing link.'
      : 'Paste the pairing link from Mimamori\u2019s Settings \u203A Browser, to answer requests here';
  }

  // A pairing link pasted in, for a page on a Home Screen, which keeps its storage apart from the
  // browser's and so can't be opened with the link.
  function openPairing() {
    ui.pairing.hidden = !ui.pairing.hidden;
    ui.pairingNote.textContent = '';
    ui.pair.setAttribute('aria-expanded', ui.pairing.hidden ? 'false' : 'true');
    if (!ui.pairing.hidden) ui.pairingLink.focus();
  }

  function closePairing() {
    ui.pairing.hidden = true;
    ui.pairingLink.value = '';
    ui.pair.setAttribute('aria-expanded', 'false');
    ui.pair.focus();
  }

  function pairWithLink() {
    answers.pair(ui.pairingLink.value).then(function (ok) {
      if (!ok) {
        ui.pairingNote.textContent = 'That isn\u2019t a pairing link from Mimamori. Copy it again in Settings \u203A Browser.';
        return;
      }
      closePairing();
      redraw();
    });
  }

  function show(next) {
    if (view === next) return;
    view = next;
    store('view', view);
    draw(true);
    window.scrollTo(0, 0);
  }

  // An agent's list of actions, from a tap on its card. It adds a step to the browser's history,
  // so the browser's Back, a swipe back, or the page's own Back returns to the list where it was.
  function openActions(id) {
    listScroll = window.pageYOffset;
    pushed = false;
    try {
      history.pushState({ agent: id }, '');
      pushed = true;
    } catch (e) {}
    showActions(id);
  }

  function showActions(id) {
    opened = id;
    openedAgent = null;
    actions = null;
    draw(true);
    window.scrollTo(0, 0);
    var title = ui.list.querySelector('.a-nav-title');
    if (title) title.focus({ preventScroll: true });
    ask();
  }

  function back() {
    if (pushed) history.back();
    else closeActions();
  }

  function closeActions() {
    var id = opened;
    opened = null;
    openedAgent = null;
    actions = null;
    pushed = false;
    draw(true);
    window.scrollTo(0, listScroll);
    var button = ui.list.querySelector('[data-focus="open-' + id + '"]');
    if (button) button.focus({ preventScroll: true });
  }

  // The list of actions, asked for when it opens and again at each change the Mac sends.
  var asking = false;
  var askAgain = false;
  function ask() {
    if (opened == null) return;
    if (asking) { askAgain = true; return; }
    asking = true;
    askAgain = false;
    var id = opened;
    var controller = window.AbortController ? new AbortController() : null;
    var abort = controller ? setTimeout(function () { controller.abort(); }, TIMEOUT_MS) : null;
    fetch('actions/' + encodeURIComponent(id), { cache: 'no-store', signal: controller ? controller.signal : undefined })
      .then(function (response) {
        // Gone from the Mac: keep what it sent last.
        if (response.status === 404) return null;
        if (!response.ok) throw new Error('HTTP ' + response.status);
        return response.json();
      })
      .then(function (list) {
        if (opened !== id) return;
        if (list) actions = list;
        else if (!actions) actions = { turns: [] };
        draw();
      })
      .catch(function () {})
      .then(function () {
        if (abort) clearTimeout(abort);
        asking = false;
        if (askAgain) ask();
      });
  }

  // Folds the group numbered `n` away, or shows it again.
  function fold(n) {
    var at = folded.indexOf(n);
    if (at >= 0) folded.splice(at, 1);
    else folded.push(n);
    store('folded', folded);
    draw(true);
  }

  ui.showBoard.addEventListener('click', function () { show('board'); });
  ui.showAgents.addEventListener('click', function () { show('agents'); });
  ui.details.addEventListener('click', function () {
    detailed = !detailed;
    store('details', detailed);
    draw(true);
  });
  ui.pair.addEventListener('click', openPairing);
  ui.pairingGo.addEventListener('click', pairWithLink);
  ui.pairingCancel.addEventListener('click', closePairing);
  ui.pairingLink.addEventListener('keydown', function (event) {
    if (event.key === 'Enter') pairWithLink();
    if (event.key === 'Escape') closePairing();
  });
  // A press ends with its click, after the button has heard it; one that turns into a scroll is
  // cancelled; and one with no click lets go a moment after.
  document.addEventListener('pointerdown', function () { pressing = true; }, true);
  document.addEventListener('click', function () { setTimeout(release, 0); }, true);
  document.addEventListener('pointercancel', function () { setTimeout(release, 0); }, true);
  document.addEventListener('pointerup', function () { setTimeout(release, 400); }, true);
  // Done typing: the redraw that waited.
  ui.list.addEventListener('focusout', function () { setTimeout(drawIfWaiting, 0); });

  // The list is put back where it was by hand, not by the browser, which would scroll the list
  // of actions instead.
  if ('scrollRestoration' in history) history.scrollRestoration = 'manual';
  window.addEventListener('popstate', function (event) {
    var id = event.state && event.state.agent;
    if (id && view === 'agents') {
      if (id === opened) return;
      listScroll = window.pageYOffset;
      pushed = true;
      showActions(id);
    } else if (opened != null) {
      closeActions();
    }
  });
  document.addEventListener('keydown', function (event) {
    if (event.key === 'Escape' && opened != null) back();
  });

  var timer = null;
  var inFlight = false;
  var source = null;

  function accept(data) {
    failures = 0;
    if (typeof data.serverNow === 'number') clockOffset = data.serverNow - Date.now() / 1000;
    latest = data;
    ask();
  }

  function later(next) {
    if (timer) clearTimeout(timer);
    timer = setTimeout(function () { timer = null; next(); }, POLL_MS);
  }

  // The agents as events, sent at once and again on every change. The browser reconnects by
  // itself after a dropped connection; one it gives up on is opened again a little later.
  function listen() {
    if (!window.EventSource) { poll(); return; }
    if (source && source.readyState !== 2) return;
    source = new EventSource('events');
    source.onmessage = function (event) {
      var data;
      try { data = JSON.parse(event.data); } catch (e) { return; }
      accept(data);
      draw();
    };
    source.onerror = function () {
      failures += 1;
      draw();
      if (source && source.readyState === 2) {
        source = null;
        later(listen);
      }
    };
  }

  // Asking every few seconds, for a browser without EventSource.
  function poll() {
    if (inFlight) return;
    inFlight = true;
    var controller = window.AbortController ? new AbortController() : null;
    var abort = controller ? setTimeout(function () { controller.abort(); }, TIMEOUT_MS) : null;
    fetch('agents.json', { cache: 'no-store', signal: controller ? controller.signal : undefined })
      .then(function (response) {
        if (!response.ok) throw new Error('HTTP ' + response.status);
        return response.json();
      })
      .then(accept)
      .catch(function () { failures += 1; })
      .then(function () {
        if (abort) clearTimeout(abort);
        inFlight = false;
        draw();
        later(poll);
      });
  }

  // Safari 16.4 and later can keep the screen on; older ones need Auto-Lock set to Never.
  function keepAwake() {
    if (navigator.wakeLock && document.visibilityState === 'visible') {
      navigator.wakeLock.request('screen').catch(function () {});
    }
  }

  document.addEventListener('visibilitychange', function () {
    if (document.visibilityState === 'visible') { keepAwake(); listen(); }
  });

  setInterval(tick, 1000);
  answers.start(function () { redraw(); });
  // A list of actions open when the page was reloaded opens again.
  if (history.state && history.state.agent && view === 'agents') {
    pushed = true;
    showActions(history.state.agent);
  } else {
    draw();
  }
  keepAwake();
  listen();
})();
