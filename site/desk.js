// The mixing desk, the 808 pads and the theme picker. Sounds are fetched only when somebody asks for them.
(() => {
  const $ = (s, e = document) => e.querySelector(s), all = (s, e = document) => [...e.querySelectorAll(s)];
  const names = { kick: "Kick", clap: "Clap", hats: "Hats", stabs: "Piano", chops: "Chops", sub: "Bass" };
  let ctx, out, sources, playing = false, starting = false, began = 0;
  const loop = 30720 * 60 / 130 / 960, lead = 0.1;            // eight bars at 130 BPM, after a little of what comes before them

  function audio() {
    if (!ctx) {
      ctx = new (window.AudioContext || window.webkitAudioContext)();
      out = ctx.createDynamicsCompressor();                   // only catches peaks when everything is pushed up
      out.threshold.value = -3; out.knee.value = 2; out.ratio.value = 16; out.attack.value = 0.002; out.release.value = 0.12;
      out.connect(ctx.destination);
    }
    return ctx;
  }
  async function sound(name) {
    const get = async () => { const r = await fetch(`site/audio/${name}.m4a`); if (!r.ok) throw new Error(name); return r.arrayBuffer(); };
    const data = await get().catch(() => new Promise(go => setTimeout(go, 400)).then(get));      // one dropped connection gets a second try
    return new Promise((yes, no) => audio().decodeAudioData(data, yes, no));
  }

  // The strips
  const strips = all(".strip").map(el => {
    const part = el.dataset.part, name = names[part], start = +el.style.getPropertyValue("--v");
    el.innerHTML = `<div class="slot" role="slider" tabindex="0" aria-orientation="vertical" aria-label="${name} volume" aria-valuemin="0" aria-valuemax="100"><span class="groove"></span><span class="fill"></span><span class="meter"><i></i></span><span class="cap"></span></div>
      <span class="name" aria-hidden="true">${name}</span><div class="ms"><button class="m" type="button" aria-pressed="false" aria-label="Mute ${name}" title="Mute">M</button><button class="s" type="button" aria-pressed="false" aria-label="Solo ${name}" title="Solo">S</button></div>`;
    const s = { el, part, start, value: start, mute: false, solo: false, level: 0, slot: $(".slot", el), light: $(".meter i", el) };
    s.set = v => {
      s.value = Math.min(1, Math.max(0, v)); el.style.setProperty("--v", s.value);
      s.slot.setAttribute("aria-valuenow", Math.round(s.value * 100)); mix();
    };
    let grab = null;
    s.slot.addEventListener("pointerdown", e => {
      if (e.button) return;
      const cap = $(".cap", el), r = cap.getBoundingClientRect(), travel = s.slot.clientHeight - cap.offsetHeight;
      if (e.clientY < r.top || e.clientY > r.bottom) {
        if (e.pointerType === "touch") return;               // a finger beside the cap is scrolling the page
        s.set(1 - (e.clientY - s.slot.getBoundingClientRect().top - r.height / 2) / travel);
      }
      grab = { y: e.clientY, v: s.value, travel }; s.slot.setPointerCapture(e.pointerId); s.slot.classList.add("held");
    });
    s.slot.addEventListener("pointermove", e => { if (grab) s.set(grab.v + (grab.y - e.clientY) / grab.travel); });
    for (const n of ["pointerup", "pointercancel"]) s.slot.addEventListener(n, () => { grab = null; s.slot.classList.remove("held"); });
    s.slot.addEventListener("dblclick", () => s.set(start));
    s.slot.addEventListener("keydown", e => {
      const step = { ArrowUp: .03, ArrowRight: .03, ArrowDown: -.03, ArrowLeft: -.03, PageUp: .15, PageDown: -.15 }[e.key];
      const v = e.key === "Home" ? 0 : e.key === "End" ? 1 : step ? s.value + step : null;
      if (v !== null) { e.preventDefault(); s.set(v); }
    });
    for (const k of ["mute", "solo"]) $(k === "mute" ? ".m" : ".s", el).addEventListener("click", e => { s[k] = !s[k]; e.currentTarget.setAttribute("aria-pressed", s[k]); mix(); });
    return s;
  });
  function mix() {
    const solo = strips.some(s => s.solo);
    for (const s of strips) {
      const on = !s.mute && (!solo || s.solo); s.el.classList.toggle("off", !on);
      // Where a fader starts is how loud that part is in the finished song.
      if (s.gain) s.gain.gain.setTargetAtTime(on ? Math.min((s.value / s.start) ** 2, 2) : 0, ctx.currentTime, 0.015);
    }
  }
  strips.forEach(s => s.set(s.start));

  const play = $(".play"), label = $(".play span"), hint = $(".hint"), where = $(".where"), stop = $(".stop");
  const still = matchMedia("(prefers-reduced-motion: reduce)");
  function show() { play.setAttribute("aria-pressed", playing); label.textContent = playing ? "Stop" : "Play the song"; place(); }
  async function start() {
    if (starting) return; starting = true; label.textContent = "Loading";
    try {
      await audio().resume();
      if (!strips[0].buffer) { const b = await Promise.all(strips.map(s => sound(s.part))); strips.forEach((s, i) => s.buffer = b[i]); }
      began = ctx.currentTime + 0.06;
      for (const s of strips) {
        if (!s.gain) { s.gain = ctx.createGain(); s.gain.gain.value = 0; s.ear = ctx.createAnalyser(); s.ear.fftSize = 1024; s.wave = new Float32Array(1024); s.gain.connect(s.ear); s.ear.connect(out); }
        const n = s.source = ctx.createBufferSource(); n.buffer = s.buffer; n.loop = true; n.loopStart = lead; n.loopEnd = lead + loop; n.connect(s.gain); n.start(began, lead);
      }
      mix(); playing = true; hint.textContent = "Now push a fader. Try S on the piano to hear it alone."; requestAnimationFrame(frame);
    } catch { hint.textContent = "The song didn’t load. Check your connection and press play again."; }
    starting = false; show();
  }
  function halt() { for (const s of strips) { s.source?.stop(); s.level = 0; s.light.style.setProperty("--m", 0); } playing = false; where.textContent = "1.1.1"; show(); }
  play.addEventListener("click", () => playing ? halt() : start());
  stop.addEventListener("click", () => { halt(); play.focus({ preventScroll: true }); });
  function frame() {
    if (!playing) return;
    const t = Math.max(0, ctx.currentTime - began) % loop, n = Math.floor(t * 130 / 60 * 4);
    where.textContent = `${Math.floor(n / 16) + 1}.${Math.floor(n / 4) % 4 + 1}.${n % 4 + 1}`;
    if (!still.matches) for (const s of strips) {
      s.ear.getFloatTimeDomainData(s.wave); let p = 0; for (const x of s.wave) p = Math.max(p, Math.abs(x));
      s.level = Math.max(p > 0.001 ? Math.min(1, 1 + 20 * Math.log10(p) / 42) : 0, s.level - 0.025); s.light.style.setProperty("--m", s.level.toFixed(3));
    }
    requestAnimationFrame(frame);
  }
  // Once the desk is out of sight, the music can still be stopped from the top of the page.
  let away = false; function place() { stop.hidden = !(playing && away); }
  new IntersectionObserver(e => { away = !e[0].isIntersecting; place(); }).observe($(".transport"));

  // The pads: every sound sits in one file, at these seconds and lengths. Listed from the bottom left, like the real thing.
  const hits = [["Boom",.05,1.9],["Rim",2.1,.047],["Snare",2.2973,.276],["Clap",2.7235,.578],["Snappy",3.4516,.434],["Low Tom",4.0353,.693],["Hat",4.8783,.16],["Punch",5.1882,.455],["Tight Hat",5.7936,.082],["Mid Tom",6.0257,.693],["Open Hat",6.869,.653],["Cowbell",7.6722,.632],["High Tom",8.4547,.665],["Cymbal",9.2697,1.9],["Clave",11.3197,.078],["Maracas",11.5477,.073]];
  const codes = ["KeyZ","KeyX","KeyC","KeyV","KeyA","KeyS","KeyD","KeyF","KeyQ","KeyW","KeyE","KeyR","Digit1","Digit2","Digit3","Digit4"], hats = [6, 8, 10];
  const board = $(".pads"), pads = []; let kit, ringing;
  for (const row of [3, 2, 1, 0]) for (let c = 0; c < 4; c++) {
    const i = row * 4 + c, b = pads[i] = document.createElement("button"); b.type = "button"; b.className = "pad"; b.textContent = hits[i][0];
    b.addEventListener("pointerdown", e => { if (!e.button) hit(i); }); b.addEventListener("click", e => { if (!e.detail) hit(i); }); board.append(b);
  }
  async function hit(i) {
    const b = pads[i]; b.classList.add("hit"); clearTimeout(b.wait); b.wait = setTimeout(() => b.classList.remove("hit"), 110);
    try {
      audio().resume(); const buffer = await (kit ??= sound("808")), [, at, long] = hits[i], n = ctx.createBufferSource(), g = ctx.createGain();
      if (hats.includes(i)) { ringing?.gain.setTargetAtTime(0, ctx.currentTime, 0.008); ringing = g; }     // one hat cuts off another
      n.buffer = buffer; g.gain.value = 0.9; n.connect(g); g.connect(out); n.start(0, at, long + 0.03);
    } catch { kit = null; }
  }
  let near = false; new IntersectionObserver(e => { near = e[0].isIntersecting; }, { threshold: 0.4 }).observe(board);
  addEventListener("keydown", e => { const i = codes.indexOf(e.code); if (i >= 0 && near && !e.repeat && !e.metaKey && !e.ctrlKey && !e.altKey) hit(i); });

  // The themes
  const look = $(".look"), tint = $("meta[name=theme-color]");
  all("input[name=look]").forEach(r => r.addEventListener("change", () => {
    document.documentElement.dataset.look = r.value; look.src = `site/images/look-${r.value}.png`;
    tint.content = getComputedStyle(document.documentElement).getPropertyValue("--window").trim();
  }));
  const chosen = $("input[name=look]:checked"); if (chosen && chosen.value !== "dark") chosen.dispatchEvent(new Event("change"));   // kept by the browser after a reload
})();
