"""Convert sheet music files (PDF / image / MusicXML / MIDI) into MIDI bytes.

Pipeline
--------
* .mid / .midi           -> returned unchanged
* .musicxml / .xml / .mxl -> parsed with music21 and written as MIDI
* .pdf                    -> every page rendered to PNG (pypdfium2), then OMR
* .png / .jpg / .jpeg     -> OMR

OMR (optical music recognition) engines, tried in order:
1. Audiveris  (set env AUDIVERIS_CMD, e.g. "/opt/audiveris/bin/Audiveris")
   Audiveris reads PDFs natively and is usually the most accurate on clean,
   printed scores.
2. oemer      (pip install oemer) - deep-learning OMR that works on page images.

Each engine produces MusicXML which is then turned into MIDI by music21.
"""
from __future__ import annotations

import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

MIDI_EXT = {".mid", ".midi"}
XML_EXT = {".musicxml", ".xml", ".mxl"}
IMAGE_EXT = {".png", ".jpg", ".jpeg", ".tif", ".tiff", ".bmp"}
PDF_EXT = {".pdf"}
SUPPORTED_EXT = MIDI_EXT | XML_EXT | IMAGE_EXT | PDF_EXT


class ConversionError(Exception):
    """Raised when a file cannot be turned into MIDI."""


# --------------------------------------------------------------------------- #
# Public API
# --------------------------------------------------------------------------- #
def available_engines() -> dict[str, bool]:
    return {
        "audiveris": _audiveris_cmd() is not None,
        "oemer": shutil.which("oemer") is not None or _module_exists("oemer"),
    }


def convert_to_midi(filename: str, data: bytes) -> tuple[bytes, dict]:
    """Return (midi_bytes, info) for an uploaded file."""
    ext = Path(filename).suffix.lower()
    if ext not in SUPPORTED_EXT:
        raise ConversionError(
            f"不支援的檔案格式 {ext}。支援: " + ", ".join(sorted(SUPPORTED_EXT))
        )

    if ext in MIDI_EXT:
        return data, {"source": "midi", "engine": None}

    with tempfile.TemporaryDirectory(prefix="piano_tutor_") as tmp:
        tmpdir = Path(tmp)
        src = tmpdir / f"input{ext}"
        src.write_bytes(data)

        if ext in XML_EXT:
            return _musicxml_files_to_midi([src]), {"source": "musicxml", "engine": None}

        xml_files, engine = _run_omr(src, tmpdir)
        midi = _musicxml_files_to_midi(xml_files)
        return midi, {"source": ext.lstrip("."), "engine": engine, "pages": len(xml_files)}


# --------------------------------------------------------------------------- #
# MusicXML -> MIDI
# --------------------------------------------------------------------------- #
def _musicxml_files_to_midi(xml_files: list[Path]) -> bytes:
    from music21 import converter, midi as m21midi, stream

    scores = []
    for f in xml_files:
        try:
            scores.append(converter.parse(str(f)))
        except Exception as exc:  # noqa: BLE001 - music21 raises many types
            raise ConversionError(f"無法解析 MusicXML ({f.name}): {exc}") from exc
    if not scores:
        raise ConversionError("辨識結果是空的，找不到任何音符。")

    if len(scores) == 1:
        score = scores[0]
    else:
        # Several pages -> append page by page, part by part.
        score = stream.Score()
        n_parts = max(len(s.parts) for s in scores)
        for p in range(n_parts):
            part = stream.Part()
            for s in scores:
                if p < len(s.parts):
                    for m in s.parts[p].getElementsByClass("Measure"):
                        part.append(m)
            score.insert(0, part)

    mf = m21midi.translate.music21ObjectToMidiFile(score)
    with tempfile.NamedTemporaryFile(suffix=".mid", delete=False) as fh:
        out = Path(fh.name)
    try:
        mf.open(str(out), "wb")
        mf.write()
        mf.close()
        return out.read_bytes()
    finally:
        out.unlink(missing_ok=True)


# --------------------------------------------------------------------------- #
# OMR
# --------------------------------------------------------------------------- #
def _run_omr(src: Path, tmpdir: Path) -> tuple[list[Path], str]:
    errors: list[str] = []

    cmd = _audiveris_cmd()
    if cmd:
        try:
            return _audiveris(cmd, src, tmpdir), "audiveris"
        except ConversionError as exc:
            errors.append(f"Audiveris: {exc}")

    if available_engines()["oemer"]:
        try:
            images = _pdf_to_images(src, tmpdir) if src.suffix.lower() == ".pdf" else [src]
            return _oemer(images, tmpdir), "oemer"
        except ConversionError as exc:
            errors.append(f"oemer: {exc}")

    if not errors:
        raise ConversionError(
            "未安裝任何樂譜辨識 (OMR) 引擎。請安裝 Audiveris (設定 AUDIVERIS_CMD) "
            "或執行 `pip install oemer`。亦可直接上載 MusicXML 或 MIDI 檔。"
        )
    raise ConversionError("樂譜辨識失敗:\n" + "\n".join(errors))


def _audiveris(cmd: str, src: Path, tmpdir: Path) -> list[Path]:
    out = tmpdir / "audiveris_out"
    out.mkdir()
    proc = subprocess.run(
        [*cmd.split(), "-batch", "-export", "-output", str(out), "--", str(src)],
        capture_output=True,
        text=True,
        timeout=900,
    )
    files = sorted(out.rglob("*.mxl")) + sorted(out.rglob("*.musicxml"))
    if not files:
        raise ConversionError(_last_line(proc.stderr or proc.stdout))
    return files


def _oemer(images: list[Path], tmpdir: Path) -> list[Path]:
    exe = shutil.which("oemer")
    base = [exe] if exe else [sys.executable, "-m", "oemer.ete"]
    results = []
    for i, img in enumerate(images):
        last_err = ""
        # Default run first (de-warps photos); clean scans sometimes only work without it.
        for extra in ([], ["--without-deskew"]):
            out = tmpdir / f"oemer_{i}_{len(extra)}"
            out.mkdir()
            proc = subprocess.run(
                [*base, *extra, "-o", str(out), str(img)],
                capture_output=True,
                text=True,
                timeout=1800,
            )
            found = sorted(out.glob("*.musicxml"))
            if found:
                results.extend(found)
                break
            last_err = _last_line(proc.stderr or proc.stdout)
        else:
            raise ConversionError(f"第 {i + 1} 頁無法辨識 ({last_err})")
    return results


def _last_line(text: str) -> str:
    lines = [ln.strip() for ln in (text or "").splitlines() if ln.strip()]
    return lines[-1][:300] if lines else "no output"


def _pdf_to_images(pdf: Path, tmpdir: Path, dpi: int = 300) -> list[Path]:
    try:
        import pypdfium2 as pdfium
    except ImportError as exc:
        raise ConversionError("需要 pypdfium2 來讀取 PDF: pip install pypdfium2") from exc

    doc = pdfium.PdfDocument(str(pdf))
    paths = []
    for i in range(len(doc)):
        page = doc[i]
        img = page.render(scale=dpi / 72).to_pil().convert("RGB")
        p = tmpdir / f"page_{i + 1:03d}.png"
        img.save(p)
        paths.append(p)
    if not paths:
        raise ConversionError("PDF 沒有任何頁面。")
    return paths


def _audiveris_cmd() -> str | None:
    cmd = os.environ.get("AUDIVERIS_CMD")
    if cmd:
        return cmd
    for name in ("audiveris", "Audiveris"):
        found = shutil.which(name)
        if found:
            return found
    return None


def _module_exists(name: str) -> bool:
    import importlib.util

    return importlib.util.find_spec(name) is not None
