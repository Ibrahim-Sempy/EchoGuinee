"use client";
// Export du corpus WAV + CSV : contrôle de conformité obligatoire, puis génération et historique.
import { useCallback, useEffect, useState } from "react";
import { StaffShell } from "@/components/StaffShell";
import { API, apiFetch } from "@/lib/api";
import type { StaffSession } from "@/lib/session";

type Report = { included: number; excluded: number; excluded_details: { id_son: string; raisons: string[] }[]; blocking_errors: string[]; conforme: boolean };
type Exp = { id: string; created_at: string; purpose: string; record_count: number; excluded_count: number; sha256: string };

function Exports({ s }: { s: StaffSession }) {
  const [purpose, setPurpose] = useState("research");
  const [review, setReview] = useState(false);
  const [report, setReport] = useState<Report | null>(null);
  const [history, setHistory] = useState<Exp[]>([]);
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);
  const [busy, setBusy] = useState(false);

  const loadHistory = useCallback(() => {
    apiFetch<Exp[]>("/admin/exports", { token: s.token }).then(setHistory).catch(() => undefined);
  }, [s.token]);
  useEffect(loadHistory, [loadHistory]);

  const check = async () => {
    setMsg(null);
    setReport(await apiFetch<Report>("/admin/exports/check", { method: "POST", token: s.token, body: JSON.stringify({ purpose, include_review: review }) }));
  };

  const generate = async () => {
    setBusy(true);
    try {
      const r = await apiFetch<{ id: string; record_count: number }>("/admin/exports", { method: "POST", token: s.token, body: JSON.stringify({ purpose, include_review: review }) });
      setMsg({ ok: true, text: `Archive générée : ${r.record_count} enregistrement(s).` });
      loadHistory();
      download(r.id);
    } catch (e) {
      setMsg({ ok: false, text: e instanceof Error ? e.message : "Erreur" });
    } finally {
      setBusy(false);
    }
  };

  const download = async (id: string) => {
    const res = await fetch(`${API}/admin/exports/${id}/download`, { headers: { Authorization: `Bearer ${s.token}` } });
    if (!res.ok) return setMsg({ ok: false, text: "Téléchargement impossible." });
    const url = URL.createObjectURL(await res.blob());
    const a = document.createElement("a");
    a.href = url;
    a.download = `EchoGuinee_corpus_${id.slice(0, 8)}.zip`;
    a.click();
    setTimeout(() => URL.revokeObjectURL(url), 10000);
  };

  return (
    <>
      <h1>Exports du corpus</h1>
      <p className="muted">Archive ZIP au format officiel : <code>donnees.csv</code> (une ligne par son : <code>id_son, fichier, phrase_fr, debut_s, fin_s, locuteur, genre, âge, région, statut</code> ; identifiants <code>E100041</code> et <code>L1007</code>) + <code>donnees.xlsx</code> (le même tableau, pour Excel) + <code>audios/*.wav</code> (16 kHz, mono, 16 bits) + <code>metadonnees.csv</code> (langue, transcription, durée, intention…) + <code>splits/</code> (train, validation, test, par locuteur) + <code>datasheet.md</code> (fiche de données) + rapport de conformité. Les quasi-doublons et les sons saturés sont écartés. Seuls les sons au consentement actif couvrant l’usage choisi sont inclus. Les preuves de consentement ne sont jamais exportées.</p>
      <section className="card stack" style={{ maxWidth: 760 }}>
        <label className="field">Usage de l’export
          <select value={purpose} onChange={(e) => { setPurpose(e.target.value); setReport(null); }}>
            <option value="research">Recherche</option>
            <option value="products">Services numériques (partenaires)</option>
            <option value="education">Éducation</option>
            <option value="public_cc_by">Publication ouverte (CC BY 4.0, accord explicite uniquement)</option>
          </select>
        </label>
        <label className="row small" style={{ gap: 8, alignItems: "center" }}>
          <input type="checkbox" checked={review} onChange={(e) => { setReview(e.target.checked); setReport(null); }} />
          Inclure aussi les sons annotés pas encore validés (statut « à revoir »). Sinon : statut « validé » uniquement.
        </label>
        <div className="row">
          <button className="btn navy" onClick={check}>1. Contrôler la conformité</button>
          <button className="btn primary" onClick={generate} disabled={!report?.conforme || busy}>2. Générer l’archive</button>
        </div>
        {report && (
          <div className={report.conforme ? "success" : "error"}>
            <strong>{report.conforme ? "Conforme" : "Non conforme"}</strong> — {report.included} inclus, {report.excluded} exclu(s).
            {report.blocking_errors.length > 0 && <div>Bloquant : {report.blocking_errors.join(" ; ")}</div>}
            {report.excluded_details.length > 0 && (
              <ul className="small">{report.excluded_details.slice(0, 20).map((e) => <li key={e.id_son}>{e.id_son} : {e.raisons.join(", ")}</li>)}</ul>
            )}
          </div>
        )}
        {msg && <div className={msg.ok ? "success" : "error"}>{msg.text}</div>}
      </section>
      <section className="card" style={{ marginTop: 14, overflowX: "auto" }}>
        <h3>Historique</h3>
        <table className="data">
          <thead><tr><th>Date</th><th>Usage</th><th>Inclus</th><th>Exclus</th><th>SHA-256</th><th /></tr></thead>
          <tbody>
            {history.map((h) => (
              <tr key={h.id}>
                <td>{new Date(h.created_at).toLocaleString("fr-FR")}</td><td>{h.purpose}</td><td>{h.record_count}</td><td>{h.excluded_count}</td>
                <td><code className="small">{h.sha256.slice(0, 16)}…</code></td>
                <td><button className="btn outline small" onClick={() => download(h.id)}>Télécharger</button></td>
              </tr>
            ))}
            {history.length === 0 && <tr><td colSpan={6} className="muted">Aucun export.</td></tr>}
          </tbody>
        </table>
      </section>
    </>
  );
}

export default function Page() {
  return <StaffShell role="admin">{(s) => <Exports s={s} />}</StaffShell>;
}
