import Foundation

/// The status board's page, built into Mimamori so every build serves it, with nothing to install.
/// It is written for Safari 15, the newest an iPad mini 4 runs: the old iPads the board is for.
///
/// It opens `events` for the agents (`StatusBoardPayload`), falling back to asking for
/// `agents.json` every 3 s in a browser without `EventSource`. The icon comes from the app.
public enum StatusBoardPage {
    /// The bytes of `file`; nil for the icon, which the app draws from its own.
    public static func data(for file: StatusBoardFile) -> Data? {
        switch file {
        case .page: Data(html.utf8)
        case .style: Data(css.utf8)
        case .script: Data(script.utf8)
        case .icon: nil
        }
    }

    /// The page.
    static let html = ##"""
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
<meta name="apple-mobile-web-app-title" content="Agents">
<meta name="color-scheme" content="dark light">
<meta name="referrer" content="no-referrer">
<link rel="apple-touch-icon" href="icon-180.png">
<link rel="stylesheet" href="board.css">
<title>Mimamori · Agents</title>
</head>
<body>
<div class="glow" aria-hidden="true"></div>
<header class="top">
  <div class="brand">
    <img src="icon-180.png" alt="" width="28" height="28">
    <span>Mimamori</span>
  </div>
  <div class="summary" id="summary" aria-live="polite"></div>
  <div class="clock" aria-hidden="true">
    <span class="time" id="time"></span>
    <span class="date" id="date"></span>
  </div>
</header>
<div class="banner" id="banner" role="status" hidden></div>
<main class="agents" id="agents"></main>
<section class="quiet" id="quiet" hidden>
  <div class="quiet-time" id="quiet-time"></div>
  <div class="quiet-note">All quiet. No agents at work.</div>
</section>
<script src="board.js"></script>
</body>
</html>
"""##

    /// Its style: Safari 15's CSS, without color-mix, :has or dvh.
    static let css = ##"""
/* Written for Safari 15 (an iPad mini 4 on iPadOS 15): no color-mix, :has, dvh or container queries. */

:root {
  --bg: #0c0c0f;
  --card: #1b1b20;
  --card-edge: #2a2a31;
  --text: #f4f4f6;
  --text-2: #a3a3ad;
  --text-3: #6d6d78;
  --chip: #26262d;

  --needs: #ff9f0a;
  --needs-bg: rgba(255, 159, 10, 0.12);
  --working: #0a84ff;
  --ready: #30d158;
  --running: #40c8e0;
  --ended: #8e8e93;

  --red: #ff453a; --orange: #ff9f0a; --yellow: #ffd60a; --green: #30d158; --mint: #66d4cf;
  --teal: #40c8e0; --cyan: #64d2ff; --blue: #0a84ff; --indigo: #5e5ce6; --purple: #bf5af2;
  --pink: #ff375f; --brown: #ac8e68;

  --mono: ui-monospace, "SF Mono", Menlo, monospace;
  --pad: max(20px, env(safe-area-inset-left));
}

@media (prefers-color-scheme: light) {
  :root {
    --bg: #f2f2f7;
    --card: #ffffff;
    --card-edge: #e3e3ea;
    --text: #111114;
    --text-2: #5c5c66;
    --text-3: #8e8e96;
    --chip: #e9e9ef;
    --needs: #f28a00;
    --needs-bg: rgba(255, 149, 0, 0.1);
    --working: #007aff;
    --ready: #28a745;
    --running: #1f9fb8;
  }
}

* { box-sizing: border-box; }

html, body {
  margin: 0;
  min-height: 100%;
  background: var(--bg);
  color: var(--text);
  font: 16px/1.35 -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif;
  -webkit-text-size-adjust: 100%;
  -webkit-font-smoothing: antialiased;
}

body {
  padding: max(16px, env(safe-area-inset-top)) var(--pad) max(20px, env(safe-area-inset-bottom));
}

[hidden] { display: none !important; }

/* Header */

.top {
  display: flex;
  align-items: center;
  gap: 16px;
  margin-bottom: 18px;
}

.brand {
  display: flex;
  align-items: center;
  gap: 9px;
  font-weight: 600;
  font-size: 17px;
  color: var(--text-2);
  flex: none;
}
.brand img { border-radius: 7px; }

.summary {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
  flex: 1;
  min-width: 0;
}

.chip {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  padding: 5px 12px;
  border-radius: 999px;
  background: var(--chip);
  font-size: 15px;
  font-weight: 600;
  white-space: nowrap;
}
.chip .dot { width: 9px; height: 9px; border-radius: 50%; background: currentColor; }
.chip.needsYou { background: var(--needs); color: #1a1000; }
.chip.needsYou .dot { background: #1a1000; }

.clock {
  display: flex;
  flex-direction: column;
  align-items: flex-end;
  flex: none;
  line-height: 1.1;
}
.clock .time { font-size: 28px; font-weight: 600; font-variant-numeric: tabular-nums; letter-spacing: -0.5px; }
.clock .date { font-size: 13px; color: var(--text-2); }

/* Banner for a quiet Mac, an unreadable snapshot or a lost connection */

.banner {
  margin: -4px 0 16px;
  padding: 11px 16px;
  border-radius: 12px;
  background: var(--chip);
  color: var(--text-2);
  font-size: 15px;
}
.banner.alert { background: rgba(255, 69, 58, 0.16); color: var(--text); }

/* Agents */

.agents {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(330px, 1fr));
  gap: 16px;
  align-items: start;
}
.agents.one {
  grid-template-columns: minmax(0, 720px);
  justify-content: center;
  margin-top: 6vh;
}
.agents.dim .card { opacity: 0.55; }

.card {
  position: relative;
  overflow: hidden;
  padding: 16px 18px 16px 22px;
  border-radius: 18px;
  background: var(--card);
  border: 1px solid var(--card-edge);
}
/* The repository's colour, down the card's edge. */
.card .edge {
  position: absolute;
  left: 0; top: 0; bottom: 0;
  width: 5px;
  background: var(--text-3);
}

.card.needsYou {
  border-color: var(--needs);
  background: linear-gradient(var(--needs-bg), var(--needs-bg)), var(--card);
  box-shadow: 0 0 0 1px var(--needs), 0 0 24px rgba(255, 159, 10, 0.25);
  animation: beckon 2.4s ease-in-out infinite;
}
.card.ended { opacity: 0.6; }

.head {
  display: flex;
  align-items: flex-start;
  gap: 10px;
}
.agent-name {
  flex: 1;
  min-width: 0;
  font-size: 21px;
  font-weight: 650;
  letter-spacing: -0.2px;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.state {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  flex: none;
  padding: 3px 10px;
  border-radius: 999px;
  font-size: 14px;
  font-weight: 600;
  background: var(--chip);
  white-space: nowrap;
}
.state .dot { width: 8px; height: 8px; border-radius: 50%; background: currentColor; }
.state .for { color: var(--text-2); font-weight: 500; font-variant-numeric: tabular-nums; }
.state.needsYou { background: var(--needs); color: #1a1000; }
.state.needsYou .for { color: rgba(26, 16, 0, 0.7); }
.state.working { color: var(--working); }
.state.working .dot { animation: pulse 1.6s ease-in-out infinite; }
.state.ready { color: var(--ready); }
.state.running { color: var(--running); }
.state.ended { color: var(--ended); }

.where {
  display: flex;
  align-items: center;
  gap: 10px;
  margin-top: 5px;
  font-size: 14px;
  color: var(--text-2);
  min-width: 0;
}
.repo { display: inline-flex; align-items: center; gap: 6px; flex: none; font-weight: 600; }
.repo .dot { width: 8px; height: 8px; border-radius: 50%; background: var(--text-3); }
.branch {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  min-width: 0;
  font-family: var(--mono);
  font-size: 13px;
}
.branch svg { flex: none; width: 13px; height: 13px; stroke: currentColor; fill: none; stroke-width: 1.6; }
.branch span { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }

.ask {
  margin-top: 12px;
  padding: 10px 12px;
  border-radius: 11px;
  background: var(--needs);
  color: #1a1000;
  font-weight: 600;
  font-size: 16px;
}

.task {
  margin-top: 11px;
  color: var(--text-2);
  font-size: 15px;
  display: -webkit-box;
  -webkit-box-orient: vertical;
  -webkit-line-clamp: 2;
  overflow: hidden;
}

.steps {
  list-style: none;
  margin: 12px 0 0;
  padding: 10px 0 0;
  border-top: 1px solid var(--card-edge);
}
.step {
  display: flex;
  align-items: baseline;
  gap: 8px;
  min-width: 0;
  padding: 2px 0;
  color: var(--text-3);
  font-size: 13px;
}
.step .tool { flex: none; font-weight: 600; }
.step .target {
  min-width: 0;
  font-family: var(--mono);
  font-size: 12px;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.step .mark { flex: none; width: 7px; height: 7px; border-radius: 50%; background: var(--card-edge); align-self: center; }
.step:first-child { color: var(--text); font-size: 15px; }
.step:first-child .target {
  font-size: 13.5px;
  white-space: normal;
  word-break: break-all;
  display: -webkit-box;
  -webkit-box-orient: vertical;
  -webkit-line-clamp: 2;
}
.step.live .mark { background: var(--working); animation: pulse 1.6s ease-in-out infinite; }
.card.needsYou .step.live .mark { background: var(--needs); }

.note { margin-top: 10px; font-size: 13px; color: var(--text-2); }
.note.collision { color: var(--needs); font-weight: 600; }

/* A bigger card when only one agent is at work. */
.agents.one .card { padding: 24px 28px 24px 32px; border-radius: 24px; }
.agents.one .card .edge { width: 7px; }
.agents.one .agent-name { font-size: 30px; }
.agents.one .where { font-size: 16px; }
.agents.one .task { font-size: 18px; -webkit-line-clamp: 3; }
.agents.one .step:first-child { font-size: 18px; }
.agents.one .step:first-child .target { font-size: 15px; }
.agents.one .ask { font-size: 19px; }

/* Nothing at work */

.quiet {
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  min-height: 62vh;
  gap: 10px;
  color: var(--text-2);
}
.quiet-time { font-size: 96px; font-weight: 200; letter-spacing: -3px; color: var(--text); font-variant-numeric: tabular-nums; }
.quiet-note { font-size: 19px; }

/* Someone needs you: a soft orange edge around the whole screen, visible from across the desk. */

.glow {
  position: fixed;
  left: 0; top: 0; right: 0; bottom: 0;
  pointer-events: none;
  box-shadow: inset 0 0 0 0 transparent;
  transition: box-shadow 0.6s;
  z-index: 10;
}
body.attention .glow {
  box-shadow: inset 0 0 0 4px var(--needs), inset 0 0 60px rgba(255, 159, 10, 0.35);
  animation: beckon-screen 2.4s ease-in-out infinite;
}

@keyframes pulse { 0%, 100% { opacity: 1; } 50% { opacity: 0.3; } }
@keyframes beckon { 0%, 100% { box-shadow: 0 0 0 1px var(--needs), 0 0 24px rgba(255, 159, 10, 0.25); }
                    50% { box-shadow: 0 0 0 1px var(--needs), 0 0 6px rgba(255, 159, 10, 0.1); } }
@keyframes beckon-screen { 0%, 100% { opacity: 1; } 50% { opacity: 0.45; } }

@media (prefers-reduced-motion: reduce) {
  .card.needsYou, .state .dot, .step.live .mark, body.attention .glow { animation: none !important; }
}

@media (max-width: 560px) {
  .top { flex-wrap: wrap; }
  .summary { order: 3; flex-basis: 100%; }
  .agents { grid-template-columns: 1fr; }
}
"""##

    /// Its script: plain ES2017, which Safari 15 runs.
    static let script = ##"""
// Mimamori's status board. The Mac sends the agents as they change, and the page draws them.
// Written for Safari 15: plain ES2017, no modules, no Array.at or structuredClone.
(function () {
  'use strict';

  // How often to ask without EventSource, and how soon to reopen a stream the browser gave up on.
  var POLL_MS = 3000;
  var TIMEOUT_MS = 8000;
  // Mimamori rewrites its snapshot at least every 15 minutes; older than this, it is not trusted.
  var STALE_AFTER = 45 * 60;
  // Lost requests in a row before the board says it can't reach the Mac.
  var FAILURES_SHOWN = 2;

  var ORDER = ['needsYou', 'working', 'ready', 'running', 'ended'];
  var LABELS = { needsYou: 'Needs you', working: 'Working', ready: 'Ready', running: 'Running', ended: 'Ended' };
  var COLORS = ['red', 'orange', 'yellow', 'green', 'mint', 'teal', 'cyan', 'blue', 'indigo', 'purple', 'pink', 'brown'];

  var $ = function (id) { return document.getElementById(id); };
  var ui = {
    summary: $('summary'), banner: $('banner'), agents: $('agents'), quiet: $('quiet'),
    time: $('time'), date: $('date'), quietTime: $('quiet-time')
  };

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

  function capitalized(text) {
    return text ? text.charAt(0).toUpperCase() + text.slice(1) : text;
  }

  function duration(seconds) {
    var s = Math.max(0, Math.floor(seconds));
    if (s < 60) return s + 's';
    var m = Math.floor(s / 60);
    if (m < 60) return m + 'm';
    var h = Math.floor(m / 60);
    if (h < 24) return m % 60 ? h + 'h ' + (m % 60) + 'm' : h + 'h';
    return Math.floor(h / 24) + 'd';
  }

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

  function repoColor(name) {
    return COLORS.indexOf(name) >= 0 ? 'var(--' + name + ')' : null;
  }

  function card(agent) {
    var state = LABELS[agent.state] ? agent.state : 'running';
    var node = el('article', 'card ' + state);

    var edge = el('div', 'edge');
    var color = repoColor(agent.repositoryColor);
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
      node.appendChild(el('div', 'ask', capitalized(agent.status)));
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
      node.appendChild(el('div', 'note', capitalized(agent.status)));
    }

    if (agent.collision) node.appendChild(el('div', 'note collision', '\u26A0\uFE0E ' + agent.collision));
    if (agent.others > 0) {
      node.appendChild(el('div', 'note', '+' + agent.others + ' more agent' + (agent.others === 1 ? '' : 's') + ' in this worktree'));
    }
    return node;
  }

  function summaryChip(state, count) {
    var text;
    if (state === 'needsYou') text = count + (count === 1 ? ' needs you' : ' need you');
    else text = count + ' ' + LABELS[state].toLowerCase();
    var chip = el('span', 'chip ' + state);
    chip.appendChild(dot());
    chip.appendChild(el('span', null, text));
    if (state !== 'needsYou') chip.style.color = 'var(--' + (state === 'ended' ? 'ended' : state) + ')';
    return chip;
  }

  // Why the states on screen may not be current, or nil when they are.
  function doubt(data) {
    // Mimamori says so as it quits, then the connection drops: say why rather than just that.
    if (data && !data.mimamoriRunning) return { text: 'Mimamori isn\u2019t running on the Mac. These are the last states it saw.' };
    if (failures >= FAILURES_SHOWN) return { text: 'Can\u2019t reach the Mac. Trying again\u2026', alert: true };
    if (!data) return null;
    if (data.problem) return { text: data.problem, alert: true };
    if (data.writtenAt && data.serverNow - data.writtenAt > STALE_AFTER) {
      return { text: 'No word from Mimamori for ' + duration(data.serverNow - data.writtenAt) + '. These states may be out of date.' };
    }
    return null;
  }

  function draw() {
    var data = latest;
    var agents = (data && data.agents) || [];
    var why = doubt(data);
    var key = JSON.stringify([agents, why]);
    if (key === drawnKey) return;
    drawnKey = key;

    ui.banner.hidden = !why;
    ui.banner.className = 'banner' + (why && why.alert ? ' alert' : '');
    ui.banner.textContent = why ? why.text : '';

    var counts = {};
    agents.forEach(function (a) { counts[a.state] = (counts[a.state] || 0) + 1; });
    ui.summary.textContent = '';
    ORDER.forEach(function (state) {
      if (counts[state]) ui.summary.appendChild(summaryChip(state, counts[state]));
    });

    ui.agents.textContent = '';
    agents.forEach(function (a) { ui.agents.appendChild(card(a)); });
    ui.agents.className = 'agents' + (agents.length === 1 ? ' one' : '') + (why ? ' dim' : '');
    ui.agents.hidden = !agents.length;
    ui.quiet.hidden = agents.length > 0 || !data;

    var needed = counts.needsYou || 0;
    document.body.classList.toggle('attention', needed > 0 && !why);
    document.title = (needed ? '(' + needed + ') ' : '') + 'Mimamori \u00B7 Agents';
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
      spans[i].textContent = isNaN(since) ? '' : duration(now - since);
    }
  }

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
  tick();
  keepAwake();
  listen();
})();
"""##
}
