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

  return {
    ORDER: ORDER, LABELS: LABELS,
    capitalized: capitalized, duration: duration, stateOf: stateOf, repoColor: repoColor, counts: counts,
    summaryText: summaryText, othersText: othersText, title: title, doubt: doubt
  };
})();
