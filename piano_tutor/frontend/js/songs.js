// Built-in practice songs (public-domain melodies).
const NAMES = { C: 0, D: 2, E: 4, F: 5, G: 7, A: 9, B: 11 };
const pitchOf = (s) => {
  const m = /^([A-G])(#|b)?(-?\d)$/.exec(s);
  return 12 * (Number(m[3]) + 1) + NAMES[m[1]] + (m[2] === "#" ? 1 : m[2] === "b" ? -1 : 0);
};

// parts: { R: "E4:1 E4:1 ...", L: "C3:4 ..." }  token = note(s joined by +):beats, "r:1" = rest
function song(title, bpm, parts) {
  const spb = 60 / bpm;
  const notes = [];
  Object.entries(parts).forEach(([hand, text], track) => {
    let beat = 0;
    for (const tok of text.trim().split(/\s+/)) {
      const [ns, d] = tok.split(":");
      const dur = Number(d);
      if (ns !== "r") {
        for (const n of ns.split("+")) {
          notes.push({
            pitch: pitchOf(n),
            start: beat * spb,
            end: (beat + dur * 0.95) * spb,
            velocity: 80,
            track,
            channel: track,
            hand,
          });
        }
      }
      beat += dur;
    }
  });
  notes.sort((a, b) => a.start - b.start || a.pitch - b.pitch);
  return { title, notes, bpm };
}

export const SONGS = [
  song("小星星 Twinkle Twinkle (右手)", 90, {
    R: `C4:1 C4:1 G4:1 G4:1 A4:1 A4:1 G4:2 F4:1 F4:1 E4:1 E4:1 D4:1 D4:1 C4:2
        G4:1 G4:1 F4:1 F4:1 E4:1 E4:1 D4:2 G4:1 G4:1 F4:1 F4:1 E4:1 E4:1 D4:2
        C4:1 C4:1 G4:1 G4:1 A4:1 A4:1 G4:2 F4:1 F4:1 E4:1 E4:1 D4:1 D4:1 C4:2`,
  }),
  song("歡樂頌 Ode to Joy (雙手)", 100, {
    R: `E4:1 E4:1 F4:1 G4:1 G4:1 F4:1 E4:1 D4:1 C4:1 C4:1 D4:1 E4:1 E4:1.5 D4:0.5 D4:2
        E4:1 E4:1 F4:1 G4:1 G4:1 F4:1 E4:1 D4:1 C4:1 C4:1 D4:1 E4:1 D4:1.5 C4:0.5 C4:2`,
    L: `C3:4 G2:4 C3:4 G2:4 C3:4 G2:4 C3:4 G2:2 C3:2`,
  }),
  song("C 大調音階 + 和弦練習", 80, {
    R: `C4:1 D4:1 E4:1 F4:1 G4:1 A4:1 B4:1 C5:1 C5:1 B4:1 A4:1 G4:1 F4:1 E4:1 D4:1 C4:1
        C4+E4+G4:2 F4+A4+C5:2 G4+B4+D5:2 C4+E4+G4:2`,
    L: `r:16 C3:2 F2:2 G2:2 C3:2`,
  }),
];
