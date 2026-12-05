// Microphone note detection for an acoustic piano.
//
// Polyphonic transcription is hard, so this keeps things robust:
//  1. Spectrum (FFT 16384) -> list of spectral PEAKS (local maxima, with
//     parabolic interpolation). Window leakage is not a peak, so it is ignored.
//  2. Each key gets a score from the peaks that sit on its harmonics
//     (f0, 2f0, 3f0 ...). A key needs a peak at its own fundamental.
//  3. Keys that are only overtones of a lower detected key are removed.
//     Keys the lesson is waiting for ("expected") are given the benefit of
//     the doubt, so octaves in a chord can still be recognised.
//  4. Attacks are found in the time domain (energy jump). Once the FFT window
//     has moved past the attack, keys that are new (or got louder = re-struck)
//     are sent as note-ons. Analysing only clean windows avoids the false
//     peaks a mid-window attack creates.

const freq = (p) => 440 * 2 ** ((p - 69) / 12);
const CENTS = 2 ** (40 / 1200); // matching tolerance (+-40 cents)

export class MicDetector {
  constructor(onNote, { low = 36, high = 96 } = {}) {
    this.onNote = onNote;
    this.low = Math.max(28, low);
    this.high = Math.min(100, high);
    this.sensitivity = 1; // 0.5 (less) .. 2 (more)
    this.expected = new Set();
    this.active = new Map(); // pitch -> {since, peak, missing, hist:[]}
    this.running = false;
  }

  async start() {
    this.stream = await navigator.mediaDevices.getUserMedia({
      audio: { echoCancellation: false, noiseSuppression: false, autoGainControl: false },
    });
    this.ctx = new (window.AudioContext || window.webkitAudioContext)();
    const src = this.ctx.createMediaStreamSource(this.stream);
    this.analyser = this.ctx.createAnalyser();
    this.analyser.fftSize = 8192;
    this.analyser.smoothingTimeConstant = 0;
    this.analyser.minDecibels = -120;
    src.connect(this.analyser);
    this.db = new Float32Array(this.analyser.frequencyBinCount);
    this.td = new Float32Array(2048);
    this.binHz = this.ctx.sampleRate / this.analyser.fftSize;
    this.noise = 1e-3;
    this.running = true;
    this.timer = setInterval(() => this.tick(), 20);
  }

  stop() {
    this.running = false;
    clearInterval(this.timer);
    this.stream?.getTracks().forEach((t) => t.stop());
    this.ctx?.close();
    for (const p of this.active.keys()) this.onNote(p, false, "mic");
    this.active.clear();
  }

  findPeaks() {
    const db = this.db;
    const lo = Math.floor(25 / this.binHz);
    const hi = Math.min(db.length - 3, Math.floor(6000 / this.binHz));
    let max = -Infinity;
    for (let i = lo; i < hi; i++) if (db[i] > max) max = db[i];
    const floor = Math.max(max - 45, -95);
    const peaks = [];
    for (let i = lo + 2; i < hi; i++) {
      const v = db[i];
      if (v < floor || v <= db[i - 1] || v < db[i + 1] || v <= db[i - 2] || v < db[i + 2]) continue;
      // parabolic interpolation
      const a = db[i - 1], c = db[i + 1];
      const d = (a - c) / (2 * (a - 2 * v + c) || 1);
      peaks.push({ f: (i + d) * this.binHz, db: v - 0.25 * (a - c) * d });
    }
    return { peaks, max };
  }

  peakNear(peaks, f) {
    const tol = Math.max(f * (CENTS - 1), this.binHz * 0.75);
    let best = null;
    for (const p of peaks) {
      if (Math.abs(p.f - f) <= tol && (!best || p.db > best.db)) best = p;
    }
    return best;
  }

  /** Detect keys in the current spectrum -> Map(pitch -> level dB). */
  detect() {
    this.analyser.getFloatFrequencyData(this.db);
    const { peaks, max } = this.findPeaks();
    const found = new Map();
    if (max < -100) return found;
    const rel = 28 * this.sensitivity; // a key must be within `rel` dB of the loudest peak
    const cands = [];
    for (let p = this.low; p <= this.high; p++) {
      const f0 = freq(p);
      const h = [1, 2, 3, 4].map((k) => this.peakNear(peaks, f0 * k));
      // A key needs its own fundamental; otherwise a chord (e.g. C4+G4) would
      // look like the lower note whose harmonics they are (C3).
      if (!h[0]) continue;
      const matched = h.filter(Boolean);
      if (matched.length < (p < 72 ? 2 : 1)) continue;
      const level = Math.max(...matched.map((x) => x.db));
      if (level < max - rel) continue;
      // the fundamental of a real key is not far below its own harmonics
      if (h[0].db < level - (p < 48 ? 30 : 18)) continue;
      cands.push({ p, level, fund: h[0].db });
    }
    for (const c of cands) {
      let overtone = false;
      for (const q of cands) {
        if (q.p >= c.p) break;
        if (!found.has(q.p)) continue;
        if (![12, 19, 24, 28, 31, 34, 36].includes(c.p - q.p)) continue;
        const margin = this.expected.has(c.p) ? -6 : 3; // dB
        if (c.fund < q.fund + margin) { overtone = true; break; }
      }
      // a semitone neighbour of a much stronger candidate is leakage
      const nb = cands.find((q) => Math.abs(q.p - c.p) === 1 && q.fund > c.fund + 6);
      if (!overtone && !nb) found.set(c.p, c.level);
    }
    return found.size > 10 ? new Map() : found; // too many = noise
  }

  tick() {
    if (!this.running) return;
    const now = performance.now();
    // --- onset detection on short-time energy ---
    this.analyser.getFloatTimeDomainData(this.td);
    let e = 0;
    for (let i = this.td.length - 1024; i < this.td.length; i++) e += this.td[i] * this.td[i];
    const rms = Math.sqrt(e / 1024);
    this.noise = rms < this.noise ? rms : this.noise * 1.003;
    this.rmsHist = this.rmsHist || [];
    const recent = this.rmsHist.length ? Math.min(...this.rmsHist) : rms;
    this.rmsHist.push(rms);
    if (this.rmsHist.length > 5) this.rmsHist.shift();
    const loudEnough = rms > Math.max(this.noise * (4 / this.sensitivity), 0.002 / this.sensitivity);
    if (loudEnough && rms > recent * 1.6 && (!this.onset || now - this.onset.t > 60)) {
      // new attack: remember what was sounding before it
      this.onset = { t: now, before: this.lastFound || new Map() };
    }

    // The FFT window must have moved fully past the attack before we trust it.
    const settle = (this.analyser.fftSize / this.ctx.sampleRate) * 1000 + 20;
    if (this.onset && now - this.onset.t < settle) return;

    const found = loudEnough ? this.detect() : new Map();
    if (this.onset) {
      const before = this.onset.before;
      this.onset = null;
      for (const [p, level] of found) {
        const prev = before.get(p);
        const isNew = prev === undefined || level - prev > 3; // new key, or re-struck key
        if (!isNew) continue;
        if (this.active.has(p)) this.onNote(p, false, "mic");
        this.active.set(p, { peak: level, missing: 0 });
        this.onNote(p, true, "mic", 80);
      }
    }
    // --- releases ---
    for (const [p, st] of this.active) {
      const level = found.get(p);
      if (level === undefined) {
        if (++st.missing > 3) this.release(p);
      } else {
        st.missing = 0;
        st.peak = Math.max(st.peak, level);
        if (level < st.peak - 30) this.release(p);
      }
    }
    this.lastFound = found;
  }

  release(p) {
    this.active.delete(p);
    this.onNote(p, false, "mic");
  }
}
