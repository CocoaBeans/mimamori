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
    list: $('list'), empty: $('empty'), showBoard: $('show-board'), showAgents: $('show-agents'), details: $('details')
  };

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

  function draw() {
    var data = latest;
    var agents = (data && data.agents) || [];
    var why = core.doubt(data, failures);
    var key = JSON.stringify([agents, why, view, detailed, folded]);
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
    ui.showBoard.setAttribute('aria-pressed', board ? 'true' : 'false');
    ui.showAgents.setAttribute('aria-pressed', board ? 'false' : 'true');
    ui.details.hidden = board;
    ui.details.setAttribute('aria-pressed', detailed ? 'true' : 'false');
    ui.details.title = detailed
      ? 'Showing each agent\u2019s task, steps, files, subagents and commands. Press for one line per agent.'
      : 'Show each agent\u2019s task, steps, files, subagents and commands';

    // A redraw replaces the group titles: keep the keyboard on the one it was on.
    var focused = document.activeElement && document.activeElement.getAttribute('data-group');
    ui.agents.textContent = '';
    ui.list.textContent = '';
    if (board) {
      agents.forEach(function (a) { ui.agents.appendChild(card(a)); });
      ui.agents.className = 'agents' + (agents.length === 1 ? ' one' : '') + (why ? ' dim' : '');
    } else {
      window.MimamoriCards.draw(ui.list, agents, { detailed: detailed, folded: folded, now: macNow(), onToggle: fold });
      ui.list.className = 'list' + (why ? ' dim' : '');
      var again = focused && ui.list.querySelector('[data-group="' + focused + '"]');
      if (again) again.focus({ preventScroll: true });
    }
    ui.agents.hidden = !board || !agents.length;
    ui.quiet.hidden = !board || agents.length > 0 || !data;
    ui.list.hidden = board || !agents.length;
    ui.empty.hidden = board || agents.length > 0 || !data;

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

  function show(next) {
    if (view === next) return;
    view = next;
    store('view', view);
    draw();
    window.scrollTo(0, 0);
  }

  // Folds the group numbered `n` away, or shows it again.
  function fold(n) {
    var at = folded.indexOf(n);
    if (at >= 0) folded.splice(at, 1);
    else folded.push(n);
    store('folded', folded);
    draw();
  }

  ui.showBoard.addEventListener('click', function () { show('board'); });
  ui.showAgents.addEventListener('click', function () { show('agents'); });
  ui.details.addEventListener('click', function () {
    detailed = !detailed;
    store('details', detailed);
    draw();
  });

  var timer = null;
  var inFlight = false;
  var source = null;

  function accept(data) {
    failures = 0;
    if (typeof data.serverNow === 'number') clockOffset = data.serverNow - Date.now() / 1000;
    latest = data;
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
  draw();
  keepAwake();
  listen();
})();
