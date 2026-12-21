/// Files of the local test page served by `SpeedPageServer`. No inline
/// script or style: the Content-Security-Policy only allows files of the
/// same origin. Parameters are passed in `data-` attributes of `<body>`.
library;

import 'package:netconfig/core/speed.dart';

/// The page itself. Only integers from [profile] enter it.
String speedPageHtml(SpeedProfile profile) =>
    '''
<!DOCTYPE html>
<html lang="fr">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="referrer" content="no-referrer">
<title>netconfig — test de débit local</title>
<link rel="stylesheet" href="app.css">
<script src="app.js" defer></script>
</head>
<body data-bytes="${profile.bytes}" data-seconds="${profile.seconds}" data-pings="${profile.pings}">
<main>
<h1>Test de débit local</h1>
<p class="muted">Mesure le lien entre cet appareil et l’ordinateur qui fait
tourner netconfig. Rien n’est envoyé sur Internet. Le résultat est
transmis à netconfig à la fin du test.</p>
<button id="start" type="button">Lancer le test</button>
<p id="status" class="muted">Prêt.</p>
<dl>
<dt>Latence</dt><dd id="ping">—</dd>
<dt>Gigue</dt><dd id="jitter">—</dd>
<dt>Réception</dt><dd id="down">—</dd>
<dt>Envoi</dt><dd id="up">—</dd>
</dl>
</main>
</body>
</html>
''';

const speedPageCss = '''
body { font-family: system-ui, sans-serif; margin: 0; background: #f4f7f7; color: #1b1f1f; }
main { max-width: 32rem; margin: 0 auto; padding: 1.5rem; }
h1 { font-size: 1.4rem; color: #0e7c7b; }
.muted { color: #555; }
button { font-size: 1.1rem; padding: .7rem 1.4rem; border: 0; border-radius: .6rem; background: #0e7c7b; color: #fff; }
button:disabled { opacity: .5; }
dl { display: grid; grid-template-columns: auto 1fr; gap: .5rem 1rem; font-size: 1.1rem; }
dt { color: #555; }
dd { margin: 0; font-weight: 600; }
''';

const speedPageJs = '''
'use strict';
(function () {
  var cfg = document.body.dataset;
  var totalBytes = Number(cfg.bytes);
  var seconds = Number(cfg.seconds);
  var pings = Number(cfg.pings);
  var chunk = 8000000;
  function el(id) { return document.getElementById(id); }
  function now() { return performance.now(); }
  function status(t) { el('status').textContent = t; }
  function rate(kbps) {
    if (kbps == null) return '—';
    if (kbps >= 1000) return (kbps / 1000).toFixed(1).replace('.', ',') + ' Mbit/s';
    return Math.round(kbps) + ' kbit/s';
  }
  function ms(v) { return v == null ? '—' : v.toFixed(1).replace('.', ',') + ' ms'; }
  function kbps(bytes, millis) { return millis > 0 ? Math.round(bytes * 8 / millis) : null; }

  async function latency() {
    var out = [];
    for (var i = 0; i < pings; i++) {
      var t = now();
      try {
        var r = await fetch('ping?n=' + i, { cache: 'no-store' });
        await r.arrayBuffer();
        out.push(r.ok ? now() - t : null);
      } catch (e) { out.push(null); }
    }
    var got = out.filter(function (x) { return x != null; });
    var avg = null, jitter = null;
    if (got.length) avg = got.reduce(function (a, b) { return a + b; }, 0) / got.length;
    if (got.length > 1) {
      var s = 0;
      for (var j = 1; j < got.length; j++) s += Math.abs(got[j] - got[j - 1]);
      jitter = s / (got.length - 1);
    }
    return { ping: avg, jitter: jitter, loss: (out.length - got.length) * 100 / out.length };
  }

  async function down() {
    var t0 = now(), got = 0, deadline = t0 + seconds * 1000;
    while (got < totalBytes && now() < deadline) {
      var n = Math.min(chunk, totalBytes - got);
      var r = await fetch('__down?bytes=' + n, { cache: 'no-store' });
      if (!r.ok) throw new Error('HTTP ' + r.status);
      var reader = r.body.getReader();
      for (;;) {
        var part = await reader.read();
        if (part.done) break;
        got += part.value.length;
        el('down').textContent = rate(kbps(got, now() - t0));
        if (now() > deadline) { await reader.cancel(); break; }
      }
    }
    return kbps(got, now() - t0);
  }

  async function up() {
    var buf = new Uint8Array(Math.min(chunk, totalBytes));
    var t0 = now(), sent = 0, deadline = t0 + seconds * 1000;
    while (sent < totalBytes && now() < deadline) {
      var n = Math.min(buf.length, totalBytes - sent);
      var r = await fetch('__up', { method: 'POST', body: buf.subarray(0, n), cache: 'no-store' });
      if (!r.ok) throw new Error('HTTP ' + r.status);
      sent += n;
      el('up').textContent = rate(kbps(sent, now() - t0));
    }
    return kbps(sent, now() - t0);
  }

  async function run() {
    var button = el('start');
    button.disabled = true;
    var result = { ua: String(navigator.userAgent).slice(0, 300) };
    try {
      status('Mesure de la latence…');
      var l = await latency();
      result.ping = l.ping; result.jitter = l.jitter; result.loss = l.loss;
      el('ping').textContent = ms(l.ping);
      el('jitter').textContent = ms(l.jitter);
      status('Réception…');
      result.down = await down();
      el('down').textContent = rate(result.down);
      status('Envoi…');
      result.up = await up();
      el('up').textContent = rate(result.up);
      var r = await fetch('result', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(result),
        cache: 'no-store'
      });
      status(r.ok ? 'Terminé : résultat transmis à netconfig.' : 'Terminé, mais le résultat a été refusé (' + r.status + ').');
    } catch (e) {
      status('Échec du test : ' + e.message);
    } finally {
      button.disabled = false;
    }
  }

  el('start').addEventListener('click', run);
})();
''';
