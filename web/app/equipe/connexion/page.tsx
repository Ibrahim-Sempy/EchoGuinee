"use client";
import { useRouter } from "next/navigation";
import { useState } from "react";
import { apiFetch, type User } from "@/lib/api";
import { staff } from "@/lib/session";

export default function Login() {
  const router = useRouter();
  const [username, setUsername] = useState("");
  const [password, setPassword] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    setBusy(true);
    setError(null);
    try {
      const r = await apiFetch<{ token: string; user: User }>("/auth/login", { method: "POST", body: JSON.stringify({ username, password }) });
      staff.set(r);
      router.push("/equipe");
    } catch (err) {
      setError(err instanceof Error ? err.message : "Connexion impossible.");
    } finally {
      setBusy(false);
    }
  };

  return (
    <main className="app" style={{ background: "var(--gray)" }}>
      <div className="container" style={{ marginTop: "8vh" }}>
        <form className="card stack" onSubmit={submit}>
          <img src="/logo-echoguinee.png" alt="EchoGuinée" className="brand-logo" />
          <h1 style={{ fontSize: 22 }} className="center">Espace équipe</h1>
          <p className="small muted center">Annotateurs, validateurs et administrateurs.</p>
          <label className="field">Identifiant<input autoComplete="username" value={username} onChange={(e) => setUsername(e.target.value)} required /></label>
          <label className="field">Mot de passe<input type="password" autoComplete="current-password" value={password} onChange={(e) => setPassword(e.target.value)} required /></label>
          {error && <div className="error">{error}</div>}
          <button className="btn navy block" disabled={busy}>{busy ? "Connexion…" : "Se connecter"}</button>
          <a href="/" className="small muted center">Retour à l’application citoyenne</a>
        </form>
      </div>
    </main>
  );
}
