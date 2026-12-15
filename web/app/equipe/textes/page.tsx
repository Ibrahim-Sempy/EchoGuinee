"use client";
// Relecture des propositions de texte (mots, proverbes, traductions…). Jamais ses propres propositions.
import { useCallback, useEffect, useState } from "react";
import { StaffShell } from "@/components/StaffShell";
import { apiFetch } from "@/lib/api";
import type { StaffSession } from "@/lib/session";

type T = { id: string; language: string; language_name: string; kind: string; text: string; source_text: string | null; image_id: number | null; created_at: string };

const KIND: Record<string, string> = {
  word: "Mot", phrase: "Phrase", synonym: "Synonyme", proverb: "Proverbe", spelling_variant: "Variante d’écriture",
  translation: "Traduction", expression: "Expression", image_description: "Description d’image",
};

function Texts({ s }: { s: StaffSession }) {
  const [items, setItems] = useState<T[]>([]);
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);
  const load = useCallback(() => {
    apiFetch<T[]>("/review/texts", { token: s.token }).then(setItems).catch((e) => setMsg({ ok: false, text: e.message }));
  }, [s.token]);
  useEffect(load, [load]);

  const decide = async (t: T, decision: "validated" | "rejected") => {
    try {
      await apiFetch(`/texts/${t.id}/review`, { method: "POST", token: s.token, body: JSON.stringify({ decision }) });
      setMsg({ ok: true, text: `« ${t.text.slice(0, 40)} » ${decision === "validated" ? "validé" : "rejeté"}.` });
      load();
    } catch (e) {
      setMsg({ ok: false, text: e instanceof Error ? e.message : "Erreur" });
    }
  };

  return (
    <>
      <h1>Textes proposés</h1>
      <p className="muted">{items.length} proposition(s) à relire. Une proposition validée rapporte 5 XP à son auteur ; elle ne devient pas pour autant une « traduction officielle ».</p>
      {msg && <div className={msg.ok ? "success" : "error"} style={{ marginBottom: 12 }}>{msg.text}</div>}
      <section className="card" style={{ overflowX: "auto" }}>
        <table className="data">
          <thead><tr><th>Langue</th><th>Type</th><th>Proposition</th><th>Texte d’origine / image</th><th>Reçu le</th><th /></tr></thead>
          <tbody>
            {items.map((t) => (
              <tr key={t.id}>
                <td>{t.language_name}</td>
                <td><span className="badge neutral">{KIND[t.kind] || t.kind}</span></td>
                <td style={{ fontWeight: 600, fontSize: 16 }}>{t.text}</td>
                <td className="muted">{t.source_text || (t.image_id ? <img src={`/api/v1/images/${t.image_id}`} alt="" style={{ width: 90, borderRadius: 6 }} /> : "—")}</td>
                <td className="small">{new Date(t.created_at).toLocaleDateString("fr-FR")}</td>
                <td style={{ whiteSpace: "nowrap" }}>
                  <button className="btn primary small" onClick={() => decide(t, "validated")}>Valider</button>{" "}
                  <button className="btn danger small" onClick={() => decide(t, "rejected")}>Rejeter</button>
                </td>
              </tr>
            ))}
            {items.length === 0 && <tr><td colSpan={6} className="muted">Rien à relire pour toi.</td></tr>}
          </tbody>
        </table>
      </section>
    </>
  );
}

export default function Page() {
  return <StaffShell role="validator">{(s) => <Texts s={s} />}</StaffShell>;
}
