// Answering from the page, for a browser paired in Mimamori's Settings › Browser: it keeps the
// pairing's secret as a key it can sign with but never read back, and signs each answer with it.
// The browser gives the page Web Crypto only over HTTPS, as through Tailscale, or on the Mac
// itself; anywhere else the page only shows.
// Written for Safari 15: plain ES2017, no modules.
var MimamoriAnswers = (function () {
  'use strict';

  var core = window.MimamoriBoard;
  var TIMEOUT_MS = 8000;
  // Where the pairing is kept: one per origin, so a new board link keeps it.
  var DATABASE = 'mimamori';
  var STORE = 'pairing';
  var ENTRY = 'browser';

  // { id, key }, once read or made.
  var pairing = null;

  // The page can answer here at all: Web Crypto, which needs a secure context.
  function possible() {
    return !!(window.isSecureContext && window.crypto && window.crypto.subtle);
  }

  function paired() {
    return pairing != null;
  }

  function database() {
    return new Promise(function (resolve, reject) {
      if (!window.indexedDB) { reject(new Error('No IndexedDB')); return; }
      var opening = window.indexedDB.open(DATABASE, 1);
      opening.onupgradeneeded = function () { opening.result.createObjectStore(STORE); };
      opening.onsuccess = function () { resolve(opening.result); };
      opening.onerror = function () { reject(opening.error); };
    });
  }

  function stored(mode, use) {
    return database().then(function (db) {
      return new Promise(function (resolve, reject) {
        var request = use(db.transaction(STORE, mode).objectStore(STORE));
        request.onsuccess = function () { resolve(request.result); };
        request.onerror = function () { reject(request.error); };
      });
    });
  }

  // Takes a pairing from Mimamori's link, whole or its fragment. A private window, or a browser
  // that keeps nothing, holds it until the page closes.
  function pair(text) {
    var found = core.pairingFrom(text);
    var secret = found && core.fromBase64URL(found.secret);
    if (!found || !secret || !possible()) return Promise.resolve(false);
    return window.crypto.subtle.importKey('raw', secret, { name: 'HMAC', hash: 'SHA-256' }, false, ['sign'])
      .then(function (key) {
        pairing = { id: found.id, key: key };
        return stored('readwrite', function (store) { return store.put(pairing, ENTRY); })
          .catch(function () {})
          .then(function () { return true; });
      })
      .catch(function () { return false; });
  }

  // Reads the pairing kept, then takes one from the address, which it clears at once so the
  // secret stays in no history or bookmark. `changed` hears when the page can answer.
  function start(changed) {
    var hash = window.location.hash;
    var fromLink = /^#pair=/.test(hash);
    if (fromLink && window.history.replaceState) {
      window.history.replaceState(window.history.state, '', window.location.pathname + window.location.search);
    }
    if (!possible()) return;
    stored('readonly', function (store) { return store.get(ENTRY); })
      .then(function (kept) {
        if (kept && kept.id && kept.key && !pairing) pairing = kept;
      })
      .catch(function () {})
      .then(function () { return fromLink ? pair(hash) : false; })
      .then(function () { changed(); });
  }

  // A post to the board as JSON, which another site's page can't send: its result, or a rejection
  // with the reason to show.
  function post(path, body) {
    var controller = window.AbortController ? new AbortController() : null;
    var abort = controller ? setTimeout(function () { controller.abort(); }, TIMEOUT_MS) : null;
    return window.fetch(path, {
      method: 'POST', cache: 'no-store', credentials: 'omit',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body), signal: controller ? controller.signal : undefined
    }).then(function (response) {
      return response.json().catch(function () { return {}; }).then(function (result) {
        if (!response.ok || result.accepted === false) throw { reason: core.answerTrouble(response.status, result) };
        return result;
      });
    }, function () {
      throw { reason: 'The Mac didn\u2019t answer. Check that this device can reach it, then try again.' };
    }).then(function (result) {
      if (abort) clearTimeout(abort);
      return result;
    }, function (trouble) {
      if (abort) clearTimeout(abort);
      throw trouble;
    });
  }

  // Answers the request `request`: Allow or Deny, and the questions' answers by their text. Asks
  // the Mac for a nonce first, which makes the answer good once, within the minute. Rejects with
  // `{ reason }`.
  function send(request, allow, answers) {
    var using = pairing;
    if (!using) {
      return Promise.reject({ reason: 'This browser isn\u2019t paired. Pair it in Mimamori\u2019s Settings \u203A Browser.' });
    }
    return post('challenge', {}).then(function (result) {
      var message = core.answerMessage(using.id, result.nonce, request, allow, answers || null);
      var signed = new TextEncoder().encode(core.ANSWER_LABEL + message);
      return window.crypto.subtle.sign('HMAC', using.key, signed).then(function (mac) {
        return post('answer', { pairing: using.id, message: message, mac: core.toBase64URL(new Uint8Array(mac)) });
      });
    });
  }

  return { possible: possible, paired: paired, start: start, pair: pair, send: send };
})();
