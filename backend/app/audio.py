"""Vérification réelle des fichiers audio (on ne fait pas confiance au client).

Le fichier est décodé : en-tête RIFF/WAVE, format PCM, fréquence, canaux, profondeur,
durée réelle calculée à partir du nombre d'échantillons, détection des bornes de parole
et indicateurs de qualité (saturation, niveau). Si FFmpeg (ffprobe) est installé, une
contre-vérification est ajoutée au rapport.
"""
from __future__ import annotations

import io
import json
import math
import shutil
import subprocess
import sys
import wave
from array import array
from dataclasses import dataclass, field


class AudioError(ValueError):
    """Fichier refusé : message destiné à l'utilisateur."""


@dataclass
class AudioReport:
    sample_rate: int
    channels: int
    sample_width: int
    n_frames: int
    duration_s: float
    speech_start_s: float | None
    speech_end_s: float | None
    peak: float
    rms: float
    clipping_ratio: float
    warnings: list[str] = field(default_factory=list)
    ffprobe: dict | None = None

    @property
    def quality(self) -> dict:
        return {
            "peak": round(self.peak, 4),
            "rms": round(self.rms, 5),
            "clipping_ratio": round(self.clipping_ratio, 5),
            "warnings": self.warnings,
            "ffprobe": self.ffprobe,
        }


def _samples(raw: bytes) -> array:
    a = array("h")
    a.frombytes(raw)
    if sys.byteorder == "big":
        a.byteswap()
    return a


# Détection de voix (mêmes règles sur le mobile : mobile/lib/data/wav.dart, et le web : web/lib/recorder.ts).
# Une trame de 20 ms « porte de la voix » si son niveau dépasse nettement le bruit de fond (10e centile
# des trames) et un plancher absolu ; il faut au moins MIN_VOICED_S de telles trames. Un silence, un
# souffle, un clic ou un bruit continu (ventilateur) ne suffisent donc pas.
VOICE_FLOOR, NOISE_RATIO, MIN_VOICED_S = 0.015, 2.5, 0.3


def voiced_seconds(levels: list[float], frame_s: float) -> float:
    if not levels:
        return 0.0
    noise = sorted(levels)[int(0.1 * (len(levels) - 1))]
    thr = max(VOICE_FLOOR, noise * NOISE_RATIO)
    return sum(1 for lv in levels if lv >= thr) * frame_s


def speech_bounds(samples: array, rate: int, frame_ms: int = 20) -> tuple[float | None, float | None, float]:
    """Bornes de parole par énergie (seuil adaptatif). Renvoie (début, fin, pic RMS) ; (None, None, …) sans voix."""
    frame = max(1, int(rate * frame_ms / 1000))
    levels: list[float] = []
    for start in range(0, len(samples), frame):
        chunk = samples[start : start + frame]
        if not chunk:
            break
        acc = 0.0
        for v in chunk:
            acc += v * v
        levels.append(math.sqrt(acc / len(chunk)) / 32768.0)
    if not levels:
        return None, None, 0.0
    peak_level = max(levels)
    if voiced_seconds(levels, frame / rate) < MIN_VOICED_S:
        return None, None, peak_level
    threshold = max(0.01, peak_level * 0.12)
    voiced = [i for i, lv in enumerate(levels) if lv >= threshold]
    if not voiced:
        return None, None, peak_level
    duration = len(samples) / rate
    margin = 0.06
    begin = max(0.0, voiced[0] * frame / rate - margin)
    end = min(duration, (voiced[-1] + 1) * frame / rate + margin)
    return round(begin, 3), round(end, 3), peak_level


def _ffprobe(data: bytes) -> dict | None:
    exe = shutil.which("ffprobe")
    if not exe:
        return None
    try:
        proc = subprocess.run(
            [exe, "-v", "error", "-print_format", "json", "-show_streams", "-show_format", "-i", "pipe:0"],
            input=data,
            capture_output=True,
            timeout=15,
        )
        info = json.loads(proc.stdout or b"{}")
        stream = (info.get("streams") or [{}])[0]
        return {
            "codec": stream.get("codec_name"),
            "sample_rate": int(stream.get("sample_rate", 0) or 0),
            "channels": stream.get("channels"),
            "duration": float(info.get("format", {}).get("duration", 0) or 0),
        }
    except Exception as exc:  # contre-vérification facultative
        return {"error": str(exc)}


def inspect_wav(
    data: bytes,
    *,
    expected_rate: int = 16000,
    expected_channels: int = 1,
    expected_width: int = 2,
    min_s: float = 2.0,
    max_s: float = 20.0,
) -> AudioReport:
    if len(data) < 44 or data[:4] != b"RIFF" or data[8:12] != b"WAVE":
        raise AudioError("Le fichier n'est pas un WAV valide (en-tête RIFF/WAVE absent).")
    try:
        with wave.open(io.BytesIO(data), "rb") as w:
            rate, channels, width, n = w.getframerate(), w.getnchannels(), w.getsampwidth(), w.getnframes()
            raw = w.readframes(n)
    except (wave.Error, EOFError, RuntimeError, ValueError, OSError) as exc:  # fichiers forgés/corrompus
        raise AudioError(f"WAV illisible ou non PCM : {exc}") from exc

    if rate != expected_rate:
        raise AudioError(f"Fréquence {rate} Hz refusée : {expected_rate} Hz attendus.")
    if channels != expected_channels:
        raise AudioError(f"{channels} canaux : un enregistrement mono est attendu.")
    if width != expected_width:
        raise AudioError(f"Profondeur {width * 8} bits refusée : {expected_width * 8} bits PCM attendus.")
    real_frames = len(raw) // (width * channels)
    if real_frames == 0:
        raise AudioError("Le fichier audio est vide.")
    duration = real_frames / rate
    if duration < min_s or duration > max_s:
        raise AudioError(f"Durée réelle {duration:.2f} s : elle doit être comprise entre {min_s:g} et {max_s:g} s.")

    samples = _samples(raw[: real_frames * width])
    peak = max(abs(min(samples)), abs(max(samples))) / 32768.0
    rms = math.sqrt(sum(v * v for v in samples) / len(samples)) / 32768.0
    clipped = sum(1 for v in samples if v >= 32700 or v <= -32700) / len(samples)
    begin, end, _ = speech_bounds(samples, rate)

    warnings: list[str] = []
    if begin is None or peak < 0.02:
        raise AudioError("Aucune voix détectée : on n'a entendu que du silence ou du bruit. Rapproche-toi du micro et recommence.")
    if clipped > 0.01:
        warnings.append("saturation")
    if rms < 0.005:
        warnings.append("niveau_faible")
    if end is not None and begin is not None and end - begin < 0.5:
        warnings.append("parole_tres_courte")

    return AudioReport(
        sample_rate=rate,
        channels=channels,
        sample_width=width,
        n_frames=real_frames,
        duration_s=round(duration, 3),
        speech_start_s=begin,
        speech_end_s=end,
        peak=peak,
        rms=rms,
        clipping_ratio=clipped,
        warnings=warnings,
        ffprobe=_ffprobe(data),
    )


def make_test_wav(seconds: float = 3.0, rate: int = 16000, freq: float = 220.0, amp: float = 0.4,
                  silence_s: float = 0.3, channels: int = 1) -> bytes:
    """Génère un WAV synthétique (tests et démonstration)."""
    n = int(seconds * rate)
    s0 = int(silence_s * rate)
    samples = array("h")
    for i in range(n):
        v = 0 if i < s0 or i > n - s0 else int(amp * 32767 * math.sin(2 * math.pi * freq * i / rate))
        for _ in range(channels):
            samples.append(v)
    if sys.byteorder == "big":
        samples.byteswap()
    buf = io.BytesIO()
    with wave.open(buf, "wb") as w:
        w.setnchannels(channels)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(samples.tobytes())
    return buf.getvalue()
