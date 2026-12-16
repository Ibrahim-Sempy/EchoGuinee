import pytest

from app.audio import AudioError, inspect_wav, make_test_wav


def test_valid_wav_measures_real_duration_and_speech_bounds():
    rep = inspect_wav(make_test_wav(seconds=3.0, silence_s=0.5))
    assert rep.sample_rate == 16000 and rep.channels == 1 and rep.sample_width == 2
    assert rep.duration_s == pytest.approx(3.0, abs=0.01)
    assert 0.35 <= rep.speech_start_s <= 0.5
    assert 2.5 <= rep.speech_end_s <= 2.65


@pytest.mark.parametrize(
    "data,message",
    [
        (make_test_wav(seconds=1.0), "Durée"),
        (make_test_wav(seconds=21.0), "Durée"),
        (make_test_wav(seconds=3.0, rate=44100), "Fréquence"),
        (make_test_wav(seconds=3.0, channels=2), "mono"),
        (make_test_wav(seconds=3.0, amp=0.0), "Aucune voix"),
        (b"RIFF0000WAVEnot really a wav file at all.................", "WAV"),
        (b"ID3 this is an mp3" + b"\0" * 64, "RIFF"),
    ],
)
def test_invalid_audio_is_rejected(data, message):
    with pytest.raises(AudioError, match=message):
        inspect_wav(data)


def _wav(samples: list[float], rate: int = 16000) -> bytes:
    import io, wave
    from array import array
    a = array("h", (max(-32768, min(32767, int(v * 32767))) for v in samples))
    buf = io.BytesIO()
    with wave.open(buf, "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(rate); w.writeframes(a.tobytes())
    return buf.getvalue()


def _noise(n: int, level: float, seed: int = 1) -> list[float]:
    import random
    r = random.Random(seed)
    return [r.uniform(-level, level) for _ in range(n)]


@pytest.mark.parametrize("label, samples", [
    ("silence numérique", [0.0] * 48000),
    ("souffle de pièce calme", _noise(48000, 0.006)),
    ("bruit continu (ventilateur)", _noise(48000, 0.08)),
    ("clic bref dans le silence", _noise(48000, 0.003) [:24000] + [0.6, -0.6] * 800 + _noise(22400, 0.003, 2)),
])
def test_no_voice_is_refused(label, samples):
    """Micro ouvert sans parler : rien n'est accepté, on demande de recommencer."""
    with pytest.raises(AudioError, match="Aucune voix détectée"):
        inspect_wav(_wav(samples))


def test_speech_with_pauses_over_room_noise_is_accepted():
    import math
    rate, out = 16000, []
    room = _noise(3 * rate, 0.004, 3)
    for i in range(3 * rate):  # trois « mots » de 0,4 s séparés par des pauses
        t = i / rate
        word = any(a <= t < a + 0.4 for a in (0.5, 1.2, 1.9))
        out.append(room[i] + (0.25 * math.sin(2 * math.pi * 180 * t) * math.sin(math.pi * ((t * 2.5) % 1)) if word else 0))
    rep = inspect_wav(_wav(out))
    assert 0.4 <= rep.speech_start_s <= 0.6 and 2.2 <= rep.speech_end_s <= 2.4
