/// The page a browser sees when it opens this device's link (No app needed).
///
/// One self-contained document: the fonts come from the app, everything else
/// is inline. [base] is the link's path (`/<code>`), [name] this device's
/// name, already safe for HTML.
String webPage({required String base, required String name}) =>
    _page.replaceAll('{{BASE}}', base).replaceAll('{{NAME}}', name);

/// Escapes text for HTML.
String htmlEscape(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');

const _page = r'''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="robots" content="noindex">
<title>{{NAME}} on Hyperlane</title>
<style>
@font-face { font-family: "Instrument Sans"; src: url("{{BASE}}/font/400") format("truetype"); font-weight: 400; }
@font-face { font-family: "Instrument Sans"; src: url("{{BASE}}/font/600") format("truetype"); font-weight: 600; }
@font-face { font-family: "Instrument Sans"; src: url("{{BASE}}/font/700") format("truetype"); font-weight: 700; }
:root {
  --base: #F2F1EC; --text: #101010; --muted: #6B6A66; --line: #D9D7CF; --rule: #101010;
  --accent: #2433FF; --on-accent: #F2F1EC; --raised: #E6E4DC; --error: #C4321F;
  color-scheme: light;
}
@media (prefers-color-scheme: dark) {
  :root {
    --base: #0E0E10; --text: #F2F1EC; --muted: #8E8D94; --line: #26262B; --rule: #F2F1EC;
    --accent: #5B66FF; --on-accent: #F2F1EC; --raised: #1A1A1F; --error: #FF6B57;
    color-scheme: dark;
  }
}
* { box-sizing: border-box; }
html, body { margin: 0; background: var(--base); color: var(--text); }
body {
  font-family: "Instrument Sans", system-ui, -apple-system, "Segoe UI", Roboto, sans-serif;
  font-size: 16px; line-height: 1.4; -webkit-text-size-adjust: 100%;
  padding: max(20px, env(safe-area-inset-top)) max(20px, env(safe-area-inset-right))
    max(32px, env(safe-area-inset-bottom)) max(20px, env(safe-area-inset-left));
}
.wrap { max-width: 880px; margin: 0 auto; }
.mono { font-family: ui-monospace, "SF Mono", Menlo, Consolas, monospace; }
header { display: flex; align-items: baseline; justify-content: space-between; gap: 16px; flex-wrap: wrap; }
.mark { font-weight: 700; font-size: 20px; letter-spacing: -0.4px; }
.who { color: var(--muted); font-size: 14px; }
.who b { color: var(--text); font-weight: 600; }
h1 { font-weight: 700; font-size: clamp(36px, 9vw, 64px); line-height: 1; letter-spacing: -0.03em; margin: 28px 0 10px; }
.caption { color: var(--muted); font-size: 15px; margin: 0 0 18px; }
.rule { height: 1px; background: var(--rule); margin: 0; border: 0; }
section { margin-top: 44px; }
.label { color: var(--muted); font-size: 14px; margin: 0 0 10px; }
h2 { font-weight: 700; font-size: clamp(28px, 6vw, 40px); line-height: 1.05; letter-spacing: -0.02em; margin: 0 0 14px; }
.row { display: grid; grid-template-columns: 36px 1fr auto; align-items: baseline; gap: 12px;
  padding: 14px 0; border-bottom: 1px solid var(--line); color: inherit; text-decoration: none; }
.row:hover { background: var(--raised); }
.row .n { color: var(--muted); font-size: 13px; }
.row .name { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-size: 17px; }
.row .size { color: var(--muted); font-size: 13px; }
.row .go { color: var(--accent); font-weight: 600; font-size: 14px; grid-column: 2 / 4; }
@media (min-width: 640px) {
  .row { grid-template-columns: 44px 1fr 110px 90px; }
  .row .go { grid-column: auto; text-align: right; }
}
.empty { color: var(--muted); padding: 18px 0; border-bottom: 1px solid var(--line); }
.btn { display: flex; align-items: center; justify-content: space-between; gap: 16px; width: 100%;
  min-height: 64px; padding: 0 20px; border: 0; border-radius: 0; cursor: pointer;
  background: var(--accent); color: var(--on-accent); font: inherit; font-size: 20px; font-weight: 700;
  letter-spacing: -0.02em; text-decoration: none; margin-top: 18px; }
.btn:hover, .btn:focus-visible { background: var(--text); color: var(--base); outline: none; }
.btn small { font-size: 14px; font-weight: 600; opacity: 0.85; letter-spacing: 0; }
.link { background: none; border: 0; padding: 12px 0; color: var(--accent); font: inherit; font-weight: 600;
  text-decoration: underline; cursor: pointer; }
a:focus-visible, button:focus-visible, label:focus-visible { outline: 2px solid var(--accent); outline-offset: 3px; }
.drop { margin-top: 12px; padding: 22px 0; color: var(--muted); border-top: 1px solid var(--line);
  border-bottom: 1px solid var(--line); text-align: center; display: none; }
@media (hover: hover) and (pointer: fine) { .drop { display: block; } }
body.dragging .drop { background: var(--accent); color: var(--on-accent); border-color: var(--accent); }
.status { margin-top: 18px; }
.big { font-weight: 700; font-size: clamp(56px, 16vw, 112px); line-height: 0.9; letter-spacing: -0.04em; color: var(--accent); }
.bar { height: 6px; background: var(--line); margin: 16px 0 10px; position: relative; overflow: hidden; }
.bar i { position: absolute; inset: 0 auto 0 0; width: 0; background: var(--accent); transition: width 0.2s linear; }
.lanes { height: 6px; margin: 16px 0 10px; background:
  repeating-linear-gradient(90deg, var(--accent) 0 22px, transparent 22px 40px); background-size: 40px 2px;
  background-repeat: repeat-x; background-position: 0 0; animation: run 1.2s linear infinite; }
.lanes::after { content: ""; display: block; height: 2px; margin-top: 4px; background:
  repeating-linear-gradient(90deg, var(--accent) 0 22px, transparent 22px 40px); background-size: 40px 2px;
  animation: run 0.9s linear infinite; }
@keyframes run { to { background-position: 40px 0; } }
@media (prefers-reduced-motion: reduce) { .lanes, .lanes::after { animation: none; } .bar i { transition: none; } }
.muted { color: var(--muted); }
.error { color: var(--error); }
footer { margin-top: 56px; padding-top: 18px; border-top: 1px solid var(--rule); color: var(--muted); font-size: 14px; }
footer a { color: var(--accent); font-weight: 600; }
.closed h1 { color: var(--muted); }
input[type=file] { position: absolute; width: 1px; height: 1px; opacity: 0; pointer-events: none; }
</style>
</head>
<body>
<div class="wrap" id="app">
  <header>
    <span class="mark">hyperlane</span>
    <span class="who">Connected to <b>{{NAME}}</b></span>
  </header>
  <h1>{{NAME}}</h1>
  <p class="caption" id="caption">Take what is in its hand, or pass it files. No app needed.</p>
  <hr class="rule">

  <section id="take">
    <p class="label">In its hand</p>
    <h2 id="take-title">Take from {{NAME}}</h2>
    <div id="hand"><div class="empty">Looking…</div></div>
    <a class="btn" id="all" href="#" hidden>Download all <small id="all-size"></small></a>
  </section>

  <section id="give">
    <p class="label">From this device</p>
    <h2>Pass to {{NAME}}</h2>
    <label class="btn" id="pick" for="files" tabindex="0" role="button">Choose files <small>to pass</small></label>
    <input type="file" id="files" multiple>
    <div class="drop" id="drop">or drop files anywhere on this page</div>
    <div class="status" id="status" hidden></div>
  </section>

  <footer>
    This page works without the app, over plain HTTP on this network. The app is faster, uses several
    connections at once, and picks up where it left off if the Wi-Fi drops.
    <a href="https://github.com/marso16/hyperlane/releases/latest" rel="noopener">Get the app</a>
  </footer>
</div>
<script>
(() => {
  const base = "{{BASE}}";
  const $ = (id) => document.getElementById(id);
  const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
  const size = (b) => {
    if (b < 1000) return b + " B";
    const u = ["KB", "MB", "GB", "TB"]; let v = b / 1000, i = 0;
    while (v >= 1000 && i < u.length - 1) { v /= 1000; i++; }
    return (v >= 100 ? v.toFixed(0) : v.toFixed(1)) + " " + u[i];
  };
  const files = (n) => n === 1 ? "1 file" : n + " files";
  let name = document.querySelector(".who b").textContent;
  let handKey = "";
  let busy = false;

  function closed() {
    document.body.classList.add("closed");
    $("app").innerHTML = '<header><span class="mark">hyperlane</span></header><h1>This page is closed</h1>' +
      '<p class="caption">' + esc(name) + ' closed it, or it was opened with an old link. Ask for a new link or code.</p>';
  }

  async function poll() {
    let r;
    try { r = await fetch(base + "/state", { cache: "no-store" }); } catch (e) { return; }
    if (r.status === 404) { closed(); return; }
    if (!r.ok) return;
    const s = await r.json();
    name = s.name;
    $("take").hidden = !s.take;
    $("give").hidden = !s.give;
    if (!s.take && !s.give) $("caption").textContent = name + " turned this page off for now.";
    const key = JSON.stringify(s.hand);
    if (key === handKey) return;
    handKey = key;
    const hand = $("hand");
    if (!s.hand.length) {
      hand.innerHTML = '<div class="empty">Nothing in its hand yet. When ' + esc(name) +
        ' adds files, they show up here by themselves.</div>';
      $("all").hidden = true;
      return;
    }
    hand.innerHTML = s.hand.map((f, i) =>
      '<a class="row" href="' + base + "/file/" + f.id + "/" + encodeURIComponent(f.name.split("/").pop()) + '" download>' +
      '<span class="n mono">' + String(i + 1).padStart(2, "0") + "</span>" +
      '<span class="name">' + esc(f.name) + "</span>" +
      '<span class="size mono">' + size(f.size) + "</span>" +
      '<span class="go">Download</span></a>').join("");
    const all = $("all");
    all.hidden = s.hand.length < 2;
    all.href = base + "/all.zip";
    all.setAttribute("download", "");
    $("all-size").textContent = files(s.hand.length) + ", " + size(s.handBytes) + ", as a zip";
  }

  // ---------------------------------------------------------------- passing

  const status = $("status");
  function show(html) { status.hidden = false; status.innerHTML = html; }

  async function pass(list) {
    if (busy || !list.length) return;
    busy = true;
    $("pick").setAttribute("aria-disabled", "true");
    const total = list.reduce((s, f) => s + f.size, 0);
    let offer;
    try {
      const r = await fetch(base + "/offer", {
        method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ files: list.map((f) => ({ name: f.webkitRelativePath || f.name, size: f.size })) }),
      });
      if (!r.ok) throw new Error(r.status === 403 ? name + " turned passing off." : "Could not reach " + name + ".");
      offer = (await r.json()).id;
    } catch (e) { return finish('<p class="error">' + esc(e.message) + "</p>"); }

    let stop = false;
    const stopLink = '<button class="link" id="stop">Stop</button>';
    show('<div class="lanes"></div><p><b>Waiting for ' + esc(name) + " to catch it.</b> " +
      files(list.length) + ", " + size(total) + ".</p>" + stopLink);
    const wire = () => { const b = $("stop"); if (b) b.onclick = () => { stop = true; fetch(base + "/offer/" + offer, { method: "DELETE" }); }; };
    wire();

    // Wait for the answer.
    let state = "waiting";
    while (state === "waiting" && !stop) {
      await new Promise((r) => setTimeout(r, 900));
      try {
        const r = await fetch(base + "/offer/" + offer, { cache: "no-store" });
        state = r.ok ? (await r.json()).state : "gone";
      } catch (e) { /* try again */ }
    }
    if (stop) return finish("<p>Stopped. Nothing was passed.</p>");
    if (state === "declined") return finish("<p><b>" + esc(name) + " said not now.</b> Nothing was passed.</p>");
    if (state !== "rolling") return finish("<p>" + esc(name) + " is not catching this any more.</p>");

    // Send the files one after another.
    let done = 0;
    show('<div class="big" id="pct">0%</div><div class="bar"><i id="fill"></i></div>' +
      '<p id="now" class="muted"></p>' + stopLink);
    wire();
    for (let i = 0; i < list.length; i++) {
      if (stop) break;
      const f = list[i];
      $("now").textContent = "Passing " + (f.webkitRelativePath || f.name) + ", " + (list.length - i) + " to go";
      const ok = await new Promise((resolve) => {
        const x = new XMLHttpRequest();
        x.open("PUT", base + "/up/" + offer + "/" + i);
        x.upload.onprogress = (e) => {
          const p = total ? Math.floor(((done + e.loaded) / total) * 100) : 100;
          $("pct").textContent = p + "%";
          $("fill").style.width = p + "%";
        };
        x.onload = () => resolve(x.status === 200);
        x.onerror = x.onabort = () => resolve(false);
        x.send(f);
        const t = setInterval(() => { if (stop) { x.abort(); clearInterval(t); } }, 200);
        x.onloadend = () => clearInterval(t);
      });
      if (!ok) {
        if (stop) return finish("<p>Stopped. What arrived before that is kept on " + esc(name) + ".</p>");
        return finish('<p class="error">The connection to ' + esc(name) + " broke, or it stopped catching.</p>");
      }
      done += f.size;
    }
    finish('<div class="big">Caught</div><p>' + files(list.length) + ", " + size(total) +
      ", passed to " + esc(name) + ".</p>");
  }

  function finish(html) {
    show(html);
    busy = false;
    $("pick").removeAttribute("aria-disabled");
    $("files").value = "";
  }

  $("files").addEventListener("change", (e) => pass(Array.from(e.target.files)));
  $("pick").addEventListener("keydown", (e) => {
    if (e.key === "Enter" || e.key === " ") { e.preventDefault(); $("files").click(); }
  });
  let depth = 0;
  addEventListener("dragenter", (e) => { e.preventDefault(); depth++; if (!$("give").hidden) document.body.classList.add("dragging"); });
  addEventListener("dragleave", () => { if (--depth <= 0) { depth = 0; document.body.classList.remove("dragging"); } });
  addEventListener("dragover", (e) => e.preventDefault());
  addEventListener("drop", (e) => {
    e.preventDefault(); depth = 0; document.body.classList.remove("dragging");
    if ($("give").hidden) return;
    const list = Array.from(e.dataTransfer.files || []).filter((f) => f.size > 0 || f.type);
    pass(list);
  });

  poll();
  setInterval(poll, 2000);
})();
</script>
</body>
</html>
''';
