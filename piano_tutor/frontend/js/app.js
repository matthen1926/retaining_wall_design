import { parseMidi, buildMidi } from "./midi-file.js";
import { assignHands, buildSteps, Lesson, noteName, RIGHT, LEFT } from "./lesson.js";
import { PianoView } from "./view.js";
import { Synth } from "./synth.js";
import { connectMidi, connectComputerKeyboard } from "./inputs.js";
import { MicDetector } from "./mic.js";
import { SONGS } from "./songs.js";

const $ = (id) => document.getElementById(id);
const synth = new Synth();
const view = new PianoView($("roll"));

const state = {
  song: null, // {title, notes, midiBytes}
  lesson: null,
  mode: "practice",
  hands: "both",
  tempo: 1,
  octave: 4,
  mic: null,
  play: null, // listen-mode playback state
};

// ------------------------------------------------------------------ songs ---
function loadSong(song) {
  stopPlayback();
  synth.allOff();
  state.song = song;
  const ps = song.notes.map((n) => n.pitch);
  view.setRange(Math.min(...ps), Math.max(...ps));
  view.notes = song.notes;
  $("title").textContent = song.title;
  $("download").disabled = false;
  hideOverlay();
  startLesson();
}

function startLesson(from = 0) {
  if (!state.song) return;
  const steps = buildSteps(state.song.notes, state.hands);
  const lesson = new Lesson(steps);
  lesson.reset(from);
  lesson.addEventListener("change", onLessonChange);
  lesson.addEventListener("finished", onFinished);
  lesson.addEventListener("wrong", () => flashWrong());
  state.lesson = lesson;
  view.dimHand = state.hands === "both" ? null : state.hands === RIGHT ? LEFT : RIGHT;
  view.viewTime = (steps[0]?.time ?? 0) - 0.3;
  onLessonChange();
}

let prevIndex = 0;
function onLessonChange() {
  const l = state.lesson;
  if (!l) return;
  // accompany the other hand when practising one hand only
  if (l.index > prevIndex && state.hands !== "both") playOtherHand(l.steps[prevIndex], l.current);
  prevIndex = l.index;

  view.current = l.current;
  view.nextStep = l.next;
  if (state.mic) state.mic.expected = new Set(l.current?.pitches || []);
  view.hit = l.hit;
  $("progress").textContent = `${Math.min(l.index, l.steps.length)} / ${l.steps.length}`;
  $("accuracy").textContent = l.accuracy + "%";
  $("bar").style.width = (100 * l.index) / Math.max(1, l.steps.length) + "%";
  $("nextKeys").textContent = describe(l);
}

function describe(l) {
  const c = l.current;
  if (!c) return l.finished ? "完成 🎉" : "—";
  const parts = [];
  for (const hand of [RIGHT, LEFT]) {
    const ps = c.notes.filter((n) => n.hand === hand).map((n) => n.pitch).sort((a, b) => a - b);
    if (!ps.length) continue;
    const txt = ps.map((p) => (l.hit.has(p) ? `✓${noteName(p)}` : noteName(p))).join(" + ");
    parts.push((hand === RIGHT ? "右手 " : "左手 ") + txt);
  }
  return parts.join("   ·   ");
}

function playOtherHand(fromStep, toStep) {
  if (!fromStep) return;
  const other = state.hands === RIGHT ? LEFT : RIGHT;
  const t0 = fromStep.time;
  const t1 = toStep ? toStep.time : Infinity;
  const ctx = synth.ensure();
  for (const n of state.song.notes) {
    if (n.hand !== other || n.start < t0 - 0.04 || n.start >= t1 - 0.04) continue;
    const when = ctx.currentTime + Math.max(0, n.start - t0) / state.tempo;
    synth.noteOn(n.pitch, 60, when);
    synth.noteOff(n.pitch, when + Math.min(n.end - n.start, t1 - n.start) / state.tempo);
  }
}

function onFinished() {
  const l = state.lesson;
  const secs = l.startedAt ? Math.round((performance.now() - l.startedAt) / 1000) : 0;
  const stars = l.accuracy >= 95 ? "★★★" : l.accuracy >= 80 ? "★★☆" : "★☆☆";
  showOverlay(
    `<div class="big">完成! ${stars}</div>
     <div>準確度 ${l.accuracy}% · 錯音 ${l.wrong} 次 · 用時 ${Math.floor(secs / 60)}:${String(secs % 60).padStart(2, "0")}</div>
     <button class="btn primary" id="again">再彈一次</button>`
  );
  $("again").onclick = () => { hideOverlay(); startLesson(); };
}

// ------------------------------------------------------------ note input ---
const pressTimers = new Map();
function onNote(pitch, on, source, velocity = 90) {
  const audible = $("sound").checked && (source !== "midi" || $("midiSound").checked) && source !== "mic";
  if (!on) {
    if (audible) synth.noteOff(pitch);
    if (source !== "mic") view.pressed.delete(pitch);
    return;
  }
  if (audible) synth.noteOn(pitch, velocity);

  let result = "neutral";
  if (state.mode === "practice" && state.lesson) {
    result = state.lesson.press(pitch, source !== "mic");
    if (result === "ignored") result = "neutral";
  }
  view.pressed.set(pitch, result);
  if (source === "mic") {
    clearTimeout(pressTimers.get(pitch));
    pressTimers.set(pitch, setTimeout(() => view.pressed.delete(pitch), 350));
  }
}

let wrongTimer;
function flashWrong() {
  $("roll").style.outline = "3px solid #ff4d5e";
  clearTimeout(wrongTimer);
  wrongTimer = setTimeout(() => ($("roll").style.outline = ""), 180);
}

view.onKey = (p, on) => onNote(p, on, "screen");
connectComputerKeyboard(
  onNote,
  () => state.octave,
  (o) => {
    state.octave = Math.max(1, Math.min(7, o));
    $("octave").textContent = "C" + state.octave;
  }
);
connectMidi(onNote, (s) => ($("midiStatus").textContent = "MIDI: " + s));

$("mic").onclick = async () => {
  if (state.mic) {
    state.mic.stop();
    state.mic = null;
    $("mic").classList.remove("on");
    $("mic").textContent = "🎤 用咪聽真鋼琴";
    return;
  }
  try {
    state.mic = new MicDetector(onNote, { low: view.low - 12, high: view.high + 12 });
    state.mic.expected = new Set(state.lesson?.current?.pitches || []);
    state.mic.sensitivity = Number($("micSens").value);
    await state.mic.start();
    $("mic").classList.add("on");
    $("mic").textContent = "🎤 收聽中 (撳一下停止)";
  } catch (err) {
    state.mic = null;
    alert("無法使用咪高峰: " + err.message);
  }
};
$("micSens").oninput = (e) => state.mic && (state.mic.sensitivity = Number(e.target.value));

// --------------------------------------------------------- listen mode ---
function startPlayback() {
  if (!state.song) return;
  stopPlayback();
  const l = state.lesson;
  const from = l?.current ? l.current.time : 0;
  const notes = state.song.notes; // listen mode always plays both hands
  view.current = null; // no "wait" highlight while listening
  view.nextStep = null;
  state.play = { from: from - 0.5, t0: performance.now(), idx: notes.findIndex((n) => n.start >= from - 0.01), notes };
  if (state.play.idx < 0) state.play.idx = notes.length;
}

function stopPlayback() {
  if (!state.play) return;
  state.play = null;
  synth.allOff();
  view.pressed.clear();
  onLessonChange();
}

function playbackTick() {
  const p = state.play;
  if (!p) return;
  const t = p.from + ((performance.now() - p.t0) / 1000) * state.tempo;
  view.viewTime = t;
  while (p.idx < p.notes.length && p.notes[p.idx].start <= t) {
    const n = p.notes[p.idx++];
    synth.noteOn(n.pitch, n.velocity || 80);
    view.pressed.set(n.pitch, "neutral");
    setTimeout(() => {
      synth.noteOff(n.pitch);
      view.pressed.delete(n.pitch);
    }, ((n.end - n.start) / state.tempo) * 1000);
  }
  if (p.idx >= p.notes.length && t > state.song.notes.at(-1).end + 1) {
    stopPlayback();
    setMode("practice");
  }
}

function setMode(mode) {
  state.mode = mode;
  document.querySelectorAll("#mode button").forEach((b) => b.classList.toggle("on", b.dataset.mode === mode));
  if (mode === "listen") startPlayback();
  else stopPlayback();
}

// -------------------------------------------------------- file loading ---
async function loadFile(file) {
  const ext = file.name.split(".").pop().toLowerCase();
  const title = file.name.replace(/\.[^.]+$/, "");
  try {
    let bytes;
    if (ext === "mid" || ext === "midi") {
      bytes = new Uint8Array(await file.arrayBuffer());
    } else {
      showOverlay(`<div class="spinner"></div><div>正在辨識琴譜「${escapeHtml(file.name)}」…\nPDF / 圖片辨識可能需要一至數分鐘</div>`);
      const fd = new FormData();
      fd.append("file", file);
      const res = await fetch("/api/convert", { method: "POST", body: fd });
      if (!res.ok) {
        let msg = res.statusText;
        try { msg = (await res.json()).detail || msg; } catch { /* not json */ }
        throw new Error(msg);
      }
      bytes = new Uint8Array(await res.arrayBuffer());
    }
    const midi = parseMidi(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength));
    if (!midi.notes.length) throw new Error("檔案入面搵唔到任何音符。");
    assignHands(midi.notes);
    sel.value = "";
    loadSong({ title, notes: midi.notes, midiBytes: bytes });
  } catch (err) {
    showOverlay(`<div class="big">⚠️</div><div class="err">${escapeHtml(err.message)}</div><button class="btn" id="closeErr">關閉</button>`);
    $("closeErr").onclick = hideOverlay;
  }
}

function showOverlay(html) { $("overlay").innerHTML = html; $("overlay").classList.remove("hidden"); }
function hideOverlay() { $("overlay").classList.add("hidden"); }
function escapeHtml(s) { return String(s).replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`); }

// ------------------------------------------------------------- controls ---
$("file").onchange = (e) => { const f = e.target.files[0]; if (f) loadFile(f); e.target.value = ""; };
const sel = $("songs");
sel.innerHTML = `<option value="">— 內置練習曲 —</option>` + SONGS.map((s, i) => `<option value="${i}">${s.title}</option>`).join("");
sel.onchange = () => { if (sel.value !== "") loadSong(structuredClone(SONGS[Number(sel.value)])); };

$("download").onclick = () => {
  const s = state.song;
  if (!s) return;
  const bytes = s.midiBytes || buildMidi(s.notes, s.bpm || 120);
  const a = document.createElement("a");
  a.href = URL.createObjectURL(new Blob([bytes], { type: "audio/midi" }));
  a.download = s.title.replace(/[\\/:*?"<>|]/g, "_") + ".mid";
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 1000);
};

document.querySelectorAll("#mode button").forEach((b) => (b.onclick = () => setMode(b.dataset.mode)));
$("hands").onchange = (e) => { state.hands = e.target.value; setMode("practice"); startLesson(); };
$("restart").onclick = () => { hideOverlay(); setMode("practice"); startLesson(); };
$("back").onclick = () => state.lesson?.back();
$("hint").onclick = () => {
  const c = state.lesson?.current;
  if (!c) return;
  for (const p of c.pitches) { synth.noteOn(p, 80); setTimeout(() => synth.noteOff(p), 600); }
};
$("names").onchange = (e) => (view.showNames = e.target.checked);
$("tempo").oninput = (e) => {
  const prev = state.tempo;
  state.tempo = Number(e.target.value);
  $("tempoVal").textContent = Math.round(state.tempo * 100) + "%";
  if (state.play) { // keep position when tempo changes mid-playback
    const now = performance.now();
    state.play.from += ((now - state.play.t0) / 1000) * prev;
    state.play.t0 = now;
  }
};
$("zoom").oninput = (e) => (view.pxPerSec = Number(e.target.value));

// ----------------------------------------------------------- main loop ---
let last = performance.now();
function frame(now) {
  const dt = (now - last) / 1000;
  last = now;
  if (state.play) playbackTick();
  else if (state.lesson) {
    const c = state.lesson.current;
    const target = c ? c.time : (state.song?.notes.at(-1)?.end ?? 0);
    view.viewTime += (target - view.viewTime) * Math.min(1, dt * 8);
  }
  view.draw();
  requestAnimationFrame(frame);
}
requestAnimationFrame(frame);

sel.value = "0";
loadSong(structuredClone(SONGS[0]));
