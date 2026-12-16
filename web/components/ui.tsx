"use client";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { useEffect, useRef, useState } from "react";
import { API } from "@/lib/api";
import { onOutboxChange, outbox, startAutoSync } from "@/lib/outbox";
import { session } from "@/lib/session";
import { Icon } from "./Icon";

export function TopBar({ title, back }: { title: string; back?: string | true }) {
  const router = useRouter();
  return (
    <header className="topbar">
      {back ? (
        <button className="iconbtn" aria-label="Retour" onClick={() => (back === true ? router.back() : router.push(back))}>
          <Icon name="back" />
        </button>
      ) : (
        <Link href="/accueil" aria-label="Accueil EchoGuinée">
          <img src="/logo-icon.png" alt="" className="brand-mini" />
        </Link>
      )}
      <div className="title">{title}</div>
      <NetState />
    </header>
  );
}

/** Indique le réseau et le nombre de contributions en attente d'envoi. */
export function NetState() {
  const [online, setOnline] = useState(true);
  const [waiting, setWaiting] = useState(0);
  useEffect(() => {
    const refresh = async () => {
      setOnline(navigator.onLine);
      try {
        setWaiting((await outbox.all()).filter((i) => i.status === "pending" || i.status === "sending").length);
      } catch {
        /* IndexedDB indisponible */
      }
    };
    refresh();
    const off = onOutboxChange(refresh);
    window.addEventListener("online", refresh);
    window.addEventListener("offline", refresh);
    return () => {
      off();
      window.removeEventListener("online", refresh);
      window.removeEventListener("offline", refresh);
    };
  }, []);
  return (
    <Link href="/mes-contributions" className="netstate" title={online ? "En ligne" : "Hors connexion"}>
      <Icon name={online ? "cloud" : "cloudOff"} size={20} />
      {waiting > 0 && <span className="badge pending">{waiting}</span>}
      <span className="sr-only">{online ? "En ligne" : "Hors connexion"}, {waiting} en attente</span>
    </Link>
  );
}

export function SyncBoot() {
  useEffect(() => {
    outbox.persist();
    // Ouverture hors ligne de l'application (seulement en production : en dev, le cache gênerait).
    if ("serviceWorker" in navigator && process.env.NODE_ENV === "production") {
      navigator.serviceWorker.register("/sw.js").catch(() => undefined);
    }
    // Préparer le travail hors ligne : les phrases à dire sont gardées sur l'appareil dès qu'il y a du réseau,
    // pour que « Enregistrer », « Jeux » et « Images » marchent même sans jamais avoir été ouverts en ligne.
    const prefetchPrompts = () => {
      if (!navigator.onLine) return;
      for (const kind of ["sentence", "game", "image"]) {
        fetch(`${API}/prompts?kind=${kind}`)
          .then((r) => (r.ok ? r.json() : Promise.reject()))
          .then((list) => localStorage.setItem(`eg.prompts.${kind}`, JSON.stringify(list)))
          .catch(() => undefined);
      }
    };
    prefetchPrompts();
    window.addEventListener("online", prefetchPrompts);
    const stopSync = startAutoSync();
    return () => {
      window.removeEventListener("online", prefetchPrompts);
      stopSync();
    };
  }, []);
  return null;
}

/**
 * Consigne audio préenregistrée dans la langue choisie (servie par l'API).
 * Si elle n'existe pas encore : lecture à voix haute du texte français par le navigateur (si [french] est fourni),
 * en le disant ; sinon on le dit honnêtement, sans rien inventer.
 */
export function AudioHint({ k, label, french }: { k: string; label: string; french?: string }) {
  const [state, setState] = useState<"idle" | "playing" | "fr" | "missing">("idle");
  const [readFr, setReadFr] = useState(false);
  const audio = useRef<HTMLAudioElement | null>(null);
  useEffect(() => () => {
    audio.current?.pause();
    if (typeof window !== "undefined" && "speechSynthesis" in window) window.speechSynthesis.cancel();
  }, []);
  const speakFr = () => {
    if (!french || typeof window === "undefined" || !("speechSynthesis" in window)) return setState("missing");
    const u = new SpeechSynthesisUtterance(french);
    u.lang = "fr-FR";
    u.rate = 0.9;
    u.onend = () => setState("idle");
    u.onerror = () => setState("missing");
    window.speechSynthesis.cancel();
    window.speechSynthesis.speak(u);
    setReadFr(true);
    setState("fr");
  };
  const play = async () => {
    if (state === "fr") {
      window.speechSynthesis.cancel();
      return setState("idle");
    }
    if (audio.current) {
      audio.current.pause();
      audio.current = null;
      return setState("idle");
    }
    const lang = session.lang;
    if (!lang) return speakFr();
    const a = new Audio(`${API}/instructions/${encodeURIComponent(k)}?lang=${encodeURIComponent(lang)}`);
    // Pas de consigne enregistrée : onerror et le rejet de play() arrivent tous les deux → une seule lecture en français.
    const fallback = () => {
      if (audio.current !== a) return;
      audio.current = null;
      speakFr();
    };
    a.onended = () => {
      audio.current = null;
      setState("idle");
    };
    a.onerror = fallback;
    audio.current = a;
    setState("playing");
    a.play().catch(fallback);
  };
  const on = state === "playing" || state === "fr";
  return (
    <button className="hint" style={{ border: 0, width: "100%", cursor: "pointer", textAlign: "left" }} onClick={play} aria-label={on ? "Arrêter la lecture" : label}>
      <span className="iconbtn say" data-on={on ? "1" : undefined}>
        <Icon name={on ? "stop" : "speaker"} size={28} />
      </span>
      <span>
        <strong>{label}</strong>
        {readFr && state !== "missing" && <span className="small muted" style={{ display: "block" }}>Lu en français : la consigne n’est pas encore enregistrée dans ta langue.</span>}
        {state === "missing" && <span className="small muted" style={{ display: "block" }}>Consigne audio pas encore enregistrée dans cette langue.</span>}
      </span>
    </button>
  );
}

/** Lecteur d'un fichier audio local (Blob) avec forme d'onde réelle. */
export function BlobPlayer({ blob, bars, duration }: { blob: Blob; bars: number[]; duration: number }) {
  const [playing, setPlaying] = useState(false);
  const [pos, setPos] = useState(0);
  const ref = useRef<HTMLAudioElement | null>(null);
  const url = useRef<string>("");
  useEffect(() => {
    url.current = URL.createObjectURL(blob);
    const a = new Audio(url.current);
    a.ontimeupdate = () => setPos(a.currentTime);
    a.onended = () => {
      setPlaying(false);
      setPos(0);
    };
    ref.current = a;
    return () => {
      a.pause();
      URL.revokeObjectURL(url.current);
    };
  }, [blob]);
  const toggle = () => {
    const a = ref.current!;
    if (playing) {
      a.pause();
      setPlaying(false);
    } else {
      a.play().then(() => setPlaying(true)).catch(() => setPlaying(false));
    }
  };
  const progress = duration ? pos / duration : 0;
  return (
    <div className="player">
      <button className="playbtn" onClick={toggle} aria-label={playing ? "Pause" : "Écouter mon enregistrement"}>
        <Icon name={playing ? "pause" : "play"} />
      </button>
      <div className="bars" aria-hidden="true">
        {bars.map((b, i) => (
          <i key={i} style={{ height: `${Math.max(8, b * 100)}%`, opacity: i / bars.length <= progress ? 1 : 0.45 }} />
        ))}
      </div>
      <span style={{ fontVariantNumeric: "tabular-nums", fontWeight: 700 }}>{fmt(playing ? pos : duration)}</span>
    </div>
  );
}

export function fmt(s: number): string {
  const t = Math.max(0, Math.round(s));
  return `${String(Math.floor(t / 60)).padStart(2, "0")}:${String(t % 60).padStart(2, "0")}`;
}

export function Badge({ status, label }: { status: string; label: string }) {
  return <span className={`badge ${status}`}>{label}</span>;
}
