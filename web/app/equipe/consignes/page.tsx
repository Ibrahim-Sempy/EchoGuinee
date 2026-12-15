"use client";
// Phrases à faire dire : création et activation des consignes d'élicitation, liées à une intention.
import { useCallback, useEffect, useState } from "react";
import { StaffShell } from "@/components/StaffShell";
import { apiFetch, type Intent } from "@/lib/api";
import type { StaffSession } from "@/lib/session";

type P = { id: number; kind: string; domain: string; text_ref: string; intent: string | null; params: Record<string, string>; is_active: boolean; image_id: number | null; recordings: number };
const KINDS: [string, string][] = [["sentence", "Phrase (module Voix)"], ["game", "Mission de jeu"], ["image", "Image"], ["free", "Libre"]];

function Prompts({ s }: { s: StaffSession }) {
  const [items, setItems] = useState<P[]>([]);
  const [intents, setIntents] = useState<Intent[]>([]);
  const [form, setForm] = useState({ kind: "sentence", domain: "telecom", text_ref: "", intent: "", params: {} as Record<string, string> });
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);
  const [filter, setFilter] = useState("all");

  const load = useCallback(() => {
    apiFetch<P[]>("/admin/prompts", { token: s.token }).then(setItems).catch((e) => setMsg({ ok: false, text: e.message }));
  }, [s.token]);
  useEffect(() => {
    load();
    apiFetch<Intent[]>("/intents").then(setIntents);
  }, [load]);

  const intent = intents.find((i) => i.code === form.intent);
  const toggle = async (p: P) => {
    await apiFetch(`/admin/prompts/${p.id}`, { method: "PATCH", token: s.token, body: JSON.stringify({ is_active: !p.is_active }) });
    load();
  };
  const create = async (e: React.FormEvent) => {
    e.preventDefault();
    const params = Object.fromEntries(Object.entries(form.params).filter(([, v]) => v.trim()));
    try {
      await apiFetch("/admin/prompts", { method: "POST", token: s.token, body: JSON.stringify({ ...form, intent: form.intent || null, params }) });
      setMsg({ ok: true, text: "Consigne créée : elle apparaît immédiatement dans l’application." });
      setForm({ ...form, text_ref: "", params: {} });
      load();
    } catch (err) {
      setMsg({ ok: false, text: err instanceof Error ? err.message : "Erreur" });
    }
  };

  const shown = items.filter((p) => filter === "all" || p.kind === filter);
  return (
    <>
      <h1>Phrases à faire dire</h1>
      <p className="muted">La phrase française est une <strong>référence de sens</strong> : le contributeur la dit avec ses propres mots, dans sa langue. Une consigne n’est jamais supprimée (traçabilité) : on la désactive.</p>
      {msg && <div className={msg.ok ? "success" : "error"} style={{ marginBottom: 12 }}>{msg.text}</div>}
      <form className="card stack" onSubmit={create} style={{ maxWidth: 900 }}>
        <h3>Nouvelle consigne</h3>
        <div className="row">
          <label className="field" style={{ flex: 1 }}>Type
            <select value={form.kind} onChange={(e) => setForm({ ...form, kind: e.target.value })}>{KINDS.map(([k, l]) => <option key={k} value={k}>{l}</option>)}</select>
          </label>
          <label className="field" style={{ flex: 1 }}>Domaine
            <select value={form.domain} onChange={(e) => setForm({ ...form, domain: e.target.value })}>
              {["telecom", "commerce", "sante", "agriculture", "transport", "ecole", "quotidien"].map((d) => <option key={d}>{d}</option>)}
            </select>
          </label>
          <label className="field" style={{ flex: 1 }}>Intention
            <select value={form.intent} onChange={(e) => setForm({ ...form, intent: e.target.value, params: {} })}>
              <option value="">Aucune</option>
              {intents.map((i) => <option key={i.code} value={i.code}>{i.code}</option>)}
            </select>
          </label>
        </div>
        <label className="field">Référence de sens<input value={form.text_ref} onChange={(e) => setForm({ ...form, text_ref: e.target.value })} placeholder="ex. Je veux acheter un pass Internet de 1 Go." required /></label>
        {intent && intent.parameters.length > 0 && (
          <div className="row">
            {intent.parameters.map((p) => (
              <label key={p} className="field" style={{ flex: 1 }}>Paramètre « {p} »
                <input value={form.params[p] || ""} onChange={(e) => setForm({ ...form, params: { ...form.params, [p]: e.target.value } })} />
              </label>
            ))}
          </div>
        )}
        <button className="btn primary" style={{ alignSelf: "flex-start" }}>Créer la consigne</button>
      </form>

      <section className="card" style={{ marginTop: 14, overflowX: "auto" }}>
        <div className="spread">
          <h3>Consignes ({items.filter((p) => p.is_active).length} actives)</h3>
          <div className="segmented">
            {[["all", "Toutes"], ...KINDS].map(([k, l]) => <button key={k} aria-pressed={filter === k} onClick={() => setFilter(k)}>{l.split(" (")[0]}</button>)}
          </div>
        </div>
        <table className="data">
          <thead><tr><th>#</th><th>Type</th><th>Référence de sens</th><th>Intention</th><th>Enregistrements</th><th>Active</th></tr></thead>
          <tbody>
            {shown.map((p) => (
              <tr key={p.id} style={{ opacity: p.is_active ? 1 : 0.5 }}>
                <td>{p.id}</td>
                <td><span className="badge neutral">{p.kind}</span> <span className="small muted">{p.domain}</span></td>
                <td>{p.text_ref}</td>
                <td>{p.intent ? <><code>{p.intent}</code>{Object.keys(p.params).length > 0 && <div className="small muted">{JSON.stringify(p.params)}</div>}</> : "—"}</td>
                <td>{p.recordings}</td>
                <td><button className={`btn small ${p.is_active ? "primary" : "outline"}`} onClick={() => toggle(p)}>{p.is_active ? "Active" : "Inactive"}</button></td>
              </tr>
            ))}
          </tbody>
        </table>
      </section>
    </>
  );
}

export default function Page() {
  return <StaffShell role="admin">{(s) => <Prompts s={s} />}</StaffShell>;
}
