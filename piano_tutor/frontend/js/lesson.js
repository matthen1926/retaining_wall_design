// Turns a list of notes into "steps" (notes that start together = one chord)
// and tracks which keys the learner must press next ("wait mode").

export const RIGHT = "R";
export const LEFT = "L";

const NAMES = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"];
export const noteName = (p) => NAMES[p % 12] + (Math.floor(p / 12) - 1);
export const isBlack = (p) => [1, 3, 6, 8, 10].includes(p % 12);

/**
 * Assign each note to a hand.
 * - If the song has 2+ tracks with notes: first such track = right hand, second = left.
 * - Otherwise split at middle C (MIDI 60).
 */
export function assignHands(notes) {
  const tracks = [...new Set(notes.map((n) => n.track))].sort((a, b) => a - b);
  if (tracks.length >= 2) {
    // The track with the higher average pitch is the right hand.
    const avg = (t) => {
      const ps = notes.filter((n) => n.track === t).map((n) => n.pitch);
      return ps.reduce((a, b) => a + b, 0) / ps.length;
    };
    const sorted = [...tracks].sort((a, b) => avg(b) - avg(a));
    const right = sorted[0];
    for (const n of notes) n.hand = n.track === right ? RIGHT : LEFT;
  } else {
    for (const n of notes) n.hand = n.pitch >= 60 ? RIGHT : LEFT;
  }
  return notes;
}

/** Group notes whose onsets are within `tol` seconds into one step. */
export function buildSteps(notes, hands = "both", tol = 0.04) {
  const use = notes.filter((n) => hands === "both" || n.hand === hands);
  const steps = [];
  for (const n of use) {
    const last = steps[steps.length - 1];
    if (last && n.start - last.time <= tol) {
      if (!last.notes.some((x) => x.pitch === n.pitch)) last.notes.push(n);
    } else {
      steps.push({ time: n.start, notes: [n] });
    }
  }
  for (const s of steps) {
    s.pitches = new Set(s.notes.map((n) => n.pitch));
    s.end = Math.max(...s.notes.map((n) => n.end));
  }
  return steps;
}

/**
 * Wait-mode lesson: the learner presses keys, the lesson only moves on when
 * every key of the current step has been pressed.
 */
export class Lesson extends EventTarget {
  constructor(steps) {
    super();
    this.steps = steps;
    this.reset();
  }

  reset(from = 0) {
    this.index = from;
    this.hit = new Set();
    this.correct = 0;
    this.wrong = 0;
    this.startedAt = null;
    this.finished = this.steps.length === 0;
  }

  get current() { return this.steps[this.index] || null; }
  get next() { return this.steps[this.index + 1] || null; }

  /** Keys still missing in the current step. */
  get remaining() {
    const c = this.current;
    if (!c) return [];
    return [...c.pitches].filter((p) => !this.hit.has(p));
  }

  /**
   * Feed a note-on from any input. Returns "correct" | "wrong" | "ignored".
   * @param {boolean} countWrong  false for noisy inputs (microphone)
   */
  press(pitch, countWrong = true) {
    const c = this.current;
    if (!c || this.finished) return "ignored";
    if (this.startedAt === null) this.startedAt = performance.now();
    if (c.pitches.has(pitch)) {
      if (!this.hit.has(pitch)) {
        this.hit.add(pitch);
        this.correct++;
      }
      if (this.hit.size === c.pitches.size) this.advance();
      else this.dispatchEvent(new Event("change"));
      return "correct";
    }
    if (countWrong) {
      this.wrong++;
      this.dispatchEvent(new CustomEvent("wrong", { detail: pitch }));
      return "wrong";
    }
    return "ignored";
  }

  advance() {
    this.index++;
    this.hit = new Set();
    if (this.index >= this.steps.length) {
      this.finished = true;
      this.dispatchEvent(new Event("finished"));
    }
    this.dispatchEvent(new Event("change"));
  }

  back() {
    if (this.index > 0) {
      this.index--;
      this.finished = false;
      this.hit = new Set();
      this.dispatchEvent(new Event("change"));
    }
  }

  get accuracy() {
    const t = this.correct + this.wrong;
    return t ? Math.round((100 * this.correct) / t) : 100;
  }
}
