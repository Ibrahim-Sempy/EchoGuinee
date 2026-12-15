"use client";
// Mes contributions : file locale (brouillons, en attente, refusées), statut serveur, retrait du consentement.
import { useCallback, useEffect, useState } from "react";
import { Icon } from "@/components/Icon";
import { Badge, TopBar, fmt } from "@/components/ui";
import { apiFetch, STATUS_LABEL, type RecordingOut } from "@/lib/api";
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
      <TopBar title="Mes contributions" back="/accueil" />
      <div className="container stack">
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
                <div className="item" key={r.id}>
                  <div style={{ minWidth: 0 }}>
                    <div style={{ fontWeight: 600 }}>{r.prompt_text || "Enregistrement libre"}</div>
                    <div className="small muted">{r.code} · {fmt(r.duration_s)} · {new Date(r.received_at).toLocaleDateString("fr-FR")}</div>
                  </div>
                  <Badge status={r.status} label={STATUS_LABEL[r.status]} />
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
