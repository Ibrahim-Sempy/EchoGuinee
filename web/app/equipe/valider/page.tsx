"use client";
// Validation indépendante : le serveur refuse qu'on valide sa propre annotation ou sa propre voix.
import Link from "next/link";
import { useCallback, useEffect, useState } from "react";
import { SecureAudio, StaffShell } from "@/components/StaffShell";
import { fmt } from "@/components/ui";
import { apiFetch, type RecordingOut } from "@/lib/api";
import type { StaffSession } from "@/lib/session";

function Validate({ s }: { s: StaffSession }) {
  const [queue, setQueue] = useState<RecordingOut[]>([]);
  const [reason, setReason] = useState("");
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);
  const [sum, setSum] = useState<{ to_annotate: number; to_validate_for_me: number; blocked_own_work: number } | null>(null);

  const load = useCallback(() => {
    apiFetch<RecordingOut[]>("/review/queue?stage=validation", { token: s.token }).then(setQueue).catch((e) => setMsg({ ok: false, text: e.message }));
    apiFetch<typeof sum>("/review/summary", { token: s.token }).then(setSum).catch(() => setSum(null));
  }, [s.token]);
  useEffect(load, [load]);

  const cur = queue[0] || null;
  const decide = async (decision: "approve" | "reject_audio" | "reject_annotation") => {
    if (!cur) return;
    if (decision !== "approve" && !reason.trim()) return setMsg({ ok: false, text: "Indique le motif du rejet." });
    try {
      await apiFetch(`/recordings/${cur.id}/validations`, { method: "POST", token: s.token, body: JSON.stringify({ decision, reason: reason || null }) });
      setMsg({ ok: true, text: `${cur.code} : ${decision === "approve" ? "validé" : decision === "reject_audio" ? "rejeté (audio)" : "renvoyé en annotation"}.` });
      setReason("");
      load();
    } catch (e) {
      setMsg({ ok: false, text: e instanceof Error ? e.message : "Erreur" });
    }
  };

  const a = cur?.annotation;
  return (
    <>
      <h1>Validations</h1>
      <p className="muted">{queue.length} enregistrement(s) à valider. Écoute, compare avec la transcription, puis décide.</p>
      {msg && <div className={msg.ok ? "success" : "error"} style={{ marginBottom: 12 }}>{msg.text}</div>}
      <ol className="steps card small">
        <li><b>1. Annoter</b> : écrire ce qui est dit (page <Link href="/equipe/annoter">Annotations</Link>).</li>
        <li><b>2. Valider</b> : une <em>autre</em> personne écoute et confirme ici. On ne valide jamais sa propre annotation ni sa propre voix.</li>
      </ol>
      {!cur || !a ? (
        <div className="card stack">
          <strong>Rien à valider pour toi pour l’instant.</strong>
          {sum && sum.to_annotate > 0 && (
            <p>{sum.to_annotate} enregistrement(s) attendent d’abord une annotation.{" "}
              <Link className="btn primary" href="/equipe/annoter">Aller annoter</Link></p>
          )}
          {sum && sum.blocked_own_work > 0 && (
            <p className="muted">{sum.blocked_own_work} enregistrement(s) annoté(s) par toi (ou ta propre voix) : ils doivent être validés par un autre membre de l’équipe, par exemple le compte « validateur ».</p>
          )}
          {sum && sum.to_annotate === 0 && sum.blocked_own_work === 0 && <p className="muted">Toutes les contributions reçues sont traitées.</p>}
        </div>
      ) : (
        <section className="card stack" style={{ maxWidth: 720 }}>
          <div className="spread"><strong>{cur.code}</strong><span className="badge neutral">{cur.language} · {fmt(cur.duration_s)}</span></div>
          {cur.prompt_text && <div className="panel"><small className="muted">Référence de sens</small><br />« {cur.prompt_text} »</div>}
          <SecureAudio recId={cur.id} token={s.token} />
          <table className="data">
            <tbody>
              <tr><th>Transcription</th><td style={{ fontSize: 17, fontWeight: 600 }}>{a.transcription}</td></tr>
              <tr><th>Sens (français)</th><td>{a.translation_fr || <span className="muted">non renseigné</span>}</td></tr>
              <tr><th>Intention</th><td>{a.intent || "—"} {Object.keys(a.params || {}).length > 0 && <code>{JSON.stringify(a.params)}</code>}</td></tr>
              <tr><th>Parole</th><td>{a.speech_start_s?.toFixed(2) ?? "?"} s → {a.speech_end_s?.toFixed(2) ?? "?"} s</td></tr>
              <tr><th>Source</th><td>{a.source === "contributor" ? "Écrite par le contributeur" : "Annotateur"}</td></tr>
            </tbody>
          </table>
          <label className="field">Motif (obligatoire en cas de rejet)<input value={reason} onChange={(e) => setReason(e.target.value)} /></label>
          <div className="row">
            <button className="btn primary" onClick={() => decide("approve")}>Valider</button>
            <button className="btn outline" onClick={() => decide("reject_annotation")}>Transcription à corriger</button>
            <button className="btn danger" onClick={() => decide("reject_audio")}>Rejeter l’audio</button>
          </div>
        </section>
      )}
    </>
  );
}

export default function Page() {
  return <StaffShell role="validator">{(s) => <Validate s={s} />}</StaffShell>;
}
