// What the status board works out apart from drawing: wording, durations, states and doubts.
// board.js draws with it, and Core's tests run it in JavaScriptCore, so it touches no page.
// Written for Safari 15: plain ES2017, no modules, no Array.at or structuredClone.
var MimamoriBoard = (function () {
  'use strict';

  // Mimamori rewrites its snapshot at least every 15 minutes; older than this, it is not trusted.
  var STALE_AFTER = 45 * 60;
  // Lost requests in a row before the board says it can't reach the Mac.
  var FAILURES_SHOWN = 2;

  var ORDER = ['needsYou', 'working', 'ready', 'running', 'ended'];
  var LABELS = { needsYou: 'Needs you', working: 'Working', ready: 'Ready', running: 'Running', ended: 'Ended' };
  var COLORS = ['red', 'orange', 'yellow', 'green', 'mint', 'teal', 'cyan', 'blue', 'indigo', 'purple', 'pink', 'brown'];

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

  // A state the page knows; one from a newer Mac reads as running.
  function stateOf(agent) {
    return LABELS[agent.state] ? agent.state : 'running';
  }

  // The CSS colour for a repository's colour name, or null for one the page doesn't know.
  function repoColor(name) {
    return COLORS.indexOf(name) >= 0 ? 'var(--' + name + ')' : null;
  }

  // How many agents are in each state, by state.
  function counts(agents) {
    var result = {};
    agents.forEach(function (a) { result[a.state] = (result[a.state] || 0) + 1; });
    return result;
  }

  // The summary's words for `count` agents in `state`: "2 need you", "3 working".
  function summaryText(state, count) {
    if (state === 'needsYou') return count + (count === 1 ? ' needs you' : ' need you');
    return count + ' ' + LABELS[state].toLowerCase();
  }

  function othersText(count) {
    return '+' + count + ' more agent' + (count === 1 ? '' : 's') + ' in this worktree';
  }

  // The tab's title, with how many agents need you in front.
  function title(needed) {
    return (needed ? '(' + needed + ') ' : '') + 'Mimamori \u00B7 Agents';
  }

  // Why the states on screen may not be current, or null when they are, given the latest data
  // (null before any) and how many requests in a row were lost.
  function doubt(data, failures) {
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

  // ---- The Agents view: the iPhone's screen, worked out as AgentCardView.swift does ----

  // A narrower window than this opens on the Agents view, a wider one on the board.
  var NARROW = 700;
  // A working agent this long without a tool call is probably stuck, or thinking hard.
  var QUIET_AFTER = 3 * 60;

  // The Agents window's groups, in its order. `n` is the number the iPhone folds each by.
  var GROUPS = [
    { id: 'needsYou', n: 0, title: 'Needs you' },
    { id: 'working', n: 1, title: 'Working' },
    { id: 'waitingOnTasks', n: 4, title: 'Waiting on tasks' },
    { id: 'ready', n: 2, title: 'Ready' },
    { id: 'ended', n: 3, title: 'Ended' }
  ];

  var VERBS = { needsYou: 'Waiting', working: 'Working', ready: 'Ready', running: 'Running', ended: 'Ended' };

  // Tool names by kind of step, across agents (AgentToolCategory).
  var TOOLS = {
    edit: ['Edit', 'Write', 'MultiEdit', 'NotebookEdit', 'Delete', 'write_file', 'patch', 'apply_patch', 'edit_file',
           'delete_file', 'replace'],
    command: ['Bash', 'BashOutput', 'KillShell', 'Shell', 'terminal', 'execute_code', 'process', 'run_shell_command'],
    read: ['Read', 'NotebookRead', 'read_file', 'view_file', 'read_many_files'],
    search: ['Grep', 'Glob', 'LS', 'search_files', 'list_files', 'find_files', 'glob', 'search_file_content', 'list_directory'],
    web: ['WebFetch', 'WebSearch', 'web_search', 'web_extract', 'web_fetch', 'google_web_search'],
    subagent: ['Task', 'Agent', 'delegate_task'],
    question: ['AskUserQuestion', 'clarify']
  };
  var KINDS = [['edit', 'edit', 'edits'], ['command', 'command', 'commands'], ['read', 'read', 'reads'],
               ['search', 'search', 'searches'], ['web', 'web lookup', 'web lookups'], ['subagent', 'subagent', 'subagents'],
               ['question', 'question', 'questions'], ['other', 'other step', 'other steps']];

  function defaultView(width) {
    return width < NARROW ? 'agents' : 'board';
  }

  // The agent's group: Waiting on tasks while it waits on what it started, otherwise its state's.
  function groupOf(agent) {
    if (!agent.collision && agent.card && agent.card.waitsOnBackground) return 'waitingOnTasks';
    if (agent.state === 'needsYou' || agent.state === 'ready' || agent.state === 'ended') return agent.state;
    return 'working';
  }

  // The agents in their groups, keeping the Mac's order, empty groups left out.
  function groups(agents) {
    return GROUPS.map(function (group) {
      return { group: group, agents: agents.filter(function (a) { return groupOf(a) === group.id; }) };
    }).filter(function (entry) { return entry.agents.length > 0; });
  }

  function toolCategory(name) {
    for (var i = 0; i < KINDS.length - 1; i++) {
      if (TOOLS[KINDS[i][0]].indexOf(name) >= 0) return KINDS[i][0];
    }
    return name && name.indexOf('browser') === 0 ? 'web' : 'other';
  }

  // "4 edits, 2 commands, 1 read": counts of steps by kind, edits first.
  function describeCounts(counts) {
    return KINDS.filter(function (kind) { return counts[kind[0]] > 0; }).map(function (kind) {
      return counts[kind[0]] === 1 ? '1 ' + kind[1] : counts[kind[0]] + ' ' + kind[2];
    }).join(', ');
  }

  // "42s", "12m", "5h 12m", "2d 3h": a span of time, as the iPhone's cards say it.
  function span(seconds) {
    var s = Math.max(0, Math.floor(seconds));
    if (s < 60) return s + 's';
    if (s < 3600) return Math.floor(s / 60) + 'm';
    if (s < 86400) {
      var m = Math.floor((s % 3600) / 60);
      return Math.floor(s / 3600) + 'h' + (m ? ' ' + m + 'm' : '');
    }
    var h = Math.floor((s % 86400) / 3600);
    return Math.floor(s / 86400) + 'd' + (h ? ' ' + h + 'h' : '');
  }

  // "just now", "4m ago": in minutes, since the cards tick every second only for their timers.
  function relative(time, now) {
    var s = Math.max(0, now - time);
    if (s < 60) return 'just now';
    if (s < 3600) return Math.floor(s / 60) + 'm ago';
    if (s < 86400) return Math.floor(s / 3600) + 'h ago';
    return Math.floor(s / 86400) + 'd ago';
  }

  // "2:03", "1:02:03": a stopwatch, as the state's timer counts.
  function timer(seconds) {
    var s = Math.max(0, Math.floor(seconds));
    var h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), rest = s % 60;
    var tail = (rest < 10 ? '0' : '') + rest;
    return h ? h + ':' + (m < 10 ? '0' : '') + m + ':' + tail : m + ':' + tail;
  }

  // ["turn 4m", "session 1h 12m"]: how long the turn under way, or the last one, and the session
  // have run.
  function clockParts(agent, now) {
    var card = agent.card;
    if (!card || !card.reportsSteps) return [];
    var parts = [];
    if (card.turnStartedAt != null) {
      if (card.turnUnderway) parts.push('turn ' + span(now - card.turnStartedAt));
      else if (card.turnEndedAt != null && card.turnEndedAt >= card.turnStartedAt) {
        parts.push('last turn ' + span(card.turnEndedAt - card.turnStartedAt));
      }
    }
    if (card.sessionStartedAt != null) {
      parts.push('session ' + span((agent.state === 'ended' ? agent.since : now) - card.sessionStartedAt));
    }
    return parts;
  }

  // The turn's tool calls along its time, up to now while it runs (TurnTimeline), or null when
  // there's nothing to draw. Marks' start and length are shares of the turn, 0 to 1.
  function timeline(agent, now) {
    var card = agent.card;
    if (!card || !card.reportsSteps) return null;
    var calls = card.calls || [];
    // With no turn start known, the strip starts at the first step it has.
    var shown = card.turnStartedAt != null ? card.turnUnderway || calls.length > 0 : calls.length > 0;
    if (!shown) return null;
    var end = card.turnUnderway ? now : agent.since;
    var total = card.turnUnderway ? card.callsThisTurn : null;
    var missed = Math.max(0, (total != null ? total : calls.length) - calls.length);
    var first = calls.length ? calls[0].startedAt : null;
    // With calls missing, the record starts at the first one it kept.
    var start = missed > 0 ? first : card.turnStartedAt != null ? card.turnStartedAt : first;
    if (start == null) start = end;
    var length = Math.max(end - start, 1);
    function share(time) { return Math.min(1, Math.max(0, (time - start) / length)); }
    var counts = {};
    var open = false;
    var last = null;
    var marks = calls.map(function (call) {
      var category = toolCategory(call.toolName);
      counts[category] = (counts[category] || 0) + 1;
      var running = call.finishedAt == null;
      if (running) open = true;
      else if (last == null || call.finishedAt > last) last = call.finishedAt;
      var from = share(call.startedAt);
      return {
        category: category, start: from, length: Math.max(0, share(running ? end : call.finishedAt) - from),
        running: running && call.id !== card.waitingCallID, waiting: running && call.id === card.waitingCallID,
        failed: !!call.failed
      };
    });
    return {
      marks: marks, duration: length, missedCalls: missed, counts: counts,
      quietFor: open ? null : Math.max(0, end - (last != null ? last : start))
    };
  }

  // "12 steps over 4m: 6 edits, 3 commands, 3 reads. Quiet for 1m."
  function timelineText(line) {
    var steps = line.marks.length;
    var text = line.missedCalls > 0
      ? 'The last ' + steps + ' of ' + (steps + line.missedCalls) + ' steps, over ' + span(line.duration)
      : (steps === 1 ? '1 step' : steps + ' steps') + ' over ' + span(line.duration);
    var kinds = describeCounts(line.counts);
    if (kinds) text += ': ' + kinds;
    text += '.';
    if (line.quietFor != null && line.quietFor >= 60) text += ' Quiet for ' + span(line.quietFor) + '.';
    return text;
  }

  // "quiet 4m": how long a working agent has gone without a tool call, once that is a while.
  function quietText(agent, line) {
    if (agent.state !== 'working' || !line || line.quietFor == null || line.quietFor < QUIET_AFTER) return null;
    return 'quiet ' + span(line.quietFor);
  }

  // Questions to read while you answer them in the agent's own dialog on the Mac.
  function questionsToRead(agent) {
    var questions = agent.card && agent.card.questions;
    if (agent.state !== 'needsYou' || agent.permissionRequest || !questions || !questions.length) return null;
    return questions;
  }

  // The status line. With details on, the step list names the running tool, so it need not.
  function statusText(agent, detailed) {
    var card = agent.card;
    if (detailed && agent.state === 'working' && card && card.reportsSteps && card.calls && card.calls.length) return 'working';
    var questions = questionsToRead(agent);
    if (questions) return questions.length === 1 ? 'has a question for you' : 'has ' + questions.length + ' questions for you';
    return agent.status;
  }

  // "4 steps", beside the timer while the agent works.
  function stepsText(agent, detailed) {
    var count = agent.card && agent.card.callsThisTurn;
    if (!detailed || agent.state !== 'working' || !count) return null;
    return stepCount(count);
  }

  function stepCount(count) {
    return count === 1 ? '1 step' : count + ' steps';
  }

  // "26 tool calls this turn", for a compact card.
  function callsText(agent) {
    var card = agent.card;
    if (!card || !card.reportsSteps || !card.callsThisTurn) return null;
    return card.callsThisTurn === 1 ? '1 tool call this turn' : card.callsThisTurn + ' tool calls this turn';
  }

  // The last tool call, for an agent between turns, when the status line doesn't name it.
  function lastCallText(agent, now) {
    var call = agent.card && agent.card.lastCall;
    if (agent.state === 'working' || agent.state === 'needsYou' || !call) return null;
    return 'last: ' + call.toolName + (call.summary ? ' ' + call.summary : '') + ', ' +
      relative(call.finishedAt != null ? call.finishedAt : call.startedAt, now);
  }

  // "9 changed · 4 to review", for the worktree.
  function changesText(changes) {
    if (!changes.files) return 'clean';
    return changes.toReview < changes.files
      ? changes.files + ' changed \u00B7 ' + changes.toReview + ' to review'
      : changes.files + ' changed';
  }

  // A diffstat bar's five blocks (DiffBlocks): as many lit as the change is large, on a log scale,
  // green for the share added and red for the share removed.
  function diffBlocks(additions, deletions) {
    additions = Math.max(0, additions);
    deletions = Math.max(0, deletions);
    var total = additions + deletions;
    if (!total) return { added: 0, removed: 0 };
    var lit = Math.min(5, Math.max(1, Math.ceil(Math.log10(total + 1) / 3 * 5)));
    var added = Math.round(lit * additions / total);
    return { added: added, removed: lit - added };
  }

  function fileName(path) {
    var parts = path.split('/');
    return parts[parts.length - 1] || path;
  }

  // "12 s", "1 min 5 s": a countdown, as the iPhone's says it.
  function countdown(seconds) {
    if (seconds < 60) return seconds + ' s';
    var minutes = Math.floor(seconds / 60), rest = seconds % 60;
    return rest ? minutes + ' min ' + rest + ' s' : minutes + ' min';
  }

  // "Allowing in 12 s unless you answer": what Mimamori does by itself, and when.
  function autoAnswerText(plan, now) {
    var verb = plan.allow ? 'Allowing' : 'Denying';
    var left = Math.max(0, Math.ceil(plan.at - now));
    return left > 0 ? verb + ' in ' + countdown(left) + ' unless you answer' : verb + ' now\u2026';
  }

  // The list of actions, from a tap on a card (AgentActionsView).

  // "app \u203A main": where the agent works, as the list's title.
  function actionsTitle(agent) {
    return agent ? (agent.repository || '') + ' \u203A ' + (agent.worktree || '') : 'Actions';
  }

  // A turn's heading: "This turn" for the newest while its agent works or waits on you, "Earlier"
  // for the rest, "Before" for steps from before the first turn Mimamori saw start.
  function turnLabel(turn, index, agent) {
    if (index === 0 && agent && (agent.state === 'working' || agent.state === 'needsYou')) return 'This turn';
    return turn.startedAt == null ? 'Before' : 'Earlier';
  }

  // "12s", "failed after 3s", "needs you" or "running 40s": how a step ended, or that it hasn't.
  function actionState(call, waitingCallID, now) {
    if (call.finishedAt != null) {
      var took = span(call.finishedAt - call.startedAt);
      return call.failed ? { text: 'failed after ' + took, tone: 'failed' } : { text: took, tone: 'done' };
    }
    if (call.id === waitingCallID) return { text: 'needs you', tone: 'waiting' };
    return { text: 'running ' + span(now - call.startedAt), tone: 'running' };
  }

  // The subagent that took a step, "Explore", or null for the agent itself.
  function subagentOf(call, titles) {
    if (!call.agentID) return null;
    return (titles && titles[call.agentID]) || 'Subagent';
  }

  // Answering from a paired browser

  // The answer to a question from the options chosen and your own words, as the iPhone gives it:
  // the chosen labels in the options' order, then your own, joined with ", ". Null with nothing
  // chosen or written, or with two answers to a question that takes one.
  function questionAnswer(question, chosen, other) {
    var typed = (other || '').trim();
    var parts = (question.options || []).map(function (option) { return option.label; })
      .filter(function (label) { return chosen.indexOf(label) >= 0; });
    if (typed) parts.push(typed);
    if (!parts.length || (!question.multiSelect && parts.length > 1)) return null;
    return parts.join(', ');
  }

  // Each question's text and its answer, from what was chosen and written for each in turn; null
  // until every question has one.
  function questionAnswers(questions, chosen, others) {
    var answers = {};
    for (var i = 0; i < questions.length; i++) {
      var answer = questionAnswer(questions[i], chosen[i] || [], others[i] || '');
      if (answer == null) return null;
      answers[questions[i].question] = answer;
    }
    return answers;
  }

  // A pairing from Mimamori's link, whole or only its fragment: its id, and its secret in URL-safe
  // Base64. Null for anything else.
  function pairingFrom(text) {
    var match = /(?:^|#)pair=([A-Za-z0-9_-]{16,64})\.([A-Za-z0-9_-]{43})$/.exec((text || '').trim());
    return match ? { id: match[1], secret: match[2] } : null;
  }

  // Names what the HMAC is for, as the Mac checks it (StatusBoardAnswer.label).
  var ANSWER_LABEL = 'mimamori-browser-answer-v1\n';

  // What an answer says, as JSON text: the Mac checks the HMAC over this very text.
  function answerMessage(pairing, nonce, request, allow, answers) {
    var message = { pairing: pairing, nonce: nonce, request: request, allow: allow };
    if (answers) message.answers = answers;
    return JSON.stringify(message);
  }

  var BASE64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';

  // Bytes in URL-safe Base64 without padding, as the Mac writes them. By hand: JavaScriptCore,
  // where the tests run, has no btoa.
  function toBase64URL(bytes) {
    var text = '';
    for (var i = 0; i < bytes.length; i += 3) {
      var n = (bytes[i] << 16) | ((bytes[i + 1] || 0) << 8) | (bytes[i + 2] || 0);
      var count = Math.min(3, bytes.length - i) + 1;
      for (var j = 0; j < count; j++) text += BASE64.charAt((n >> (18 - 6 * j)) & 63);
    }
    return text;
  }

  // The bytes of URL-safe Base64, or null for text that isn't.
  function fromBase64URL(text) {
    if (!/^[A-Za-z0-9_-]*$/.test(text) || text.length % 4 === 1) return null;
    var bytes = new Uint8Array(Math.floor(text.length * 3 / 4));
    var bits = 0;
    var value = 0;
    var at = 0;
    for (var i = 0; i < text.length; i++) {
      value = (value << 6) | BASE64.indexOf(text.charAt(i));
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        bytes[at++] = (value >> bits) & 255;
      }
    }
    return bytes;
  }

  // Why the Mac turned a post down, in its own words when it gave them.
  function answerTrouble(status, result) {
    if (result && result.reason) return result.reason;
    if (status === 404) return 'This Mimamori can\u2019t take answers from a browser. Update it, then try again.';
    return 'The Mac didn\u2019t take that answer (' + status + '). Try again.';
  }

  return {
    ORDER: ORDER, LABELS: LABELS, GROUPS: GROUPS, VERBS: VERBS,
    capitalized: capitalized, duration: duration, stateOf: stateOf, repoColor: repoColor, counts: counts,
    summaryText: summaryText, othersText: othersText, title: title, doubt: doubt,
    defaultView: defaultView, groupOf: groupOf, groups: groups, toolCategory: toolCategory,
    describeCounts: describeCounts, span: span, relative: relative, timer: timer, clockParts: clockParts,
    timeline: timeline, timelineText: timelineText, quietText: quietText, questionsToRead: questionsToRead,
    statusText: statusText, stepsText: stepsText, callsText: callsText, lastCallText: lastCallText,
    changesText: changesText, diffBlocks: diffBlocks, fileName: fileName, countdown: countdown,
    autoAnswerText: autoAnswerText, stepCount: stepCount, actionsTitle: actionsTitle, turnLabel: turnLabel,
    actionState: actionState, subagentOf: subagentOf, questionAnswer: questionAnswer, questionAnswers: questionAnswers,
    pairingFrom: pairingFrom, ANSWER_LABEL: ANSWER_LABEL, answerMessage: answerMessage, toBase64URL: toBase64URL,
    fromBase64URL: fromBase64URL, answerTrouble: answerTrouble
  };
})();
