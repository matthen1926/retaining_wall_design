// Small Web Audio piano-like synth (no samples needed).
export class Synth {
  constructor() {
    this.ctx = null;
    this.voices = new Map();
    this.volume = 0.5;
  }

  ensure() {
    if (!this.ctx) {
      this.ctx = new (window.AudioContext || window.webkitAudioContext)();
      this.master = this.ctx.createGain();
      this.master.gain.value = this.volume;
      const comp = this.ctx.createDynamicsCompressor();
      this.master.connect(comp).connect(this.ctx.destination);
    }
    if (this.ctx.state === "suspended") this.ctx.resume();
    return this.ctx;
  }

  setVolume(v) {
    this.volume = v;
    if (this.master) this.master.gain.value = v;
  }

  noteOn(pitch, velocity = 90, when = 0) {
    const ctx = this.ensure();
    const t = Math.max(ctx.currentTime, when || ctx.currentTime);
    const f = 440 * 2 ** ((pitch - 69) / 12);
    const amp = (velocity / 127) * 0.35;
    const gain = ctx.createGain();
    gain.gain.setValueAtTime(0, t);
    gain.gain.linearRampToValueAtTime(amp, t + 0.005);
    // piano-ish decay: faster for high notes
    const decay = 2.5 - (pitch - 21) / 60;
    gain.gain.setTargetAtTime(amp * 0.25, t + 0.01, Math.max(0.3, decay * 0.35));

    const filter = ctx.createBiquadFilter();
    filter.type = "lowpass";
    filter.frequency.setValueAtTime(Math.min(16000, f * 8), t);
    filter.frequency.setTargetAtTime(f * 2.5, t, 0.4);

    const oscs = [
      [1, "triangle", 1],
      [2, "sine", 0.35],
      [3, "sine", 0.12],
    ].map(([mult, type, g]) => {
      const o = ctx.createOscillator();
      o.type = type;
      o.frequency.value = f * mult;
      o.detune.value = (Math.random() - 0.5) * 4;
      const og = ctx.createGain();
      og.gain.value = g;
      o.connect(og).connect(filter);
      o.start(t);
      return o;
    });
    filter.connect(gain).connect(this.master);

    this.noteOff(pitch, t);
    this.voices.set(pitch, { gain, oscs });
  }

  noteOff(pitch, when = 0) {
    const v = this.voices.get(pitch);
    if (!v || !this.ctx) return;
    const t = Math.max(this.ctx.currentTime, when || this.ctx.currentTime);
    v.gain.gain.cancelScheduledValues(t);
    v.gain.gain.setTargetAtTime(0, t, 0.08);
    for (const o of v.oscs) o.stop(t + 0.6);
    this.voices.delete(pitch);
  }

  allOff() {
    for (const p of [...this.voices.keys()]) this.noteOff(p);
  }
}
