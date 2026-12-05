(() => {
  /* ---------------- Live release data ---------------- */
  const REPO = "ahmadghaisanfad2/alir";
  const API = `https://api.github.com/repos/${REPO}/releases?per_page=8`;
  const CACHE = "alir-releases-v1";
  const $ = (s) => document.querySelectorAll(s);

  const esc = (s) => s.replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]));
  const inline = (s) => esc(s)
    .replace(/`([^`]+)`/g, "<code>$1</code>")
    .replace(/\*\*([^*]+)\*\*/g, "<strong>$1</strong>")
    .replace(/\[([^\]]+)\]\((https?:\/\/[^)\s]+)\)/g, '<a href="$2">$1</a>');

  // Release bodies are "## Alir x.y.z", the CHANGELOG section, then shared
  // install notes starting at "### Install". Render only the changelog part.
  function renderNotes(body) {
    let text = (body || "").replace(/\r/g, "");
    const cut = text.search(/^### Install/m);
    if (cut >= 0) text = text.slice(0, cut);
    text = text.replace(/^## .*\n/, "");
    const out = [];
    let list = null, item = null;
    // The old app name stays out of the public page.
    const flushItem = () => { if (item !== null) { if (!/Typester/i.test(item)) list.push(item); item = null; } };
    const flushList = () => { flushItem(); if (list) { if (list.length) out.push("<ul>" + list.map((l) => `<li>${inline(l)}</li>`).join("") + "</ul>"); list = null; } };
    for (const raw of text.split("\n")) {
      const line = raw.trimEnd();
      if (/^#{3,4} /.test(line)) { flushList(); out.push(`<h4>${inline(line.replace(/^#+ /, ""))}</h4>`); }
      else if (/^[-*] /.test(line)) { if (!list) list = []; flushItem(); item = line.slice(2); }
      else if (/^\s+\S/.test(line) && item !== null) { item += " " + line.trim(); }
      else if (line.trim() === "") { flushItem(); }
      else { flushList(); out.push(`<p>${inline(line)}</p>`); }
    }
    flushList();
    return out.join("");
  }

  const fmtDate = (iso) => new Date(iso).toLocaleDateString("en-GB", { day: "numeric", month: "short", year: "numeric" });
  function ago(iso) {
    const days = Math.floor((Date.now() - new Date(iso)) / 864e5);
    if (days <= 0) return "today";
    if (days === 1) return "yesterday";
    if (days < 30) return `${days} days ago`;
    return null;
  }
  const chev = '<svg class="chev" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round"><path d="m6 9 6 6 6-6"/></svg>';

  function apply(releases, fresh) {
    const list = releases.filter((r) => !r.draft && !r.prerelease && /^Alir\b/.test(r.name || ""));
    if (!list.length) return;
    const latest = list[0];
    const version = latest.tag_name.replace(/^v/, "");
    const dmg = (latest.assets || []).find((a) => /\.dmg$/i.test(a.name));

    $("[data-version]").forEach((el) => (el.textContent = version));
    $("[data-version-v]").forEach((el) => (el.textContent = "v" + version));
    if (dmg) {
      $("[data-dl]").forEach((el) => (el.href = dmg.browser_download_url));
      $("[data-size]").forEach((el) => (el.textContent = (dmg.size / 1048576).toFixed(1) + " MB"));
      $("[data-dmg]").forEach((el) => (el.textContent = dmg.name));
    }
    const when = ago(latest.published_at);
    $("[data-when]").forEach((el) => (el.textContent = when ? ` · ${when}` : ""));

    document.getElementById("releases").innerHTML = list.slice(0, 4).map((r, i) => `
      <details class="rel">
        <summary><h3>${esc(r.name)}</h3>${i === 0 ? '<span class="latest">Latest</span>' : ""}<time datetime="${r.published_at}">${fmtDate(r.published_at)}</time>${chev}</summary>
        <div class="body">${renderNotes(r.body)}</div>
      </details>`).join("");

    const live = document.getElementById("live");
    live.classList.toggle("off", !fresh);
    document.getElementById("liveText").textContent = fresh
      ? `Live from GitHub Releases · checked ${new Date().toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" })}`
      : "From GitHub Releases";
  }

  try { const c = JSON.parse(localStorage.getItem(CACHE)); if (c) apply(c, false); } catch (_) {}

  let etag = null, lastFetch = 0;
  async function refresh() {
    lastFetch = Date.now();
    try {
      const res = await fetch(API, { headers: Object.assign({ Accept: "application/vnd.github+json" }, etag ? { "If-None-Match": etag } : {}) });
      if (res.status === 304) { document.getElementById("liveText").textContent = `Live from GitHub Releases · checked ${new Date().toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" })}`; return; }
      if (!res.ok) throw new Error(res.status);
      etag = res.headers.get("ETag");
      const data = await res.json();
      try { localStorage.setItem(CACHE, JSON.stringify(data.map(({ name, tag_name, published_at, body, draft, prerelease, assets }) => ({ name, tag_name, published_at, body, draft, prerelease, assets: (assets || []).map(({ name, size, browser_download_url }) => ({ name, size, browser_download_url })) })))); } catch (_) {}
      apply(data, true);
    } catch (_) {
      document.getElementById("live").classList.add("off");
    }
  }
  refresh();
  // Pick up a release published while the page is open.
  setInterval(() => { if (!document.hidden) refresh(); }, 5 * 60 * 1000);
  document.addEventListener("visibilitychange", () => { if (!document.hidden && Date.now() - lastFetch > 60 * 1000) refresh(); });

  /* ---------------- Live star count ---------------- */
  fetch(`https://api.github.com/repos/${REPO}`, { headers: { Accept: "application/vnd.github+json" } })
    .then((r) => (r.ok ? r.json() : null))
    .then((repo) => {
      if (!repo || typeof repo.stargazers_count !== "number") return;
      const n = repo.stargazers_count;
      const text = n >= 1000 ? (n / 1000).toFixed(n >= 10000 ? 0 : 1) + "k" : String(n);
      $("[data-stars]").forEach((el) => { el.querySelector("b").textContent = text; el.hidden = false; });
    })
    .catch(() => {});

  /* ---------------- Light & dark showcase ---------------- */
  (() => {
    const box = document.getElementById("showcase");
    const slabel = document.getElementById("slabel");
    const cap = makeCaption(slabel);
    const LINES = [
      "Rapat dipindah ke hari Kamis jam sepuluh pagi.",
      "Can you send me the deck before our call tomorrow?",
      "Let's ship the onboarding update this week and test it with five people.",
    ];
    let line = 0, auto = true, running = false, t = null;
    const setTheme = (th) => {
      box.dataset.theme = th;
      box.querySelectorAll(".seg button").forEach((b) => b.setAttribute("aria-selected", String(b.dataset.t === th)));
    };
    box.querySelectorAll(".seg button").forEach((b) => b.addEventListener("click", () => { auto = false; setTheme(b.dataset.t); }));
    const wait = (ms) => new Promise((r) => (t = setTimeout(r, ms)));
    async function play() {
      if (running) return; running = true;
      while (running) {
        const words = LINES[line].split(" ");
        cap.start(); slabel.classList.remove("out");
        for (const w of words) { if (!running) return; cap.add(w); await wait(240 + Math.random() * 130); }
        cap.finish();
        await wait(1500);
        slabel.classList.add("out");
        await wait(450);
        line = (line + 1) % LINES.length;
        if (auto) setTheme(box.dataset.theme === "light" ? "dark" : "light");
      }
    }
    new IntersectionObserver(([e]) => {
      if (e.isIntersecting) play(); else { running = false; clearTimeout(t); }
    }, { threshold: 0.3 }).observe(box);
  })();

  /* ---------------- Copy button ---------------- */
  document.getElementById("copy").addEventListener("click", async (e) => {
    try { await navigator.clipboard.writeText(document.getElementById("xattr").textContent); e.target.textContent = "Copied"; }
    catch (_) { e.target.textContent = "Select & copy"; }
    setTimeout(() => (e.target.textContent = "Copy"), 1600);
  });

  /* ---------------- Smooth live caption ---------------- */
  // Words fade in; when the line overflows, the whole track glides left
  // (like the app's HUD) instead of words popping out.
  function makeCaption(label) {
    let track = null;
    return {
      start() {
        label.classList.remove("fade");
        label.innerHTML = '<span class="track"></span>';
        track = label.firstChild;
      },
      add(word) {
        const w = document.createElement("span");
        w.className = "w"; w.textContent = word;
        track.appendChild(w);
        const kids = track.children;
        if (kids.length > 2) kids[kids.length - 3].classList.add("done");
        const over = track.scrollWidth - label.clientWidth;
        track.style.transform = over > 0 ? `translateX(${-over}px)` : "";
        label.classList.toggle("fade", over > 0);
      },
      finish() { if (track) [...track.children].forEach((c) => c.classList.add("done")); },
    };
  }

  /* ---------------- Hold-to-talk demo ---------------- */
  const PHRASES = [
    "Ship the release candidate tomorrow.",
    "Halo, rapat kita mundur ke jam tiga ya.",
    "Call the bakery about the cake for Saturday.",
    "Reply to Dina: sounds good, see you at nine.",
  ];
  const TAP = 250; // ms, same tap threshold as the app (PressToSpeakReleasePolicy)
  const pill = document.getElementById("pill");
  const label = document.getElementById("label");
  const out = document.getElementById("out");
  const toast = document.getElementById("toast");
  let phrase = 0, held = false, start = 0, timer = null, shown = [];

  const heroCap = makeCaption(label);
  const hint = (t) => { label.classList.remove("fade"); label.innerHTML = `<span class="hint">${t}</span>`; };
  const idle = () => hint("Hold to talk");

  function down() {
    if (held) return;
    held = true; start = performance.now(); shown = [];
    pill.classList.add("on");
    hint("Listening…");
    const words = PHRASES[phrase].split(" ");
    let i = 0;
    const step = () => {
      if (!held || i >= words.length) return;
      if (i === 0) heroCap.start();
      heroCap.add(words[i]); shown.push(words[i]);
      i++;
      timer = setTimeout(step, 230 + Math.random() * 120);
    };
    timer = setTimeout(step, 380);
  }

  function up() {
    if (!held) return;
    held = false; clearTimeout(timer);
    pill.classList.remove("on");
    const dur = performance.now() - start;
    if (dur < TAP || !shown.length) {
      idle();
      toast.textContent = dur < TAP ? "Tap ignored, nothing typed" : "Nothing heard, nothing typed";
      toast.classList.add("show"); setTimeout(() => toast.classList.remove("show"), 1500);
      return;
    }
    let text = shown.join(" ");
    if (!/[.!?]$/.test(text)) text += "…";
    const caret = out.querySelector(".caret");
    const span = document.createElement("span");
    span.className = "new"; span.textContent = (out.textContent.trim() ? " " : "") + text;
    out.insertBefore(span, caret);
    // keep the note short
    while (out.children.length > 4) out.removeChild(out.firstChild);
    phrase = (phrase + 1) % PHRASES.length;
    hint("Pasted ✓");
    setTimeout(() => { if (!held) idle(); }, 1100);
  }

  pill.addEventListener("pointerdown", (e) => { e.preventDefault(); pill.setPointerCapture?.(e.pointerId); down(); });
  pill.addEventListener("pointerup", up);
  pill.addEventListener("pointercancel", up);
  pill.addEventListener("contextmenu", (e) => e.preventDefault());
  pill.addEventListener("keydown", (e) => { if ((e.key === "Enter") && !e.repeat) { e.preventDefault(); down(); } });
  pill.addEventListener("keyup", (e) => { if (e.key === "Enter") up(); });
  const typing = (el) => el && (el.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(el.tagName));
  // Space drives the demo only while it's on screen; elsewhere it scrolls as usual.
  // Every keydown (including auto-repeat while held) is swallowed, or the page scrolls.
  let stageVisible = true;
  new IntersectionObserver(([e]) => { stageVisible = e.isIntersecting; if (!stageVisible) up(); }, { threshold: 0.25 })
    .observe(document.querySelector(".stage"));
  window.addEventListener("keydown", (e) => {
    if (e.code !== "Space" || typing(e.target) || !stageVisible) return;
    e.preventDefault();
    if (!e.repeat) down();
  });
  window.addEventListener("keyup", (e) => { if (e.code === "Space" && held) { e.preventDefault(); up(); } });
  window.addEventListener("blur", up);
})();
