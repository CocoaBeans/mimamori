// The Agents view: the agents in the iPhone's groups, each on the iPhone's card, detailed or
// compact, and an agent's list of actions from a tap on its card. board.js says when to draw;
// board-core.js works out what they say.
// Written for Safari 15: plain ES2017, no modules, no Array.at or structuredClone.
var MimamoriCards = (function () {
  'use strict';

  var core = window.MimamoriBoard;
  // The files a card names before "+3 more".
  var FILES_SHOWN = 6;
  // Updates for what moves with the clock, set when the cards are drawn and run each second.
  var live = [];

  function el(tag, cls, text) {
    var node = document.createElement(tag);
    if (cls) node.className = cls;
    if (text != null) node.textContent = text;
    return node;
  }

  function add(parent, tag, cls, text) {
    var node = el(tag, cls, text);
    parent.appendChild(node);
    return node;
  }

  function hidden(node) {
    node.setAttribute('aria-hidden', 'true');
    return node;
  }

  // The card's colour: its state's, or the Waiting on tasks group's while it waits on what it started.
  function tintOf(agent) {
    return core.groupOf(agent) === 'waitingOnTasks' ? 'waitingOnTasks' : core.stateOf(agent);
  }

  // A disc of the card's colour with the agent's initial; a mark when it needs you or collides.
  function badge(agent, tint, small) {
    var node = hidden(el('span', 'badge t-' + tint + (small ? ' small' : ''), (agent.agent || '?').charAt(0)));
    if (agent.collision) add(node, 'span', 'mark', '!');
    else if (agent.state === 'needsYou') add(node, 'span', 'mark', '\u2022');
    return node;
  }

  // "Working 2:03", "Ready since 4:02 PM": a stopwatch for what goes on now, a time of day otherwise.
  function timerText(agent, now) {
    var verb = core.VERBS[core.stateOf(agent)];
    if (agent.state === 'needsYou' || agent.state === 'working') return verb + ' ' + core.timer(now - agent.since);
    var at = new Date(agent.since * 1000).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' });
    return (agent.state === 'ended' ? verb + ' ' : verb + ' since ') + at;
  }

  // A kind of step's mark, coloured as the iPhone colours its symbol.
  function kind(category) {
    return hidden(el('span', 'kind c-' + category));
  }

  // Five small blocks, as many lit as the change is large: green for lines added, red for removed.
  function diffBar(additions, deletions) {
    var blocks = core.diffBlocks(additions, deletions);
    var bar = el('span', 'diffbar');
    bar.setAttribute('role', 'img');
    bar.setAttribute('aria-label', additions + ' lines added, ' + deletions + ' removed');
    bar.title = '+' + additions + ' \u2212' + deletions;
    for (var i = 0; i < 5; i++) {
      add(bar, 'i', i < blocks.added ? 'added' : i < blocks.added + blocks.removed ? 'removed' : null);
    }
    return bar;
  }

  // The turn's tool calls as marks along a thin strip, redrawn each second while the turn runs.
  function strip(agent, parent) {
    var row = add(parent, 'div', 'a-strip');
    var bar = add(row, 'div', 'strip');
    bar.setAttribute('role', 'img');
    var quiet = add(row, 'span', 'a-quiet');
    function draw(now) {
      var line = core.timeline(agent, now);
      if (!line) return;
      bar.textContent = '';
      line.marks.forEach(function (mark) {
        var color = mark.failed ? 'failed' : mark.waiting ? 'waiting' : 'c-' + mark.category;
        var node = add(bar, 'i', color + (mark.running ? ' running' : ''));
        var width = 'max(3px, ' + (mark.length * 100) + '%)';
        node.style.width = width;
        node.style.left = 'min(' + (mark.start * 100) + '%, calc(100% - ' + width + '))';
      });
      var text = core.timelineText(line);
      bar.setAttribute('aria-label', text);
      bar.title = text;
      var words = core.quietText(agent, line);
      quiet.textContent = words ? '\u231B\uFE0E ' + words : '';
      quiet.hidden = !words;
    }
    return draw;
  }

  function clocks(agent, parent) {
    var node = add(parent, 'span', 'clocks');
    node.title = 'Turn: since the prompt the agent is working on, or how long the last one took. ' +
      'Session: since the session started; for one that started before Mimamori, since its process started ' +
      'or Mimamori first heard from it.';
    return function (now) {
      var parts = core.clockParts(agent, now);
      node.textContent = parts.length ? '\u25F7\uFE0E ' + parts.join(' \u00B7 ') : '';
      node.hidden = !parts.length;
    };
  }

  function changes(card, parent) {
    var node = add(parent, 'span', 'changes');
    if (card.changes.files) node.appendChild(diffBar(card.changes.additions, card.changes.deletions));
    add(node, 'span', null, core.changesText(card.changes));
    if (card.changes.flagged) add(node, 'span', 'flagged', '\u26A0\uFE0E ' + card.changes.flagged);
    return node;
  }

  // One of the turn's latest steps: kind, tool, what it acted on, and when or how it ended.
  function stepLine(step, card, parent) {
    var row = add(parent, 'div', 'stepline');
    row.appendChild(kind(core.toolCategory(step.toolName)));
    add(row, 'span', 'tool', step.toolName);
    if (step.summary) add(row, 'span', 'target', step.summary);
    var when = add(row, 'span', 'when');
    return function (now) {
      if (step.finishedAt != null) {
        when.className = 'when' + (step.failed ? ' failed' : '');
        when.textContent = (step.failed ? 'failed ' : '') + core.relative(step.finishedAt, now);
      } else if (step.id === card.waitingCallID) {
        when.className = 'when waiting';
        when.textContent = 'needs you';
      } else {
        when.className = 'when running';
        when.textContent = 'running';
      }
    };
  }

  function files(card, parent) {
    var row = add(parent, 'div', 'files');
    card.files.slice(0, FILES_SHOWN).forEach(function (file) {
      var chip = add(row, 'span', 'file' + (file.flagged ? ' flagged' : ''));
      chip.title = file.path;
      add(chip, 'span', null, core.fileName(file.path));
      if (file.additions != null && file.deletions != null) chip.appendChild(diffBar(file.additions, file.deletions));
    });
    if (card.files.length > FILES_SHOWN) add(row, 'span', 'more', '+' + (card.files.length - FILES_SHOWN) + ' more');
  }

  function subagents(list, parent) {
    var section = add(parent, 'div', 'a-section');
    add(section, 'div', 'a-section-title', list.length === 1 ? 'Subagent' : 'Subagents');
    list.forEach(function (subagent) {
      var running = subagent.finishedAt == null;
      var item = add(section, 'div', 'a-item' + (running ? '' : ' done'));
      var line = add(item, 'div', 'a-item-line');
      line.appendChild(hidden(el('span', running ? 'kind c-subagent' : 'kind done')));
      add(line, 'span', 'a-item-title', subagent.title);
      if (subagent.description) add(line, 'span', 'a-item-note', subagent.description);
      add(line, 'span', 'a-item-count', subagent.steps === 1 ? '1 step' : subagent.steps + ' steps');
      var time = add(line, 'span', 'a-item-time' + (running ? ' c-subagent-text' : ''));
      if (subagent.worktree) add(item, 'div', 'a-item-sub', '\u2387 in its own worktree, ' + subagent.worktree);
      if (running && subagent.lastStep) add(item, 'div', 'a-item-mono', subagent.lastStep);
      live.push(function (now) {
        time.textContent = running ? core.span(now - subagent.startedAt)
          : 'done in ' + core.span(subagent.finishedAt - subagent.startedAt);
      });
    });
  }

  function commands(list, parent) {
    var section = add(parent, 'div', 'a-section');
    add(section, 'div', 'a-section-title', 'In the background');
    list.forEach(function (command) {
      var running = command.finishedAt == null;
      var item = add(section, 'div', 'a-item' + (running ? '' : ' done'));
      var line = add(item, 'div', 'a-item-line');
      line.appendChild(hidden(el('span', running ? 'kind c-command' : command.failed ? 'kind failed' : 'kind done')));
      add(line, 'span', 'a-item-title', command.description || command.command || 'Command');
      var time = add(line, 'span', 'a-item-time' + (running ? ' c-command-text' : command.failed ? ' failed-text' : ''));
      if (command.command && command.description) add(item, 'div', 'a-item-mono', command.command);
      if (command.outcome) time.textContent = command.outcome;
      else live.push(function (now) { time.textContent = core.span(now - command.startedAt); });
    });
  }

  function others(list, parent) {
    var section = add(parent, 'div', 'a-section');
    add(section, 'div', 'a-section-title', 'Also here');
    list.forEach(function (other) {
      var line = add(section, 'div', 'a-item-line');
      line.appendChild(hidden(el('span', 'kind s-' + core.stateOf(other))));
      add(line, 'span', 'a-item-title', other.agent);
      add(line, 'span', 'a-item-dot', '\u00B7');
      add(line, 'span', 'a-item-note' + (other.state === 'needsYou' ? ' needs' : ''), other.status);
    });
  }

  // An agent's questions to read, and the options each offers: round where one is chosen, square
  // where several may be.
  function questions(list, parent, where) {
    var section = add(parent, 'div', 'questions');
    list.forEach(function (question) {
      var item = add(section, 'div', 'question');
      if (question.header) add(item, 'div', 'q-header', question.header);
      add(item, 'div', 'q-text', question.question);
      (question.options || []).forEach(function (option) {
        var row = add(item, 'div', 'q-option');
        row.appendChild(hidden(el('span', 'q-mark', question.multiSelect ? '\u25A1' : '\u25CB')));
        var words = add(row, 'div');
        add(words, 'div', 'q-label', option.label);
        if (option.description) add(words, 'div', 'q-note', option.description);
      });
    });
    add(section, 'div', 'q-where', where);
  }

  // The request waiting for an answer, as the iPhone shows it, to read: the page can't answer.
  function request(agent, parent) {
    var plan = agent.permissionRequest;
    var panel = add(parent, 'div', 'request');
    if (plan.questions && plan.questions.length) {
      add(panel, 'div', 'request-title', plan.questions.length === 1
        ? 'Has a question for you' : 'Has ' + plan.questions.length + ' questions for you');
      questions(plan.questions, panel, 'Answer it on the Mac or on your iPhone');
      return;
    }
    add(panel, 'div', 'request-title', 'Asks to use ' + plan.tool);
    if (plan.detail) {
      var detail = add(panel, 'pre', 'request-detail', plan.detail);
      detail.setAttribute('aria-label', 'Command: ' + plan.detail);
    }
    if (plan.autoAnswer) {
      var countdown = add(panel, 'div', 'request-countdown' + (plan.autoAnswer.allow ? ' allowing' : ''));
      live.push(function (now) { countdown.textContent = core.autoAnswerText(plan.autoAnswer, now); });
    }
    add(panel, 'div', 'q-where', 'Answer it on the Mac or on your iPhone');
  }

  // An agent's card. With `onOpen`, a tap on it, or on its › button, opens its list of actions.
  function card(agent, detailed, now, onOpen) {
    var tint = tintOf(agent);
    var data = agent.card;
    var node = el('article', 'acard t-' + tint + (detailed ? ' detailed' : ''));
    var summary = add(node, 'div', 'a-summary');
    summary.appendChild(badge(agent, tint));
    var body = add(summary, 'div', 'a-body');

    var head = add(body, 'div', 'a-head');
    var repo = add(head, 'span', 'a-repo');
    var color = core.repoColor(agent.repositoryColor);
    if (color) hidden(add(repo, 'span', 'repo-dot')).style.background = color;
    add(repo, 'span', null, agent.repository || '');
    var steps = core.stepsText(agent, detailed);
    if (steps) add(head, 'span', 'a-steps', steps);
    var timer = add(head, 'span', 'a-timer t-' + tint);
    live.push(function (now) { timer.textContent = timerText(agent, now); });
    if (onOpen && agent.id) opens(node, head, agent, onOpen);

    var where = add(body, 'div', 'a-worktree');
    add(where, 'span', null, agent.worktree || '');
    if (agent.others > 0) add(where, 'b', null, '+' + agent.others);

    add(body, 'div', 'a-status' + (agent.state === 'needsYou' ? ' needs' : ''),
      (agent.agent || 'Agent') + ' \u00B7 ' + core.statusText(agent, detailed));
    if (core.timeline(agent, now)) live.push(strip(agent, body));
    if (agent.collision) add(body, 'div', 'a-collision', '\u26A0\uFE0E ' + agent.collision);

    if (detailed) {
      if (agent.task) add(body, 'div', 'a-task', agent.task.trim());
      if (data) {
        var latest = (data.calls || []).slice(-3).reverse();
        if (latest.length) {
          var list = add(body, 'div', 'steplines');
          latest.forEach(function (step) { live.push(stepLine(step, data, list)); });
        }
        if (data.files && data.files.length) files(data, body);
        var footer = add(body, 'div', 'a-footer');
        live.push(clocks(agent, footer));
        changes(data, footer);
      }
    } else if (data) {
      var compact = add(body, 'div', 'a-footer compact');
      var activity = add(compact, 'span', 'activity');
      var last = add(activity, 'span', 'a-last');
      live.push(function (now) { last.textContent = core.lastCallText(agent, now) || core.callsText(agent) || ''; });
      var runningSubagents = (data.subagents || []).filter(function (s) { return s.finishedAt == null; }).length;
      if (runningSubagents) {
        add(activity, 'span', 'c-subagent-text', runningSubagents === 1 ? '1 subagent' : runningSubagents + ' subagents');
      }
      var runningCommands = (data.commands || []).filter(function (c) { return c.finishedAt == null; }).length;
      if (runningCommands) add(activity, 'span', 'c-command-text', runningCommands + ' in the background');
      var status = add(compact, 'span', 'a-status-right');
      live.push(clocks(agent, status));
      changes(data, status);
    }
    if (detailed && data && data.subagents && data.subagents.length) subagents(data.subagents, body);
    if (detailed && data && data.commands && data.commands.length) commands(data.commands, body);
    if (data && data.others && data.others.length) others(data.others, body);

    if (agent.permissionRequest) request(agent, node);
    else {
      var asked = core.questionsToRead(agent);
      if (asked) questions(asked, add(node, 'div', 'request'), 'Answer it on the Mac, in the agent\u2019s own dialog');
    }
    return node;
  }

  // The card opens the agent's list of actions: the › button for the keyboard and screen
  // readers, anywhere else on the card for a finger, unless that was to select its text.
  function opens(node, head, agent, onOpen) {
    node.className += ' opens';
    var button = add(head, 'button', 'a-open');
    button.type = 'button';
    button.setAttribute('data-focus', 'open-' + agent.id);
    button.setAttribute('aria-label', 'Show the steps of ' + (agent.agent || 'the agent') + ' in ' + core.actionsTitle(agent));
    button.title = 'Show every step this agent took';
    button.addEventListener('click', function () { onOpen(agent.id); });
    node.addEventListener('click', function (event) {
      if (event.target.closest && event.target.closest('button, a')) return;
      var selected = window.getSelection ? String(window.getSelection()) : '';
      if (!selected) onOpen(agent.id);
    });
  }

  // "Needs you 2" on a tab of the group's colour; a press folds the group away.
  function groupHead(entry, folded, onToggle) {
    var group = entry.group;
    var count = entry.agents.length;
    var button = el('button', 'group-head t-' + group.id);
    button.type = 'button';
    button.setAttribute('data-group', String(group.n));
    button.setAttribute('data-focus', 'group-' + group.n);
    button.setAttribute('aria-expanded', folded ? 'false' : 'true');
    button.setAttribute('aria-label', group.title + ', ' + (count === 1 ? '1 agent' : count + ' agents'));
    button.title = folded ? 'Show these agents' : 'Fold these agents away';
    hidden(add(button, 'span', 'chevron'));
    add(button, 'span', 'group-title', group.title);
    add(button, 'span', 'group-count', String(count));
    if (folded) {
      var badges = hidden(add(button, 'span', 'group-badges'));
      entry.agents.slice(0, 8).forEach(function (agent) { badges.appendChild(badge(agent, tintOf(agent), true)); });
    }
    button.addEventListener('click', function () { onToggle(group.n); });
    return button;
  }

  // Draws `agents` into `container`. `folded` holds the numbers of the groups folded away.
  function draw(container, agents, options) {
    live = [];
    container.textContent = '';
    core.groups(agents).forEach(function (entry) {
      var folded = options.folded.indexOf(entry.group.n) >= 0;
      var section = add(container, 'section', 'group');
      section.appendChild(groupHead(entry, folded, options.onToggle));
      if (folded) return;
      entry.agents.forEach(function (agent) {
        section.appendChild(card(agent, options.detailed, options.now, options.onOpen));
      });
    });
    tick(options.now);
  }

  // A time of day: a step's to the second, a turn's to the minute.
  function clockTime(seconds, withSeconds) {
    var parts = withSeconds ? { hour: 'numeric', minute: '2-digit', second: '2-digit' } : { hour: 'numeric', minute: '2-digit' };
    return new Date(seconds * 1000).toLocaleTimeString([], parts);
  }

  // One step: its kind, its tool and the subagent that took it, what it acted on, when it started,
  // and how long it took, or that it runs or waits on you.
  function actionRow(call, actions, parent) {
    var row = add(parent, 'li', 'action');
    row.appendChild(kind(core.toolCategory(call.toolName)));
    var words = add(row, 'div', 'action-words');
    var head = add(words, 'div', 'action-head');
    add(head, 'span', 'action-tool', call.toolName);
    var by = core.subagentOf(call, actions.subagentTitles);
    if (by) {
      var tag = add(head, 'span', 'action-by');
      add(tag, 'span', 'sr', 'by the ');
      add(tag, 'span', null, by);
      add(tag, 'span', 'sr', ' subagent');
    }
    if (call.summary) add(words, 'div', 'action-target', call.summary);
    var side = add(row, 'div', 'action-side');
    add(side, 'div', 'action-time', clockTime(call.startedAt, true));
    var state = add(side, 'div', 'action-state');
    function show(now) {
      var said = core.actionState(call, actions.waitingCallID, now);
      state.className = 'action-state ' + said.tone;
      state.textContent = said.text;
    }
    // Only a running step's time moves.
    if (call.finishedAt == null && call.id !== actions.waitingCallID) live.push(show);
    else show(null);
  }

  // A turn: its heading, with the prompt that started it, and its steps, newest first.
  function turnSection(turn, index, agent, actions, parent) {
    var section = add(parent, 'section', 'turn');
    var head = add(section, 'div', 'turn-head');
    var line = add(head, 'div', 'turn-line');
    add(line, 'h2', 'turn-label', core.turnLabel(turn, index, agent));
    if (turn.startedAt != null) add(line, 'span', 'turn-time', clockTime(turn.startedAt, false));
    add(line, 'span', 'turn-count', core.stepCount(turn.calls.length));
    if (turn.prompt) add(head, 'div', 'turn-prompt', turn.prompt);
    var list = add(section, 'ul', 'actions');
    if (!turn.calls.length) add(list, 'li', 'action none', 'No steps yet.');
    turn.calls.forEach(function (call) { actionRow(call, actions, list); });
  }

  // The bar over the list of actions: Back, and where the agent works.
  function actionsBar(id, onBack) {
    var nav = el('nav', 'a-nav');
    nav.setAttribute('data-actions', id);
    var back = add(nav, 'button', 'a-back');
    back.type = 'button';
    back.title = 'Back to all the agents';
    back.setAttribute('aria-label', 'Back to Agents');
    hidden(add(back, 'span', 'a-back-mark'));
    add(back, 'span', null, 'Agents');
    back.addEventListener('click', onBack);
    var title = add(nav, 'h1', 'a-nav-title');
    title.tabIndex = -1;
    return nav;
  }

  // An agent's list of actions, as the iPhone's: its card, detailed, then every step of the turn
  // under way, newest first, then the turns before it under their prompts. `agent` is null once it
  // has left Mimamori's list, and `actions` until the Mac has sent them. The bar stays as it is
  // between redraws, so the keyboard stays where it was.
  function drawActions(container, agent, actions, options) {
    live = [];
    var nav = container.firstChild;
    if (!nav || nav.getAttribute('data-actions') !== options.id) {
      container.textContent = '';
      nav = container.appendChild(actionsBar(options.id, options.onBack));
    }
    while (nav.nextSibling) container.removeChild(nav.nextSibling);
    nav.querySelector('.a-nav-title').textContent = core.actionsTitle(agent || options.last);
    if (agent) container.appendChild(card(agent, true, options.now, null));
    else add(container, 'p', 'a-note', 'This agent has left Mimamori\u2019s list.');
    if (actions) {
      if (!actions.turns.length) add(container, 'p', 'a-note', 'No steps yet.');
      actions.turns.forEach(function (turn, index) { turnSection(turn, index, agent, actions, container); });
    } else if (agent) {
      var asking = add(container, 'p', 'a-note');
      hidden(add(asking, 'span', 'spinner'));
      add(asking, 'span', null, 'Asking the Mac for its steps\u2026');
    }
    tick(options.now);
  }

  // Once a second: timers, clocks, strips, steps' ages and countdowns.
  function tick(now) {
    for (var i = 0; i < live.length; i++) live[i](now);
  }

  return { draw: draw, drawActions: drawActions, tick: tick };
})();
