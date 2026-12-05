// Input sources: MIDI keyboard (Web MIDI), computer keyboard, on-screen piano.
// Every source calls onNote(pitch, isOn, source).

// --- Web MIDI -------------------------------------------------------------
export async function connectMidi(onNote, onStatus) {
  if (!navigator.requestMIDIAccess) {
    onStatus("此瀏覽器不支援 Web MIDI (請用 Chrome / Edge)");
    return null;
  }
  try {
    const access = await navigator.requestMIDIAccess();
    const bind = () => {
      const names = [];
      for (const input of access.inputs.values()) {
        names.push(input.name);
        input.onmidimessage = (e) => {
          const [st, pitch, vel] = e.data;
          const type = st & 0xf0;
          if (type === 0x90 && vel > 0) onNote(pitch, true, "midi", vel);
          else if (type === 0x80 || (type === 0x90 && vel === 0)) onNote(pitch, false, "midi");
        };
      }
      onStatus(names.length ? "已連接: " + names.join(", ") : "未偵測到 MIDI 鍵盤 (插上後會自動連接)");
    };
    access.onstatechange = bind;
    bind();
    return access;
  } catch (err) {
    onStatus("MIDI 權限被拒絕: " + err.message);
    return null;
  }
}

// --- Computer keyboard ------------------------------------------------------
// Two rows like a piano:  W E   T Y U   O P
//                        A S D F G H J K L ;
const KEYMAP = {
  KeyA: 0, KeyW: 1, KeyS: 2, KeyE: 3, KeyD: 4, KeyF: 5, KeyT: 6, KeyG: 7,
  KeyY: 8, KeyH: 9, KeyU: 10, KeyJ: 11, KeyK: 12, KeyO: 13, KeyL: 14, KeyP: 15,
  Semicolon: 16, Quote: 17,
};

export function connectComputerKeyboard(onNote, getOctave, setOctave) {
  const down = new Map();
  window.addEventListener("keydown", (e) => {
    if (e.target.closest("input, select, textarea") || e.metaKey || e.ctrlKey) return;
    if (e.code === "KeyZ") { setOctave(getOctave() - 1); return; }
    if (e.code === "KeyX") { setOctave(getOctave() + 1); return; }
    const off = KEYMAP[e.code];
    if (off === undefined || e.repeat) return;
    e.preventDefault();
    const pitch = 12 * (getOctave() + 1) + off;
    down.set(e.code, pitch);
    onNote(pitch, true, "keyboard", 90);
  });
  window.addEventListener("keyup", (e) => {
    const pitch = down.get(e.code);
    if (pitch === undefined) return;
    down.delete(e.code);
    onNote(pitch, false, "keyboard");
  });
}
