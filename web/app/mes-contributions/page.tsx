"use client";
// Mes contributions : file locale (brouillons, en attente, refusées), statut serveur, retrait du consentement.
import Link from "next/link";
import { useCallback, useEffect, useRef, useState } from "react";
import { Icon } from "@/components/Icon";
import { AudioHint, Badge, TopBar, fmt } from "@/components/ui";
import { apiBlob, apiFetch, STATUS_LABEL, type RecordingOut } from "@/lib/api";
import { onOutboxChange, outbox, syncOutbox, type OutboxItem } from "@/lib/outbox";
import { session, type LocalConsent } from "@/lib/session";

const LOCAL_LABEL: Record<string, string> = {
  draft: "Brouillon", pending: "En attente d’envoi", sending: "Envoi…", sent: "Envoyé", failed: "Refusé",
};

export default function MyContributions() {
  const [local, setLocal] = useState<OutboxItem[]>([]);
  const [server, setServer] = useState<RecordingOut[] | null>(null);
  const [consent, setConsent] = useState<LocalConsent | null>(null);
  const [code, setCode] = useState("");
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);
  const [busy, setBusy] = useState(false);

  const refresh = useCallback(async () => {
    setLocal((await outbox.all()).filter((i) => i.status !== "sent"));
    setConsent(session.consent);
    const t = session.token;
    if (t && navigator.onLine) apiFetch<RecordingOut[]>("/me/recordings", { token: t }).then(setServer).catch(() => undefined);
  }, []);

  useEffect(() => {
    refresh();
    return onOutboxChange(() => void outbox.all().then((a) => setLocal(a.filter((i) => i.status !== "sent"))));
  }, [refresh]);

  const sync = async () => {
    setBusy(true);
    const r = await syncOutbox();
    setBusy(false);
    setMsg({ ok: r.failed === 0, text: `${r.sent} envoyée(s), ${r.waiting} en attente, ${r.failed} refusée(s).` });
    refresh();
  };

  const retry = async (item: OutboxItem) => {
    item.status = "pending";
    item.error = undefined;
    await outbox.put(item);
    await sync();
  };

  const remove = async (item: OutboxItem) => {
    if (confirm("Supprimer définitivement cet enregistrement de ton téléphone ?")) await outbox.remove(item.id);
  };

  // ▶ réécouter / 🗑 supprimer une voix déjà reçue (le serveur efface l'audio)
  const player = useRef<HTMLAudioElement | null>(null);
  const [playing, setPlaying] = useState<string | null>(null);
  useEffect(() => () => player.current?.pause(), []);
  const listen = async (r: RecordingOut) => {
    player.current?.pause();
    if (playing === r.id) return setPlaying(null);
    try {
      const blob = await apiBlob(`/recordings/${r.id}/audio`, session.token);
      const a = new Audio(URL.createObjectURL(blob));
      a.onended = () => setPlaying(null);
      player.current = a;
      setPlaying(r.id);
      await a.play();
    } catch (e) {
      setPlaying(null);
      setMsg({ ok: false, text: e instanceof Error ? e.message : "Lecture impossible (connexion requise)." });
    }
  };
  const del = async (r: RecordingOut) => {
    if (!confirm(`Supprimer cette voix ?\n« ${r.prompt_text || "Enregistrement libre"} »`)) return;
    try {
      await apiFetch(`/me/recordings/${r.id}`, { method: "DELETE", token: session.token });
      if (playing === r.id) player.current?.pause();
      setServer((s) => (s || []).filter((x) => x.id !== r.id));
      setMsg({ ok: true, text: "Voix supprimée. Elle est effacée du serveur." });
    } catch (e) {
      setMsg({ ok: false, text: e instanceof Error ? e.message : "Suppression impossible (connexion requise)." });
    }
  };
  const redoHref = (r: RecordingOut) =>
    `/enregistrer?mode=${["free", "game", "image"].includes(r.mode) ? r.mode : "guided"}${r.prompt_id ? `&prompt=${r.prompt_id}` : ""}&replace=${r.id}`;

  const withdraw = async () => {
    if (!consent) return;
    if (!confirm("Retirer ton consentement ? Tous tes enregistrements seront supprimés de nos serveurs.")) return;
    setBusy(true);
    try {
      const r = await apiFetch<{ recordings_withdrawn: number }>(`/consents/${consent.id}/withdraw`, {
        method: "POST",
        body: JSON.stringify({ withdrawal_code: code.trim() || consent.code }),
      });
      for (const it of await outbox.all()) if (it.kind === "recording") await outbox.remove(it.id);
      session.consent = { ...consent, withdrawn: true };
      setMsg({ ok: true, text: `Consentement retiré. ${r.recordings_withdrawn} enregistrement(s) supprimé(s) du serveur et de ce téléphone.` });
      refresh();
    } catch (e) {
      setMsg({ ok: false, text: e instanceof Error ? e.message : "Retrait impossible (connexion requise)." });
    } finally {
      setBusy(false);
    }
  };

  return (
    <main className="app">
      <TopBar title="Mes voix" back="/accueil" />
      <div className="container stack">
        <AudioHint k="me" label="Écouter : comment ça marche"
          french="Ici, toutes tes voix. Appuie sur le bouton bleu pour réécouter. Le bouton orange, avec la flèche, sert à refaire. La poubelle rouge sert à supprimer." />
        {msg && <div className={msg.ok ? "success" : "error"}>{msg.text}</div>}

        <section className="card">
          <div className="spread">
            <h2 style={{ fontSize: 18 }}>Sur ce téléphone</h2>
            <button className="btn outline small" onClick={sync} disabled={busy}><Icon name="refresh" size={18} /> Envoyer</button>
          </div>
          {local.length === 0 ? (
            <p className="muted small">Rien en attente : tout a été envoyé.</p>
          ) : (
            <div className="list">
              {local.map((i) => (
                <div className="item" key={i.id}>
                  <div style={{ minWidth: 0 }}>
                    <div style={{ fontWeight: 600, overflow: "hidden", textOverflow: "ellipsis" }}>{i.kind === "text" ? "Texte : " : ""}{i.label}</div>
                    <div className="small muted">{i.duration ? fmt(i.duration) + " · " : ""}{new Date(i.createdAt).toLocaleString("fr-FR")}</div>
                    {i.error && i.status === "failed" && <div className="small" style={{ color: "var(--red)" }}>{i.error}</div>}
                  </div>
                  <div className="row" style={{ flexWrap: "nowrap" }}>
                    <Badge status={i.status} label={LOCAL_LABEL[i.status]} />
                    {(i.status === "failed" || i.status === "draft") && (
                      <>
                        {i.status === "draft" && <button className="btn outline small" onClick={() => retry(i)}>Envoyer</button>}
                        <button className="iconbtn" style={{ width: 36, height: 36 }} aria-label="Supprimer" onClick={() => remove(i)}><Icon name="x" size={18} /></button>
                      </>
                    )}
                  </div>
                </div>
              ))}
            </div>
          )}
        </section>

        <section className="card">
          <h2 style={{ fontSize: 18 }}>Envoyées</h2>
          {server === null ? (
            <p className="muted small">Connecte-toi à Internet pour voir le statut de tes envois.</p>
          ) : server.length === 0 ? (
            <p className="muted small">Aucune contribution envoyée pour l’instant.</p>
          ) : (
            <div className="list">
              {server.map((r) => (
                <div className="voice" key={r.id}>
                  <button className="voice-play" data-on={playing === r.id ? "1" : undefined} onClick={() => listen(r)}
                    aria-label={playing === r.id ? "Arrêter" : "Écouter"}>
                    <Icon name={playing === r.id ? "stop" : "play"} size={30} />
                  </button>
                  <div style={{ minWidth: 0, flex: 1 }}>
                    <div className="row" style={{ gap: 8 }}><Badge status={r.status} label={STATUS_LABEL[r.status]} /><span className="small muted">{fmt(r.duration_s)}</span></div>
                    <div style={{ fontWeight: 600, marginTop: 4 }}>{r.prompt_text || "Enregistrement libre"}</div>
                  </div>
                  <div className="voice-actions">
                    <Link className="btn outline small redo" href={redoHref(r)}><Icon name="refresh" size={18} /> Refaire</Link>
                    <button className="btn danger small" onClick={() => del(r)}><Icon name="x" size={18} /> Supprimer</button>
                  </div>
                </div>
              ))}
            </div>
          )}
        </section>

        <section className="card">
          <h2 style={{ fontSize: 18 }}>Mes droits</h2>
          {!consent ? (
            <p className="muted small">Aucun consentement donné sur ce téléphone.</p>
          ) : consent.withdrawn ? (
            <p className="small">Consentement retiré. Tu peux en donner un nouveau à tout moment en enregistrant ta voix.</p>
          ) : (
            <>
              <p className="small">Consentement du {new Date(consent.granted_at).toLocaleDateString("fr-FR")} (version {consent.version}).<br />Code de retrait : <strong>{consent.code}</strong></p>
              <label className="field">Code de retrait (prérempli sur ce téléphone)
                <input value={code} onChange={(e) => setCode(e.target.value)} placeholder={consent.code} inputMode="numeric" />
              </label>
              <button className="btn danger block" disabled={busy} onClick={withdraw}>Retirer mon consentement et supprimer mes enregistrements</button>
              <p className="small muted">Les copies déjà transmises à des partenaires avant le retrait sont signalées comme retirées mais ne peuvent pas être rappelées automatiquement.</p>
            </>
          )}
        </section>
      </div>
    </main>
  );
}
