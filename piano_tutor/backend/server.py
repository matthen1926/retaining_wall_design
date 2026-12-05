"""Piano Tutor web server.

Run:  uvicorn backend.server:app --port 8000   (from the piano_tutor folder)
Then open http://localhost:8000 in Chrome / Edge.
"""
from __future__ import annotations

import asyncio
from pathlib import Path

from fastapi import FastAPI, File, HTTPException, UploadFile
from fastapi.responses import Response
from fastapi.staticfiles import StaticFiles

from .converter import ConversionError, available_engines, convert_to_midi

FRONTEND = Path(__file__).resolve().parent.parent / "frontend"
MAX_UPLOAD = 50 * 1024 * 1024

app = FastAPI(title="Piano Tutor")


@app.get("/api/engines")
def engines() -> dict:
    return available_engines()


@app.post("/api/convert")
async def convert(file: UploadFile = File(...)) -> Response:
    data = await file.read()
    if len(data) > MAX_UPLOAD:
        raise HTTPException(413, "檔案太大 (上限 50 MB)")
    try:
        midi, info = await asyncio.to_thread(convert_to_midi, file.filename or "upload", data)
    except ConversionError as exc:
        raise HTTPException(422, str(exc)) from exc
    headers = {"X-Conversion-Engine": str(info.get("engine") or "none")}
    return Response(midi, media_type="audio/midi", headers=headers)


app.mount("/", StaticFiles(directory=FRONTEND, html=True), name="frontend")
