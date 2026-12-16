"use client";
// Mon profil (équipe) : identité du compte, rôles, changement de mot de passe.
// Changer le mot de passe ferme les autres sessions ouvertes de ce compte.
import { useState } from "react";
import { StaffShell, roleLabel } from "@/components/StaffShell";
import { apiFetch, type User } from "@/lib/api";
import { staff, type StaffSession } from "@/lib/session";

const ROLE_INFO: Record<string, [string, string]> = {
  admin: ["Administrateur", "Gère les langues, les phrases, les quiz, l’équipe et les exports. Peut aussi annoter et valider."],
  validator: ["Validateur", "Écoute les enregistrements annotés par d’autres et les valide ou les renvoie."],
  annotator: ["Annotateur", "Écrit ce qui est dit et marque le début et la fin de la parole."],
};

function Profile({ s }: { s: StaffSession }) {
  const [f, setF] = useState({ current: "", next: "", confirm: "" });
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);

  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (f.next.length < 10) return setMsg({ ok: false, text: "Le nouveau mot de passe doit faire au moins 10 caractères." });
    if (f.next !== f.confirm) return setMsg({ ok: false, text: "La confirmation ne correspond pas au nouveau mot de passe." });
    setBusy(true);
    setMsg(null);
    try {
      const r = await apiFetch<{ token: string; user: User }>("/auth/me/password", {
        method: "PUT", token: s.token,
        body: JSON.stringify({ current_password: f.current, new_password: f.next }),
      });
      staff.set({ token: r.token, user: r.user });
      window.dispatchEvent(new Event("eg-staff"));
      setF({ current: "", next: "", confirm: "" });
      setMsg({ ok: true, text: "Mot de passe changé. Tes autres sessions ouvertes ont été fermées." });
    } catch (err) {
      setMsg({ ok: false, text: err instanceof Error ? err.message : "Erreur" });
    } finally {
      setBusy(false);
    }
  };

  return (
    <>
      <h1>Mon profil</h1>
      <div className="profile-grid">
        <section className="card">
          <div className="profile-head">
            <span className="tb-avatar big" aria-hidden="true">{(s.user.username || "EG").replace(/[^A-Za-z0-9]/g, "").slice(0, 2).toUpperCase()}</span>
            <div>
              <strong style={{ fontSize: 20 }}>{s.user.username}</strong>
              <div className="muted">{roleLabel(s.user.roles)}</div>
            </div>
          </div>
          <h3 style={{ marginTop: 18 }}>Mes rôles</h3>
          <ul className="role-list">
            {s.user.roles.map((r) => (
              <li key={r}><b>{ROLE_INFO[r]?.[0] || r}</b><span className="small muted">{ROLE_INFO[r]?.[1] || ""}</span></li>
            ))}
          </ul>
          <p className="small muted">Les rôles sont attribués par un administrateur dans « Équipe & accès ».</p>
        </section>
        <section className="card">
          <h3>Changer mon mot de passe</h3>
          <form onSubmit={submit}>
            <label className="field">Mot de passe actuel
              <input type="password" autoComplete="current-password" required value={f.current} onChange={(e) => setF({ ...f, current: e.target.value })} />
            </label>
            <label className="field">Nouveau mot de passe (10 caractères minimum)
              <input type="password" autoComplete="new-password" required minLength={10} value={f.next} onChange={(e) => setF({ ...f, next: e.target.value })} />
            </label>
            <label className="field">Confirmer le nouveau mot de passe
              <input type="password" autoComplete="new-password" required value={f.confirm} onChange={(e) => setF({ ...f, confirm: e.target.value })} />
            </label>
            {msg && <div className={msg.ok ? "success" : "error"} role="alert" style={{ marginBottom: 12 }}>{msg.text}</div>}
            <button className="btn primary" disabled={busy}>{busy ? "Enregistrement…" : "Changer le mot de passe"}</button>
          </form>
        </section>
      </div>
    </>
  );
}

export default function Page() {
  return <StaffShell>{(s) => <Profile s={s} />}</StaffShell>;
}
