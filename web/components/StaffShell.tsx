"use client";
import Link from "next/link";
import { usePathname, useRouter } from "next/navigation";
import { useEffect, useState } from "react";
import { apiBlob } from "@/lib/api";
import { staff, type StaffSession } from "@/lib/session";
import { Icon, type IconName } from "./Icon";

const NAV: [string, IconName, string, string][] = [
  ["/equipe", "home", "Tableau de bord", "annotator|validator"],
  ["/equipe/annoter", "layers", "Annotations", "annotator"],
  ["/equipe/valider", "check", "Validations", "validator"],
  ["/equipe/textes", "text", "Textes proposés", "validator"],
  ["/equipe/exports", "download", "Exports", "admin"],
  ["/equipe/contributeurs", "users", "Contributeurs", "admin"],
  ["/equipe/quiz", "trophy", "Quiz & pièces", "admin"],
  ["/equipe/langues", "globe", "Langues & consignes audio", "admin"],
  ["/equipe/consignes", "quiz", "Phrases à faire dire", "admin"],
  ["/equipe/acces", "lock", "Équipe & accès", "admin"],
];

export function StaffShell({ children, role }: { children: (s: StaffSession) => React.ReactNode; role?: string }) {
  const router = useRouter();
  const path = usePathname();
  const [s, setS] = useState<StaffSession | null>(null);

  useEffect(() => {
    const cur = staff.get();
    if (!cur) router.replace("/equipe/connexion");
    else setS(cur);
  }, [router]);

  if (!s) return null;
  const allowed = (r: string) => r.split("|").some((x) => staff.has(x));
  const logout = () => {
    staff.set(null);
    router.replace("/equipe/connexion");
  };

  return (
    <div className="shell">
      <nav className="side" aria-label="Espace équipe">
        <div className="logo"><img src="/logo-echoguinee.png" alt="EchoGuinée" /></div>
        {NAV.filter(([, , , r]) => allowed(r)).map(([href, icon, label]) => (
          <Link key={href} href={href} className={path === href ? "active" : ""}><Icon name={icon} size={20} />{label}</Link>
        ))}
        <a href="/api/v1/docs" target="_blank" rel="noreferrer"><Icon name="file" size={20} />API (OpenAPI)</a>
        <button className="side-link" onClick={logout}><Icon name="logout" size={20} />Déconnexion</button>
        <div className="who">{s.user.username}<br /><small>{s.user.roles.join(", ")}</small></div>
      </nav>
      <main className="main">{role && !staff.has(role) ? <div className="error">Ton rôle ne permet pas d’accéder à cette page.</div> : children(s)}</main>
    </div>
  );
}

/** Lecteur pour un audio protégé (téléchargé avec le jeton, jamais d'URL publique). */
export function SecureAudio({ recId, token }: { recId: string; token: string }) {
  const [url, setUrl] = useState<string | null>(null);
  const [err, setErr] = useState(false);
  useEffect(() => {
    let u: string | null = null;
    setUrl(null);
    apiBlob(`/recordings/${recId}/audio`, token)
      .then((b) => {
        u = URL.createObjectURL(b);
        setUrl(u);
      })
      .catch(() => setErr(true));
    return () => {
      if (u) URL.revokeObjectURL(u);
    };
  }, [recId, token]);
  if (err) return <span className="small muted">Audio indisponible</span>;
  return url ? <audio controls src={url} style={{ width: "100%", maxWidth: 420 }} /> : <span className="small muted">Chargement…</span>;
}
