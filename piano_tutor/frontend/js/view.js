// Canvas renderer: falling notes ("piano roll") above an interactive keyboard.
import { isBlack, noteName, RIGHT } from "./lesson.js";

const COLORS = {
  [RIGHT]: { fill: "#4f8cff", glow: "#9cc0ff", key: "#4f8cff" },
  L: { fill: "#2fbf71", glow: "#8be6b4", key: "#2fbf71" },
};

export class PianoView {
  constructor(canvas) {
    this.canvas = canvas;
    this.ctx = canvas.getContext("2d");
    this.low = 48;
    this.high = 83;
    this.pxPerSec = 160;
    this.viewTime = 0;
    this.notes = [];
    this.current = null; // current step
    this.hit = new Set();
    this.nextStep = null;
    this.pressed = new Map(); // pitch -> "correct" | "wrong" | "neutral"
    this.showNames = true;
    this.dimHand = null; // hand not being practised (drawn faded)
    this.onKey = null; // (pitch, isOn) for mouse / touch
    this.layoutKeys();
    new ResizeObserver(() => this.resize()).observe(canvas);
    this.bindPointer();
  }

  setRange(low, high) {
    // extend to whole octaves C..B and at least two octaves
    low = Math.min(low, 60) - (Math.min(low, 60) % 12);
    high = Math.max(high, low + 23);
    high = high + (11 - (high % 12));
    this.low = Math.max(21, low);
    this.high = Math.min(108, high);
    this.layoutKeys();
  }

  resize() {
    const dpr = window.devicePixelRatio || 1;
    const r = this.canvas.getBoundingClientRect();
    this.canvas.width = Math.round(r.width * dpr);
    this.canvas.height = Math.round(r.height * dpr);
    this.ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    this.w = r.width;
    this.h = r.height;
    this.layoutKeys();
  }

  layoutKeys() {
    if (!this.w) return;
    const whites = [];
    for (let p = this.low; p <= this.high; p++) if (!isBlack(p)) whites.push(p);
    const ww = this.w / whites.length;
    this.keyH = Math.min(170, Math.max(90, this.h * 0.24));
    this.hitY = this.h - this.keyH;
    this.keys = new Map();
    whites.forEach((p, i) => this.keys.set(p, { x: i * ww, w: ww, black: false }));
    const bw = ww * 0.6;
    for (let p = this.low; p <= this.high; p++) {
      if (!isBlack(p)) continue;
      const left = this.keys.get(p - 1);
      if (left) this.keys.set(p, { x: left.x + ww - bw / 2, w: bw, black: true });
    }
  }

  keyAt(x, y) {
    if (y < this.hitY) return null;
    const blackH = this.keyH * 0.62;
    if (y - this.hitY < blackH) {
      for (const [p, k] of this.keys) if (k.black && x >= k.x && x <= k.x + k.w) return p;
    }
    for (const [p, k] of this.keys) if (!k.black && x >= k.x && x <= k.x + k.w) return p;
    return null;
  }

  bindPointer() {
    const active = new Map();
    const pos = (e) => {
      const r = this.canvas.getBoundingClientRect();
      return [e.clientX - r.left, e.clientY - r.top];
    };
    this.canvas.addEventListener("pointerdown", (e) => {
      const p = this.keyAt(...pos(e));
      if (p == null) return;
      this.canvas.setPointerCapture(e.pointerId);
      active.set(e.pointerId, p);
      this.onKey?.(p, true);
    });
    const up = (e) => {
      const p = active.get(e.pointerId);
      if (p == null) return;
      active.delete(e.pointerId);
      this.onKey?.(p, false);
    };
    this.canvas.addEventListener("pointerup", up);
    this.canvas.addEventListener("pointercancel", up);
  }

  draw() {
    const { ctx, w, h } = this;
    if (!w) return;
    ctx.clearRect(0, 0, w, h);

    // background lanes
    ctx.fillStyle = "#14161c";
    ctx.fillRect(0, 0, w, this.hitY);
    for (let p = this.low; p <= this.high; p++) {
      const k = this.keys.get(p);
      if (!k) continue;
      if (p % 12 === 0) {
        ctx.fillStyle = "#262a35";
        ctx.fillRect(k.x, 0, 1, this.hitY);
      } else if (k.black) {
        ctx.fillStyle = "#181b22";
        ctx.fillRect(k.x, 0, k.w, this.hitY);
      }
    }

    // falling notes
    const curPitches = this.current?.pitches;
    const curTime = this.current?.time;
    for (const n of this.notes) {
      const k = this.keys.get(n.pitch);
      if (!k) continue;
      const yBottom = this.hitY - (n.start - this.viewTime) * this.pxPerSec;
      const yTop = this.hitY - (n.end - this.viewTime) * this.pxPerSec;
      if (yBottom < -10 || yTop > this.hitY) continue;
      const c = COLORS[n.hand] || COLORS[RIGHT];
      const isCur = curPitches && Math.abs(n.start - curTime) < 0.045 && curPitches.has(n.pitch);
      const done = isCur && this.hit.has(n.pitch);
      ctx.globalAlpha = n.start < (curTime ?? -1) - 0.045 ? 0.25 : n.hand === this.dimHand ? 0.3 : 1;
      if (isCur && !done) {
        ctx.shadowColor = c.glow;
        ctx.shadowBlur = 18;
      }
      ctx.fillStyle = done ? "#8a8f9c" : c.fill;
      const pad = k.black ? 1 : 2;
      roundRect(ctx, k.x + pad, Math.max(yTop, -10), k.w - 2 * pad, Math.min(yBottom, this.hitY) - Math.max(yTop, -10), 5);
      ctx.fill();
      ctx.shadowBlur = 0;
      if (this.showNames && yBottom - yTop > 16 && yBottom > 14) {
        ctx.fillStyle = "rgba(255,255,255,.9)";
        ctx.font = `600 ${Math.min(12, k.w * 0.45)}px system-ui`;
        ctx.textAlign = "center";
        ctx.fillText(noteName(n.pitch).replace(/\d/, ""), k.x + k.w / 2, Math.min(yBottom, this.hitY) - 5);
      }
      ctx.globalAlpha = 1;
    }

    // hit line
    ctx.fillStyle = "#ff5d7a";
    ctx.fillRect(0, this.hitY - 3, w, 3);

    this.drawKeyboard();
  }

  keyColor(p) {
    const st = this.pressed.get(p);
    if (st === "wrong") return "#ff4d5e";
    if (st === "correct") return "#ffd34d";
    const cur = this.current;
    if (cur && cur.pitches.has(p) && !this.hit.has(p)) {
      const n = cur.notes.find((x) => x.pitch === p);
      return (COLORS[n.hand] || COLORS[RIGHT]).key;
    }
    if (st === "neutral") return "#b9a7ff";
    return null;
  }

  drawKeyboard() {
    const { ctx } = this;
    const y = this.hitY;
    const nextPitches = this.nextStep?.pitches;
    for (const black of [false, true]) {
      for (const [p, k] of this.keys) {
        if (k.black !== black) continue;
        const kh = black ? this.keyH * 0.62 : this.keyH;
        const col = this.keyColor(p);
        ctx.fillStyle = col || (black ? "#1d1f24" : "#f4f4f2");
        ctx.strokeStyle = "#222";
        ctx.lineWidth = 1;
        roundRect(ctx, k.x + 0.5, y, k.w - 1, kh, [0, 0, 4, 4]);
        ctx.fill();
        ctx.stroke();

        // dot on keys that are needed in the following step
        if (nextPitches?.has(p) && !col) {
          ctx.fillStyle = black ? "#9cc0ff" : "#4f8cff";
          ctx.globalAlpha = 0.55;
          ctx.beginPath();
          ctx.arc(k.x + k.w / 2, y + kh - (black ? 12 : 30), Math.min(5, k.w / 4), 0, Math.PI * 2);
          ctx.fill();
          ctx.globalAlpha = 1;
        }

        const label = (col && this.showNames) || p % 12 === 0;
        if (label) {
          ctx.fillStyle = col ? (black ? "#fff" : "#111") : "#999";
          ctx.font = `${col ? 700 : 400} ${Math.min(12, k.w * 0.42)}px system-ui`;
          ctx.textAlign = "center";
          ctx.fillText(noteName(p), k.x + k.w / 2, y + kh - 8);
        }
      }
    }
  }
}

function roundRect(ctx, x, y, w, h, r) {
  if (h <= 0 || w <= 0) { ctx.beginPath(); return; }
  ctx.beginPath();
  ctx.roundRect(x, y, w, h, r);
}
