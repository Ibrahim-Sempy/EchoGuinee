"use client";
// Écrans 3 et 4 — Enregistrement d'une phrase, réécoute, vérification et envoi.
// La contribution est écrite dans IndexedDB dès l'arrêt du micro (brouillon), puis mise en file d'envoi.
import Link from "next/link";
import { useRouter, useSearchParams } from "next/navigation";
import { Suspense, useCallback, useEffect, useRef, useState } from "react";
import { Icon } from "@/components/Icon";
import { AudioHint, BlobPlayer, TopBar, fmt } from "@/components/ui";
import { apiFetch, type Prompt } from "@/lib/api";
import { outbox, syncOutbox, uuid, type OutboxItem, type RecordingMeta } from "@/lib/outbox";
import { analyzeWav, MAX_S, MIN_S, recordingSupported, startRecording, type RecorderHandle, type WavAnalysis } from "@/lib/recorder";
import { CAPTION_LANGS, captionPrefs, captionsSupported, startCaptions, type CaptionHandle } from "@/lib/livecaption";
import { session } from "@/lib/session";

type Mode = RecordingMeta["mode"];
type Phase = "idle" | "recording" | "processing" | "review" | "saved";
const KIND: Record<string, string> = { guided: "sentence", game: "game", image: "image" };
const PROMPT_CACHE = "eg.prompts.";

function Recorder() {
  const router = useRouter();
  const params = useSearchParams();
  const mode = (params.get("mode") || "guided") as Mode;
  const promptParam = params.get("prompt");
  // « Refaire » depuis Mes contributions : la nouvelle voix remplacera l'ancienne (une seule fois).
  const replacing = useRef<string | null>(params.get("replace"));

  const [prompts, setPrompts] = useState<Prompt[]>([]);
  const [idx, setIdx] = useState(0);
  const [phase, setPhase] = useState<Phase>("idle");
  const [elapsed, setElapsed] = useState(0);
  const [levels, setLevels] = useState<number[]>(Array(24).fill(0.05));
  const [wav, setWav] = useState<Blob | null>(null);
  const [analysis, setAnalysis] = useState<WavAnalysis | null>(null);
  const [draftId, setDraftId] = useState<string | null>(null);
  const [transcription, setTranscription] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [sendState, setSendState] = useState<"sent" | "queued" | "failed" | null>(null);
  const [langName, setLangName] = useState("");
  const handle = useRef<RecorderHandle | null>(null);
  const timer = useRef<number | null>(null);
  const started = useRef(0);
  const retries = useRef(0); // essais sans voix d'affilée
  // Sous-titres en direct (français par défaut) : affichage seulement, jamais envoyés sans action de la personne.
  const caption = useRef<CaptionHandle | null>(null);
  const [capOn, setCapOn] = useState(false);
  const [capSupported, setCapSupported] = useState(false);
  const [capLang, setCapLang] = useState("fr-FR");
  const [capFinal, setCapFinal] = useState("");
  const [capInterim, setCapInterim] = useState("");
  const [capError, setCapError] = useState<string | null>(null);
  const [heard, setHeard] = useState("");
  useEffect(() => {
    setCapSupported(captionsSupported());
    setCapOn(captionPrefs.enabled);
    setCapLang(captionPrefs.lang);
  }, []);
  const stopCaptions = () => {
    const t = caption.current?.stop() ?? "";
    caption.current = null;
    return t;
  };

  // Pré-requis : langue, fiche locuteur, consentement actif.
  useEffect(() => {
    const here = `/enregistrer?${params.toString()}`;
    if (!session.lang) return router.replace("/");
    if (!session.token || !session.speaker) return router.replace(`/profil?next=${encodeURIComponent(`/consentement?next=${encodeURIComponent(here)}`)}`);
    if (!session.activeConsent) return router.replace(`/consentement?next=${encodeURIComponent(here)}`);
    try {
      const l = (JSON.parse(localStorage.getItem("eg.languages") || "[]") as { iso_code: string; native_name: string }[]).find((x) => x.iso_code === session.lang);
      setLangName(l?.native_name || session.lang);
    } catch {
      setLangName(session.lang);
    }
    const kind = KIND[mode];
    const key = PROMPT_CACHE + (kind || "all");
    const cached = localStorage.getItem(key);
    const apply = (list: Prompt[]) => {
      const filtered = promptParam ? list.filter((p) => String(p.id) === promptParam) : list;
      setPrompts(filtered);
    };
    if (cached) apply(JSON.parse(cached));
    if (kind) {
      apiFetch<Prompt[]>(`/prompts?kind=${kind}`)
        .then((list) => {
          localStorage.setItem(key, JSON.stringify(list));
          apply(list);
        })
        .catch(() => undefined); // hors connexion : on garde le cache
    }
  }, [mode, promptParam, params, router]);

  const prompt = prompts[idx] || null;

  const stopTimers = () => {
    if (timer.current) window.clearInterval(timer.current);
    timer.current = null;
  };

  const stop = useCallback(async () => {
    const h = handle.current;
    if (!h) return;
    handle.current = null;
    stopTimers();
    const said = stopCaptions();
    setPhase("processing");
    try {
      const blob = await h.stop();
      setHeard((said || capFinal).trim());
      const a = await analyzeWav(blob);
      const okDuration = a.duration >= MIN_S && a.duration <= MAX_S + 0.2;
      if (!a.voiceOk || !okDuration) {
        // Rien n'est gardé : sans voix (ou durée hors limites), on invite à recommencer.
        const n = retries.current + 1;
        retries.current = n;
        setError(!a.voiceOk
          ? (n > 1
            ? "Toujours pas de voix… Parle plus fort, près du micro, puis appuie à nouveau. (Rien n’a été enregistré.)"
            : "On n’a pas entendu ta voix. Rien n’a été enregistré : appuie sur le micro et parle à nouveau.")
          : `Enregistrement de ${a.duration.toLocaleString("fr-FR", { maximumFractionDigits: 1 })} s : il faut entre ${MIN_S} et ${MAX_S} secondes. Rien n’a été gardé, recommence.`);
        setLevels(Array(24).fill(0.05));
        setElapsed(0);
        setPhase("idle");
        return;
      }
      retries.current = 0;
      const id = uuid();
      const meta: RecordingMeta = {
        id,
        language: session.lang!,
        consent_id: session.activeConsent!.id,
        mode,
        prompt_id: prompt?.id ?? null,
        context: { intent: prompt?.intent ?? null, domain: prompt?.domain ?? null, client: "web" },
        client_created_at: new Date().toISOString(),
      };
      // Sauvegarde immédiate sur l'appareil (brouillon) : rien n'est perdu si l'appli se ferme.
      const item: OutboxItem = {
        id, kind: "recording", status: "draft", meta, audio: blob, duration: a.duration,
        label: prompt?.text_ref || "Enregistrement libre", attempts: 0,
        createdAt: new Date().toISOString(), updatedAt: new Date().toISOString(),
      };
      await outbox.put(item);
      setDraftId(id);
      setWav(blob);
      setAnalysis(a);
      setPhase("review");
    } catch (e) {
      setError("Impossible de préparer le fichier audio : " + (e instanceof Error ? e.message : String(e)));
      setPhase("idle");
    }
  }, [mode, prompt]);

  const start = async () => {
    setError(null);
    const unsupported = recordingSupported();
    if (unsupported) return setError(unsupported);
    try {
      handle.current = await startRecording();
    } catch (e) {
      return setError("Accès au micro refusé. Autorise le micro dans ton navigateur puis réessaie. (" + (e instanceof Error ? e.message : String(e)) + ")");
    }
    started.current = Date.now();
    setElapsed(0);
    setCapFinal("");
    setCapInterim("");
    setCapError(null);
    setHeard("");
    if (capOn) {
      caption.current = startCaptions(capLang, (f, i) => { setCapFinal(f); setCapInterim(i); }, setCapError);
      if (!caption.current) setCapError("Sous-titres indisponibles sur ce navigateur (l’enregistrement continue).");
    }
    setPhase("recording");
    timer.current = window.setInterval(() => {
      const t = (Date.now() - started.current) / 1000;
      setElapsed(t);
      const lv = handle.current?.level() ?? 0;
      setLevels((prev) => [...prev.slice(1), Math.max(0.05, lv)]);
      if (t >= MAX_S) void stop(); // arrêt automatique à 20 s
    }, 100);
  };

  useEffect(() => () => {
    stopTimers();
    handle.current?.cancel();
    caption.current?.stop();
  }, []);

  const discard = async () => {
    if (draftId) await outbox.remove(draftId);
    setDraftId(null);
    setWav(null);
    setAnalysis(null);
    setTranscription("");
    setSendState(null);
    setPhase("idle");
  };

  const send = async () => {
    if (!draftId) return;
    const item = await outbox.get(draftId);
    if (!item) return setError("Brouillon introuvable sur l'appareil.");
    (item.meta as RecordingMeta).transcription = transcription.trim() || null;
    if (replacing.current) (item.meta as RecordingMeta).replaces = replacing.current;
    replacing.current = null;
    item.status = "pending";
    await outbox.put(item);
    setPhase("saved");
    try {
      await syncOutbox();
      const after = await outbox.get(draftId);
      setSendState(after?.status === "sent" ? "sent" : after?.status === "failed" ? "failed" : "queued");
      if (after?.status === "failed") setError(after.error || "Envoi refusé.");
    } catch {
      setSendState("queued");
    }
  };

  const nextPrompt = () => {
    setDraftId(null);
    setWav(null);
    setAnalysis(null);
    setTranscription("");
    setSendState(null);
    setError(null);
    setIdx((i) => (prompts.length ? (i + 1) % prompts.length : 0));
    setPhase("idle");
  };

  const durationOk = analysis ? analysis.duration >= MIN_S && analysis.duration <= MAX_S + 0.2 : false;
  const voiceOk = analysis ? analysis.voiceOk : false;
  const loudOk = analysis ? analysis.clippingRatio <= 0.01 : false; // > 1 % d'échantillons saturés, comme le serveur
  const title = phase === "review" ? "Vérification" : phase === "saved" ? "Contribution" : "Enregistrement";

  return (
    <main className="app">
      <TopBar title={title} back={phase === "review" ? undefined : "/accueil"} />
      <div className="container stack">
        {prompts.length > 0 && phase !== "saved" && (
          <div>
            <div className="center" style={{ fontWeight: 700, marginBottom: 8 }}>Phrase {idx + 1} sur {prompts.length}</div>
            <div className="progress"><div style={{ width: `${((idx + 1) / prompts.length) * 100}%` }} /></div>
          </div>
        )}

        {(phase === "idle" || phase === "recording" || phase === "processing") && (
          <>
            <AudioHint key={`hint-${prompt?.id ?? "free"}`} k={`prompt-${prompt?.id ?? "free"}`} label={`Écoute la consigne, puis parle en ${langName}.`} french={prompt ? `Dis dans ta langue, avec tes mots : ${prompt.text_ref}` : "Dis une phrase de ton choix dans ta langue. Une seule phrase, sans nom ni information personnelle."} />
            {prompt?.image && (
              <img src={prompt.image.url} alt={prompt.image.alt_fr} style={{ width: "100%", borderRadius: 14, border: "1px solid var(--line)" }} />
            )}
            {prompt?.text_ref && (
              <div className="prompt">
                <small>{prompt.kind === "image" ? "Consigne" : "Idée à dire dans ta langue, avec tes mots"}</small>
                « {prompt.text_ref} »
              </div>
            )}
            {!prompt && mode !== "free" && <div className="notice">Chargement des consignes… Hors connexion, ouvre d’abord cette page une fois avec Internet.</div>}
            <div className="bars" aria-hidden="true">
              {levels.map((l, i) => <i key={i} style={{ height: phase === "recording" ? `${Math.min(100, l * 160)}%` : "10%" }} />)}
            </div>
            <button
              className={`mic ${phase === "recording" ? "recording" : ""}`}
              onClick={phase === "recording" ? stop : start}
              disabled={phase === "processing" || (!prompt && mode !== "free")}
              aria-label={phase === "recording" ? "Arrêter l'enregistrement" : "Commencer l'enregistrement"}
            >
              <Icon name={phase === "recording" ? "stop" : "mic"} size={48} />
            </button>
            <div className="timer" aria-live="polite">{fmt(elapsed)} <span className="small muted">/ {fmt(MAX_S)}</span></div>
            <p className="center muted">
              {phase === "recording" ? "Parle maintenant… appuie pour arrêter." : phase === "processing" ? "Préparation du fichier…" : "Appuie pour enregistrer"}
            </p>
            <p className="small muted center">Une seule phrase, entre {MIN_S} et {MAX_S} secondes. Endroit calme si possible.</p>
            {error && phase === "idle" && <div className="error" role="alert">{error}</div>}
            <div className="card captions">
              <div className="row" style={{ justifyContent: "space-between", alignItems: "center", gap: 8, flexWrap: "wrap" }}>
                <strong>Sous-titres en direct</strong>
                {capSupported && capOn && (
                  <span className="row" style={{ gap: 8, alignItems: "center" }}>
                    <select aria-label="Langue des sous-titres" value={capLang} disabled={phase === "recording"}
                      onChange={(e) => { setCapLang(e.target.value); captionPrefs.lang = e.target.value; }}>
                      {CAPTION_LANGS.map(([v, l]) => <option key={v} value={v}>{l}{v === "fr-FR" ? " (par défaut)" : ""}</option>)}
                    </select>
                    <button className="link small" disabled={phase === "recording"} onClick={() => { captionPrefs.enabled = false; setCapOn(false); }}>Désactiver</button>
                  </span>
                )}
              </div>
              {!capSupported && <p className="small muted">Non disponibles sur ce navigateur : essaie Google Chrome.</p>}
              {capSupported && !capOn && (
                <>
                  <p className="small muted">Pendant que tu parles, tes mots s’écrivent ici (en français par défaut). Le navigateur envoie alors le son à son service de reconnaissance (Google pour Chrome) : c’est pourquoi on te demande d’abord ton accord.</p>
                  <button className="btn outline" onClick={() => { captionPrefs.enabled = true; setCapOn(true); }}>Activer les sous-titres en français</button>
                </>
              )}
              {capSupported && capOn && (
                <p className="caption-text" aria-live="polite">
                  {capFinal || capInterim
                    ? <>{capFinal} <em>{capInterim}</em></>
                    : <span className="muted">{phase === "recording" ? "J’écoute…" : "Appuie sur le micro et parle : tes mots s’écriront ici."}</span>}
                </p>
              )}
              {capError && <p className="small" style={{ color: "var(--orange)" }}>{capError}</p>}
              <p className="small muted">Le pular, le soussou, le maninka, le kissi, le guerzé et le toma ne sont encore reconnus par aucun téléphone : ce sont vos voix qui vont le permettre.</p>
            </div>
          </>
        )}

        {phase === "review" && wav && analysis && (
          <>
            <div className="panel center">
              <div style={{ color: durationOk && voiceOk ? "var(--green)" : "var(--orange)" }}><Icon name={durationOk && voiceOk ? "check" : "headphones"} size={52} strokeWidth={2.4} /></div>
              <h1 style={{ fontSize: 22 }}>Écoute ton enregistrement</h1>
            </div>
            <BlobPlayer blob={wav} bars={analysis.bars} duration={analysis.duration} />
            <ul className="checklist">
              <li><Icon name={durationOk ? "check" : "x"} className={durationOk ? "ok" : "ko"} /> Durée : {analysis.duration.toLocaleString("fr-FR", { maximumFractionDigits: 1 })} secondes {durationOk ? "" : `(entre ${MIN_S} et ${MAX_S} s)`}</li>
              <li><Icon name={voiceOk ? "check" : "x"} className={voiceOk ? "ok" : "ko"} /> {voiceOk ? "Voix détectée" : "Voix trop faible ou absente"}</li>
              <li><Icon name={loudOk ? "check" : "x"} className={loudOk ? "ok" : "ko"} /> {loudOk ? "Pas de saturation" : "Son saturé : éloigne un peu le téléphone"}</li>
              <li><Icon name="check" className="ok" /> Langue : {langName}</li>
            </ul>
            {heard && (
              <div className="card">
                <div className="small muted">Ce que le navigateur a compris ({CAPTION_LANGS.find(([v]) => v === capLang)?.[1] ?? capLang}, automatique)</div>
                <p className="caption-text">{heard}</p>
                <button className="btn outline" onClick={() => setTranscription(heard)}>Copier dans ma transcription</button>
                <p className="small muted">Utile seulement si tu as parlé dans cette langue. Rien n’est envoyé sans ton accord.</p>
              </div>
            )}
            <details className="card" open={!!transcription}>
              <summary style={{ fontWeight: 700, cursor: "pointer" }}>Je sais écrire ma langue (facultatif)</summary>
              <label className="field" style={{ marginTop: 10 }}>
                Écris exactement ce que tu as dit
                <textarea value={transcription} onChange={(e) => setTranscription(e.target.value)} maxLength={2000} />
              </label>
              <p className="small muted">Une autre personne vérifiera ton texte. Ce n’est pas obligatoire.</p>
            </details>
            {error && <div className="error">{error}</div>}
            <button className="btn primary block" onClick={send} disabled={!durationOk || !voiceOk}>
              <Icon name="send" /> Envoyer ma contribution
            </button>
            <button className="btn outline block" onClick={discard}><Icon name="refresh" /> Réenregistrer</button>
          </>
        )}

        {phase === "saved" && (
          <div className="stack center">
            <div style={{ color: sendState === "failed" ? "var(--red)" : "var(--green)" }}><Icon name={sendState === "failed" ? "x" : "check"} size={64} strokeWidth={2.4} /></div>
            <h1 style={{ fontSize: 24 }}>
              {sendState === "sent" ? "Merci ! Contribution envoyée." : sendState === "failed" ? "Envoi refusé" : sendState === "queued" ? "Enregistrée sur ton téléphone" : "Envoi en cours…"}
            </h1>
            {sendState === "queued" && <p>Pas de connexion pour l’instant : elle sera envoyée automatiquement dès que le réseau revient.</p>}
            {sendState === "sent" && <p className="muted">Elle sera relue par l’équipe. Tes points seront confirmés après validation.</p>}
            {error && <div className="error">{error}</div>}
            <button className="btn primary block" onClick={nextPrompt}>Phrase suivante <Icon name="arrow" /></button>
            <Link className="btn outline block" href="/mes-contributions">Mes contributions</Link>
          </div>
        )}
      </div>
    </main>
  );
}

export default function Page() {
  return (
    <Suspense>
      <Recorder />
    </Suspense>
  );
}
