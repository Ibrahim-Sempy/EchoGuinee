"use client";
// Enregistrement micro → WAV PCM 16 bits, 16 kHz, mono (format exigé par le corpus).
// Le navigateur enregistre dans son format natif (webm/ogg/mp4), puis on décode et rééchantillonne.
// Le serveur revérifie systématiquement le fichier : ce contrôle client ne sert qu'à guider l'utilisateur.

export const TARGET_RATE = 16000;
export const MIN_S = 2;
export const MAX_S = 20;

export type RecorderHandle = {
  stop: () => Promise<Blob>;
  cancel: () => void;
  level: () => number; // niveau instantané 0..1 pour l'animation
};

export function recordingSupported(): string | null {
  if (typeof window === "undefined") return "Indisponible côté serveur.";
  if (!window.isSecureContext) return "Le micro exige une connexion sécurisée (HTTPS ou localhost).";
  if (!navigator.mediaDevices?.getUserMedia) return "Ce navigateur ne permet pas l'accès au micro.";
  if (typeof MediaRecorder === "undefined") return "Ce navigateur ne permet pas l'enregistrement audio.";
  return null;
}

export async function startRecording(): Promise<RecorderHandle> {
  const stream = await navigator.mediaDevices.getUserMedia({
    audio: { channelCount: 1, echoCancellation: false, noiseSuppression: false, autoGainControl: true },
    video: false,
  });
  const mime = ["audio/webm;codecs=opus", "audio/ogg;codecs=opus", "audio/mp4"].find((t) =>
    MediaRecorder.isTypeSupported(t),
  );
  const rec = new MediaRecorder(stream, mime ? { mimeType: mime } : undefined);
  const chunks: Blob[] = [];
  rec.ondataavailable = (e) => e.data.size && chunks.push(e.data);

  const AC: typeof AudioContext = window.AudioContext || (window as unknown as { webkitAudioContext: typeof AudioContext }).webkitAudioContext;
  const meterCtx = new AC();
  const analyser = meterCtx.createAnalyser();
  analyser.fftSize = 512;
  meterCtx.createMediaStreamSource(stream).connect(analyser);
  const buf = new Uint8Array(analyser.fftSize);

  const release = () => {
    stream.getTracks().forEach((t) => t.stop());
    meterCtx.close().catch(() => undefined);
  };

  rec.start(250);
  return {
    level() {
      analyser.getByteTimeDomainData(buf);
      let peak = 0;
      for (const v of buf) peak = Math.max(peak, Math.abs(v - 128) / 128);
      return peak;
    },
    cancel() {
      rec.ondataavailable = null;
      if (rec.state !== "inactive") rec.stop();
      release();
    },
    stop() {
      return new Promise<Blob>((resolve, reject) => {
        rec.onstop = async () => {
          release();
          try {
            const raw = new Blob(chunks, { type: rec.mimeType || "audio/webm" });
            resolve(await toWav16kMono(raw));
          } catch (e) {
            reject(e);
          }
        };
        rec.stop();
      });
    },
  };
}

export async function toWav16kMono(blob: Blob): Promise<Blob> {
  const AC: typeof AudioContext = window.AudioContext || (window as unknown as { webkitAudioContext: typeof AudioContext }).webkitAudioContext;
  const ctx = new AC();
  let decoded: AudioBuffer;
  try {
    decoded = await ctx.decodeAudioData(await blob.arrayBuffer());
  } finally {
    ctx.close().catch(() => undefined);
  }
  const length = Math.max(1, Math.ceil(decoded.duration * TARGET_RATE));
  const offline = new OfflineAudioContext(1, length, TARGET_RATE); // mixage mono + rééchantillonnage
  const src = offline.createBufferSource();
  src.buffer = decoded;
  src.connect(offline.destination);
  src.start();
  const rendered = await offline.startRendering();
  return encodeWav(rendered.getChannelData(0), TARGET_RATE);
}

export function encodeWav(samples: Float32Array, rate: number): Blob {
  const bytes = new ArrayBuffer(44 + samples.length * 2);
  const v = new DataView(bytes);
  const str = (o: number, s: string) => [...s].forEach((c, i) => v.setUint8(o + i, c.charCodeAt(0)));
  str(0, "RIFF");
  v.setUint32(4, 36 + samples.length * 2, true);
  str(8, "WAVE");
  str(12, "fmt ");
  v.setUint32(16, 16, true);
  v.setUint16(20, 1, true); // PCM
  v.setUint16(22, 1, true); // mono
  v.setUint32(24, rate, true);
  v.setUint32(28, rate * 2, true);
  v.setUint16(32, 2, true);
  v.setUint16(34, 16, true);
  str(36, "data");
  v.setUint32(40, samples.length * 2, true);
  for (let i = 0; i < samples.length; i++) {
    const s = Math.max(-1, Math.min(1, samples[i]));
    v.setInt16(44 + i * 2, s < 0 ? s * 0x8000 : s * 0x7fff, true);
  }
  return new Blob([bytes], { type: "audio/wav" });
}

export type WavAnalysis = { duration: number; peak: number; clippingRatio: number; speechStart: number | null; speechEnd: number | null; bars: number[]; voiceOk: boolean };

// Détection de voix : mêmes règles que le serveur (backend/app/audio.py) et le mobile (wav.dart).
// Une trame de 20 ms « porte de la voix » si elle dépasse nettement le bruit de fond (10e centile)
// et un plancher absolu ; il en faut au moins 0,3 s. Silence, souffle, clic ou ventilateur : refusés.
const VOICE_FLOOR = 0.015, NOISE_RATIO = 2.5, MIN_VOICED_S = 0.3;
export function voicedSeconds(levels: number[], frameS: number): number {
  if (!levels.length) return 0;
  const sorted = [...levels].sort((a, b) => a - b);
  const thr = Math.max(VOICE_FLOOR, sorted[Math.floor(0.1 * (sorted.length - 1))] * NOISE_RATIO);
  return levels.filter((l) => l >= thr).length * frameS;
}

/** Mesure réelle à partir des échantillons WAV : durée, pic, bornes de parole, forme d'onde réduite. */
export async function analyzeWav(blob: Blob, nBars = 40): Promise<WavAnalysis> {
  const view = new DataView(await blob.arrayBuffer());
  const rate = view.getUint32(24, true);
  const n = (view.byteLength - 44) / 2;
  const frame = Math.round(rate * 0.02);
  const levels: number[] = [];
  let peak = 0;
  let clipped = 0;
  for (let x = 0; x < n; x += frame) {
    let sum = 0, c = 0;
    for (let k = x; k < Math.min(n, x + frame); k++) {
      const s = view.getInt16(44 + k * 2, true) / 32768;
      sum += s * s;
      c++;
      peak = Math.max(peak, Math.abs(s));
      if (Math.abs(s) >= 0.998) clipped++; // même seuil que le serveur (|v| >= 32700)
    }
    levels.push(Math.sqrt(sum / Math.max(c, 1)));
  }
  const top = levels.reduce((m, l) => Math.max(m, l), 0);
  const hasVoice = voicedSeconds(levels, frame / rate) >= MIN_VOICED_S;
  const thr = Math.max(0.01, top * 0.12);
  const first = hasVoice ? levels.findIndex((l) => l >= thr) : -1;
  let last = -1;
  if (hasVoice) for (let i = levels.length - 1; i >= 0; i--) if (levels[i] >= thr) { last = i; break; }
  const duration = n / rate;
  const per = Math.max(1, Math.floor(levels.length / nBars));
  const bars: number[] = [];
  for (let i = 0; i < levels.length; i += per) bars.push(Math.max(...levels.slice(i, i + per)) / (top || 1));
  return {
    duration,
    peak,
    clippingRatio: n ? clipped / n : 0,
    speechStart: first < 0 ? null : Math.max(0, first * 0.02 - 0.06),
    speechEnd: last < 0 ? null : Math.min(duration, (last + 1) * 0.02 + 0.06),
    bars: bars.slice(0, nBars),
    voiceOk: hasVoice && first >= 0 && peak >= 0.02,
  };
}
