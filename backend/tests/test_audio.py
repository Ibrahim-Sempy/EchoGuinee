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
        (make_test_wav(seconds=3.0, amp=0.0), "parole"),
        (b"RIFF0000WAVEnot really a wav file at all.................", "WAV"),
        (b"ID3 this is an mp3" + b"\0" * 64, "RIFF"),
    ],
)
def test_invalid_audio_is_rejected(data, message):
    with pytest.raises(AudioError, match=message):
        inspect_wav(data)
