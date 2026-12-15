"use client";
// Équipe & accès : comptes équipe (rôles, activation) et clés API partenaires.
import { useCallback, useEffect, useState } from "react";
import { StaffShell } from "@/components/StaffShell";
import { apiFetch } from "@/lib/api";
import type { StaffSession } from "@/lib/session";

type Staff = { id: string; username: string; roles: string[]; is_active: boolean; created_at: string; annotations: number; validations: number };
type Key = { id: number; label: string; scopes: string[]; created_at: string; last_used_at: string | null; revoked_at: string | null };
const ROLES: [string, string][] = [["annotator", "Annotateur"], ["validator", "Validateur"], ["admin", "Administrateur"]];

function Access({ s }: { s: StaffSession }) {
  const [staff, setStaff] = useState<Staff[]>([]);
  const [keys, setKeys] = useState<Key[]>([]);
  const [form, setForm] = useState({ username: "", password: "", roles: ["annotator"] as string[] });
  const [label, setLabel] = useState("");
  const [newKey, setNewKey] = useState<string | null>(null);
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);

  const load = useCallback(() => {
    apiFetch<Staff[]>("/admin/staff", { token: s.token }).then(setStaff).catch((e) => setMsg({ ok: false, text: e.message }));
    apiFetch<Key[]>("/admin/partner-keys", { token: s.token }).then(setKeys).catch(() => undefined);
  }, [s.token]);
  useEffect(load, [load]);

  const run = async (fn: () => Promise<unknown>, ok: string) => {
    try {
      await fn();
      setMsg({ ok: true, text: ok });
      load();
    } catch (e) {
      setMsg({ ok: false, text: e instanceof Error ? e.message : "Erreur" });
    }
  };

  const toggleRole = (u: Staff, r: string) => {
    const roles = u.roles.includes(r) ? u.roles.filter((x) => x !== r) : [...u.roles, r];
    if (!roles.length) return setMsg({ ok: false, text: "Un compte doit garder au moins un rôle." });
    run(() => apiFetch(`/admin/staff/${u.id}`, { method: "PATCH", token: s.token, body: JSON.stringify({ roles }) }), `Rôles de ${u.username} mis à jour.`);
  };

  const createStaff = (e: React.FormEvent) => {
    e.preventDefault();
    run(async () => {
      await apiFetch("/admin/staff", { method: "POST", token: s.token, body: JSON.stringify(form) });
      setForm({ username: "", password: "", roles: ["annotator"] });
    }, `Compte ${form.username} créé. Transmets-lui son mot de passe en main propre.`);
  };

  const createKey = (e: React.FormEvent) => {
    e.preventDefault();
    run(async () => {
      const r = await apiFetch<{ api_key: string }>("/admin/partner-keys", { method: "POST", token: s.token, body: JSON.stringify({ label }) });
      setNewKey(r.api_key);
      setLabel("");
    }, "Clé créée : copie-la maintenant, elle ne sera plus jamais affichée.");
  };

  return (
    <>
      <h1>Équipe & accès</h1>
      <p className="muted">Les contributeurs n’ont pas de compte : ils sont anonymes. Ici, seulement l’équipe (annotation, validation, administration) et les partenaires.</p>
      {msg && <div className={msg.ok ? "success" : "error"} style={{ marginBottom: 12 }}>{msg.text}</div>}

      <section className="card" style={{ overflowX: "auto" }}>
        <h3>Comptes équipe</h3>
        <table className="data">
          <thead><tr><th>Identifiant</th><th>Rôles</th><th>Annotations</th><th>Validations</th><th>Statut</th></tr></thead>
          <tbody>
            {staff.map((u) => (
              <tr key={u.id} style={{ opacity: u.is_active ? 1 : 0.55 }}>
                <td><strong>{u.username}</strong>{u.username === s.user.username && <span className="small muted"> (toi)</span>}</td>
                <td className="segmented">
                  {ROLES.map(([r, l]) => <button key={r} aria-pressed={u.roles.includes(r)} onClick={() => toggleRole(u, r)} style={{ minHeight: 34, padding: "4px 10px", fontSize: 13 }}>{l}</button>)}
                </td>
                <td>{u.annotations}</td>
                <td>{u.validations}</td>
                <td>
                  <button className={`btn small ${u.is_active ? "outline" : "primary"}`}
                    onClick={() => run(() => apiFetch(`/admin/staff/${u.id}`, { method: "PATCH", token: s.token, body: JSON.stringify({ is_active: !u.is_active }) }), u.is_active ? `${u.username} désactivé (sessions fermées).` : `${u.username} réactivé.`)}>
                    {u.is_active ? "Désactiver" : "Réactiver"}
                  </button>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
        <form className="row" style={{ marginTop: 14, alignItems: "flex-end" }} onSubmit={createStaff}>
          <label className="field" style={{ margin: 0 }}>Identifiant<input value={form.username} onChange={(e) => setForm({ ...form, username: e.target.value })} minLength={3} required /></label>
          <label className="field" style={{ margin: 0 }}>Mot de passe (10 caractères min.)<input type="text" value={form.password} onChange={(e) => setForm({ ...form, password: e.target.value })} minLength={10} required autoComplete="new-password" /></label>
          <div className="segmented">
            {ROLES.map(([r, l]) => (
              <button type="button" key={r} aria-pressed={form.roles.includes(r)}
                onClick={() => setForm({ ...form, roles: form.roles.includes(r) ? form.roles.filter((x) => x !== r) : [...form.roles, r] })}>{l}</button>
            ))}
          </div>
          <button className="btn navy" disabled={!form.roles.length}>Créer le compte</button>
        </form>
      </section>

      <section className="card" style={{ marginTop: 14, overflowX: "auto" }}>
        <h3>Clés API partenaires</h3>
        <p className="small muted">Accès en lecture seule aux expressions <strong>validées</strong> dont le consentement autorise l’usage « services numériques ». Aucune donnée de locuteur n’est exposée.</p>
        {newKey && (
          <div className="notice" style={{ marginBottom: 12 }}>
            <strong>Nouvelle clé (affichée une seule fois) :</strong>
            <pre className="code" style={{ userSelect: "all" }}>{newKey}</pre>
            <pre className="code">{`curl -H "X-API-Key: ${newKey}" \\\n  "${typeof window !== "undefined" ? window.location.origin : ""}/api/v1/partner/v1/intents/ACHAT_PASS_INTERNET/expressions?lang=fuf"`}</pre>
          </div>
        )}
        <table className="data">
          <thead><tr><th>Partenaire</th><th>Portées</th><th>Créée</th><th>Dernière utilisation</th><th /></tr></thead>
          <tbody>
            {keys.map((k) => (
              <tr key={k.id} style={{ opacity: k.revoked_at ? 0.5 : 1 }}>
                <td><strong>{k.label}</strong></td>
                <td><code className="small">{k.scopes.join(", ")}</code></td>
                <td className="small">{new Date(k.created_at).toLocaleDateString("fr-FR")}</td>
                <td className="small">{k.last_used_at ? new Date(k.last_used_at).toLocaleString("fr-FR") : "jamais"}</td>
                <td>{k.revoked_at ? <span className="badge rejected">Révoquée</span> : (
                  <button className="btn danger small" onClick={() => confirm(`Révoquer la clé « ${k.label} » ?`) && run(() => apiFetch(`/admin/partner-keys/${k.id}`, { method: "DELETE", token: s.token }), "Clé révoquée.")}>Révoquer</button>
                )}</td>
              </tr>
            ))}
            {keys.length === 0 && <tr><td colSpan={5} className="muted">Aucune clé.</td></tr>}
          </tbody>
        </table>
        <form className="row" style={{ marginTop: 14, alignItems: "flex-end" }} onSubmit={createKey}>
          <label className="field" style={{ margin: 0 }}>Nom du partenaire<input value={label} onChange={(e) => setLabel(e.target.value)} placeholder="ex. Opérateur télécom — pilote" minLength={2} required /></label>
          <button className="btn navy">Créer une clé</button>
        </form>
      </section>
    </>
  );
}

export default function Page() {
  return <StaffShell role="admin">{(s) => <Access s={s} />}</StaffShell>;
}
