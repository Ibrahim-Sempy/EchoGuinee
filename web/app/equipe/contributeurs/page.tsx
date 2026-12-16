"use client";
// Contributeurs : pseudonymes seulement (aucune donnée personnelle). L'équipe peut remplacer un pseudonyme
// inapproprié par un pseudonyme aléatoire ; la personne garde ses contributions et ses points.
import { useCallback, useEffect, useState } from "react";
import { StaffShell } from "@/components/StaffShell";
import { apiFetch } from "@/lib/api";
import type { StaffSession } from "@/lib/session";

type C = {
  id: string; pseudonym: string; created_at: string; is_minor: boolean; is_active: boolean; xp: number; coins: number;
  recordings: number; validated: number; quiz_answers: number; pseudonym_changes: number;
};

function Contributors({ s }: { s: StaffSession }) {
  const [rows, setRows] = useState<C[] | null>(null);
  const [q, setQ] = useState("");
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);

  const load = useCallback((query: string) => {
    apiFetch<C[]>(`/admin/contributors?limit=200${query ? `&q=${encodeURIComponent(query)}` : ""}`, { token: s.token })
      .then(setRows).catch((e) => setMsg({ ok: false, text: e.message }));
  }, [s.token]);
  useEffect(() => load(""), [load]);

  const reset = async (c: C) => {
    if (!confirm(`Remplacer le pseudonyme « ${c.pseudonym} » par un pseudonyme aléatoire ?`)) return;
    try {
      const r = await apiFetch<{ pseudonym: string }>(`/admin/users/${c.id}/reset-pseudonym`, { method: "POST", token: s.token });
      setMsg({ ok: true, text: `« ${c.pseudonym} » remplacé par ${r.pseudonym}.` });
      load(q);
    } catch (e) {
      setMsg({ ok: false, text: e instanceof Error ? e.message : "Erreur" });
    }
  };

  return (
    <>
      <h1>Contributeurs</h1>
      <p className="muted">Les contributeurs choisissent leur pseudonyme (visible dans le classement et utilisé comme code de parrainage). Remplace ici tout pseudonyme inapproprié ou qui ressemble à un vrai nom complet : la personne garde ses contributions et ses points.</p>
      {msg && <div className={msg.ok ? "success" : "error"} style={{ marginBottom: 12 }}>{msg.text}</div>}
      <form className="row" style={{ marginBottom: 12, gap: 8 }} onSubmit={(e) => { e.preventDefault(); load(q); }}>
        <input placeholder="Chercher un pseudonyme" value={q} onChange={(e) => setQ(e.target.value)} style={{ maxWidth: 280 }} />
        <button className="btn navy">Chercher</button>
      </form>
      <section className="card">
        <table className="data">
          <thead><tr><th>Pseudonyme</th><th>Inscrit le</th><th>Voix (validées)</th><th>XP</th><th>Pièces</th><th>Quiz</th><th>Changements</th><th /></tr></thead>
          <tbody>
            {(rows || []).map((c) => (
              <tr key={c.id}>
                <td><strong>{c.pseudonym}</strong>{c.is_minor && <span className="badge neutral" style={{ marginLeft: 6 }}>mineur</span>}</td>
                <td>{new Date(c.created_at).toLocaleDateString("fr-FR")}</td>
                <td>{c.recordings} ({c.validated})</td>
                <td>{c.xp}</td>
                <td>{c.coins}</td>
                <td>{c.quiz_answers}</td>
                <td>{c.pseudonym_changes}</td>
                <td><button className="btn outline" onClick={() => reset(c)}>Réinitialiser le pseudonyme</button></td>
              </tr>
            ))}
            {rows && rows.length === 0 && <tr><td colSpan={8} className="muted">Aucun contributeur.</td></tr>}
            {!rows && <tr><td colSpan={8} className="muted">Chargement…</td></tr>}
          </tbody>
        </table>
      </section>
    </>
  );
}

export default function Page() {
  return <StaffShell role="admin">{(s) => <Contributors s={s} />}</StaffShell>;
}
