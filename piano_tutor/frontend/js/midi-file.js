// Minimal Standard MIDI File (SMF type 0/1) parser.
// Returns { notes: [{pitch, start, end, velocity, track, channel}], tracks: [{name, noteCount}], duration }
// Times are in seconds (tempo map applied).

export function parseMidi(buffer) {
  const data = new DataView(buffer);
  let pos = 0;

  const str = (n) => {
    let s = "";
    for (let i = 0; i < n; i++) s += String.fromCharCode(data.getUint8(pos + i));
    pos += n;
    return s;
  };
  const u32 = () => { const v = data.getUint32(pos); pos += 4; return v; };
  const u16 = () => { const v = data.getUint16(pos); pos += 2; return v; };

  if (str(4) !== "MThd") throw new Error("不是有效的 MIDI 檔 (缺少 MThd)");
  const hdrLen = u32();
  const format = u16();
  const nTracks = u16();
  const division = u16();
  pos += hdrLen - 6;
  if (division & 0x8000) throw new Error("不支援 SMPTE 時間格式的 MIDI");
  const ppq = division;

  const rawEvents = []; // {tick, track, type, ...}
  const trackInfo = [];

  for (let t = 0; t < nTracks && pos < data.byteLength; t++) {
    const id = str(4);
    const len = u32();
    const end = pos + len;
    if (id !== "MTrk") { pos = end; t--; continue; }
    let tick = 0;
    let status = 0;
    let name = "";
    const readVar = () => {
      let v = 0, b;
      do { b = data.getUint8(pos++); v = (v << 7) | (b & 0x7f); } while (b & 0x80);
      return v;
    };
    while (pos < end) {
      tick += readVar();
      let b = data.getUint8(pos);
      if (b & 0x80) { status = b; pos++; }
      else if (!status) throw new Error("MIDI running status 錯誤");
      const type = status & 0xf0;
      const ch = status & 0x0f;
      if (status === 0xff) {
        const meta = data.getUint8(pos++);
        const l = readVar();
        if (meta === 0x51) {
          const us = (data.getUint8(pos) << 16) | (data.getUint8(pos + 1) << 8) | data.getUint8(pos + 2);
          rawEvents.push({ tick, track: t, kind: "tempo", us });
        } else if (meta === 0x03) {
          name = new TextDecoder().decode(new Uint8Array(buffer, pos, l));
        }
        pos += l;
        status = 0; // meta/sysex cancel running status
      } else if (status === 0xf0 || status === 0xf7) {
        pos += readVar();
        status = 0;
      } else if (type === 0x90 || type === 0x80) {
        const pitch = data.getUint8(pos++);
        const vel = data.getUint8(pos++);
        const on = type === 0x90 && vel > 0;
        rawEvents.push({ tick, track: t, kind: on ? "on" : "off", pitch, vel, ch });
      } else if (type === 0xc0 || type === 0xd0) {
        pos += 1;
      } else {
        pos += 2;
      }
    }
    pos = end;
    trackInfo.push({ name: name.trim(), noteCount: 0 });
  }

  // Tempo map -> seconds
  const tempos = rawEvents.filter((e) => e.kind === "tempo").sort((a, b) => a.tick - b.tick);
  const segs = [{ tick: 0, sec: 0, us: 500000 }];
  for (const tp of tempos) {
    const last = segs[segs.length - 1];
    const sec = last.sec + ((tp.tick - last.tick) * last.us) / 1e6 / ppq;
    if (tp.tick === last.tick) last.us = tp.us;
    else segs.push({ tick: tp.tick, sec, us: tp.us });
  }
  const toSec = (tick) => {
    let s = segs[0];
    for (const x of segs) { if (x.tick <= tick) s = x; else break; }
    return s.sec + ((tick - s.tick) * s.us) / 1e6 / ppq;
  };

  const notes = [];
  const open = new Map(); // key track:ch:pitch -> [noteOn...]
  const evs = rawEvents.filter((e) => e.kind !== "tempo").sort((a, b) => a.tick - b.tick || (a.kind === "off" ? 0 : 1) - (b.kind === "off" ? 0 : 1));
  for (const e of evs) {
    if (e.ch === 9) continue; // drums
    const key = `${e.track}:${e.ch}:${e.pitch}`;
    if (e.kind === "on") {
      if (!open.has(key)) open.set(key, []);
      open.get(key).push(e);
    } else {
      const q = open.get(key);
      if (q && q.length) {
        const on = q.shift();
        notes.push({
          pitch: e.pitch,
          start: toSec(on.tick),
          end: Math.max(toSec(e.tick), toSec(on.tick) + 0.05),
          velocity: on.vel,
          track: on.track,
          channel: on.ch,
        });
      }
    }
  }
  for (const q of open.values()) for (const on of q) {
    const s = toSec(on.tick);
    notes.push({ pitch: on.pitch, start: s, end: s + 0.5, velocity: on.vel, track: on.track, channel: on.ch });
  }
  notes.sort((a, b) => a.start - b.start || a.pitch - b.pitch);
  for (const n of notes) if (trackInfo[n.track]) trackInfo[n.track].noteCount++;
  const duration = notes.reduce((m, n) => Math.max(m, n.end), 0);
  return { format, notes, tracks: trackInfo, duration };
}

// Build a type-1 MIDI file from notes (used to export the built-in songs).
export function buildMidi(notes, bpm = 120) {
  const ppq = 480;
  const secToTick = (s) => Math.round((s * bpm * ppq) / 60);
  const tracks = [...new Set(notes.map((n) => n.track))].sort();
  const bytes = [];
  const push32 = (arr, v) => arr.push((v >>> 24) & 255, (v >>> 16) & 255, (v >>> 8) & 255, v & 255);
  const varLen = (arr, v) => {
    const b = [v & 0x7f];
    while ((v >>= 7)) b.unshift((v & 0x7f) | 0x80);
    arr.push(...b);
  };
  bytes.push(..."MThd".split("").map((c) => c.charCodeAt(0)));
  push32(bytes, 6);
  bytes.push(0, 1, 0, tracks.length + 1, ppq >> 8, ppq & 255);

  const writeTrack = (events) => {
    const body = [];
    let last = 0;
    for (const ev of events) { varLen(body, ev.tick - last); last = ev.tick; body.push(...ev.data); }
    body.push(0, 0xff, 0x2f, 0);
    bytes.push(..."MTrk".split("").map((c) => c.charCodeAt(0)));
    push32(bytes, body.length);
    for (const b of body) bytes.push(b);
  };
  const us = Math.round(60e6 / bpm);
  writeTrack([{ tick: 0, data: [0xff, 0x51, 3, (us >> 16) & 255, (us >> 8) & 255, us & 255] }]);
  tracks.forEach((t, i) => {
    const evs = [];
    for (const n of notes.filter((x) => x.track === t)) {
      evs.push({ tick: secToTick(n.start), data: [0x90 | i, n.pitch, n.velocity || 80] });
      evs.push({ tick: secToTick(n.end), data: [0x80 | i, n.pitch, 0] });
    }
    evs.sort((a, b) => a.tick - b.tick || (a.data[0] & 0xf0) - (b.data[0] & 0xf0));
    writeTrack(evs);
  });
  return new Uint8Array(bytes);
}
