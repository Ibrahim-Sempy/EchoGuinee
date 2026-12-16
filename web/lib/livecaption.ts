// Sous-titres en direct pendant l'enregistrement, avec la reconnaissance vocale du navigateur (Web Speech API).
// Honnêteté : les navigateurs reconnaissent le français (et d'autres grandes langues), PAS encore le pular,
// le soussou, le maninka, le kissi, le guerzé ou le toma : c'est précisément ce que le corpus EchoGuinée
// permettra de construire. Le texte affiché n'est jamais envoyé comme transcription sans action de la personne.
// Confidentialité : dans Chrome, l'audio est traité par le service de reconnaissance du navigateur (Google) ;
// l'activation demande donc un accord explicite, mémorisé sur l'appareil.

type Alt = { transcript: string };
type Result = { isFinal: boolean; 0: Alt; length: number };
type ResultEvent = { resultIndex: number; results: { length: number; [i: number]: Result } };
type Recognition = {
  lang: string; continuous: boolean; interimResults: boolean;
  onresult: ((e: ResultEvent) => void) | null; onerror: ((e: { error: string }) => void) | null; onend: (() => void) | null;
  start(): void; stop(): void; abort(): void;
};

export const CAPTION_LANGS: [string, string][] = [["fr-FR", "Français"], ["en-US", "Anglais"]];
export const DEFAULT_CAPTION_LANG = "fr-FR"; // le français par défaut
const K_LANG = "eg.captionLang", K_OK = "eg.captionOk";

export const captionPrefs = {
  get lang(): string { return (typeof localStorage !== "undefined" && localStorage.getItem(K_LANG)) || DEFAULT_CAPTION_LANG; },
  set lang(v: string) { localStorage.setItem(K_LANG, v); },
  get enabled(): boolean { return typeof localStorage !== "undefined" && localStorage.getItem(K_OK) === "1"; },
  set enabled(v: boolean) { if (v) localStorage.setItem(K_OK, "1"); else localStorage.removeItem(K_OK); },
};

function ctor(): (new () => Recognition) | null {
  if (typeof window === "undefined") return null;
  const w = window as unknown as { SpeechRecognition?: new () => Recognition; webkitSpeechRecognition?: new () => Recognition };
  return w.SpeechRecognition || w.webkitSpeechRecognition || null;
}

export const captionsSupported = () => ctor() !== null;

export type CaptionHandle = { stop: () => string };

/** Démarre les sous-titres ; onText reçoit (texte confirmé, texte provisoire). Renvoie null si indisponible. */
export function startCaptions(lang: string, onText: (final: string, interim: string) => void, onError: (msg: string) => void): CaptionHandle | null {
  const C = ctor();
  if (!C) return null;
  const r = new C();
  r.lang = lang;
  r.continuous = true;
  r.interimResults = true;
  let finalText = "";
  let running = true;
  r.onresult = (e) => {
    let interim = "";
    for (let i = e.resultIndex; i < e.results.length; i++) {
      const res = e.results[i];
      if (res.isFinal) finalText = (finalText + " " + res[0].transcript).trim();
      else interim += res[0].transcript;
    }
    onText(finalText, interim.trim());
  };
  r.onerror = (e) => {
    if (e.error === "no-speech" || e.error === "aborted") return;
    onError(e.error === "network" ? "Sous-titres indisponibles sans Internet (l’enregistrement continue normalement)."
      : e.error === "not-allowed" || e.error === "service-not-allowed" ? "Sous-titres refusés par le navigateur (l’enregistrement continue)."
      : "Sous-titres interrompus (l’enregistrement continue).");
  };
  r.onend = () => { if (running) { try { r.start(); } catch { /* déjà relancé */ } } }; // Chrome coupe après un silence
  try { r.start(); } catch { return null; }
  return { stop: () => { running = false; try { r.stop(); } catch { /* déjà arrêté */ } return finalText; } };
}
