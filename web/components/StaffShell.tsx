"use client";
// Cadre de l'espace équipe : barre latérale verticale (navigation) + barre du haut
// (état réseau, recherche Ctrl K, aide, notifications réelles, menu du compte : profil, déconnexion).
// Chaque bouton fait vraiment quelque chose : aucun élément décoratif simulé.
import Link from "next/link";
import { usePathname, useRouter } from "next/navigation";
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { apiBlob, apiFetch } from "@/lib/api";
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
const ROLE_FR: Record<string, string> = { admin: "Administrateur", validator: "Validateur", annotator: "Annotateur" };
export const roleLabel = (roles: string[]) =>
  ROLE_FR[["admin", "validator", "annotator"].find((r) => roles.includes(r)) || ""] || "Équipe";

type Summary = { to_annotate: number; to_validate_for_me: number; blocked_own_work: number };
type Panel = "help" | "bell" | "user" | null;

export function StaffShell({ children, role }: { children: (s: StaffSession) => React.ReactNode; role?: string }) {
  const router = useRouter();
  const path = usePathname();
  const [s, setS] = useState<StaffSession | null>(null);
  const [online, setOnline] = useState(true);
  const [panel, setPanel] = useState<Panel>(null);
  const [search, setSearch] = useState(false);
  const [summary, setSummary] = useState<Summary | null>(null);
  const bar = useRef<HTMLDivElement>(null);

  useEffect(() => {
    const cur = staff.get();
    if (!cur) router.replace("/equipe/connexion");
    else setS(cur);
    // Après un changement de mot de passe, la page profil signale le nouveau jeton.
    const fresh = () => { const n = staff.get(); if (n) setS(n); };
    window.addEventListener("eg-staff", fresh);
    return () => window.removeEventListener("eg-staff", fresh);
  }, [router]);

  // État réseau réel du navigateur
  useEffect(() => {
    const up = () => setOnline(navigator.onLine);
    up();
    window.addEventListener("online", up);
    window.addEventListener("offline", up);
    return () => { window.removeEventListener("online", up); window.removeEventListener("offline", up); };
  }, []);

  // Notifications : ce qui attend vraiment l'équipe (mêmes chiffres que la page Validations)
  const canReview = !!s && (staff.has("annotator") || staff.has("validator"));
  const loadSummary = useCallback(() => {
    if (!s || !canReview) return;
    apiFetch<Summary>("/review/summary", { token: s.token }).then(setSummary).catch(() => undefined);
  }, [s, canReview]);
  useEffect(() => {
    loadSummary();
    const t = window.setInterval(loadSummary, 60_000);
    return () => window.clearInterval(t);
  }, [loadSummary, path]);

  // Ctrl K / ⌘K : recherche ; Échap : ferme ; clic à l'extérieur : ferme les menus
  useEffect(() => {
    const key = (e: KeyboardEvent) => {
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "k") { e.preventDefault(); setPanel(null); setSearch((v) => !v); }
      if (e.key === "Escape") { setSearch(false); setPanel(null); }
    };
    const click = (e: MouseEvent) => { if (bar.current && !bar.current.contains(e.target as Node)) setPanel(null); };
    window.addEventListener("keydown", key);
    document.addEventListener("mousedown", click);
    return () => { window.removeEventListener("keydown", key); document.removeEventListener("mousedown", click); };
  }, []);
  useEffect(() => { setPanel(null); setSearch(false); }, [path]);

  const allowed = (r: string) => r.split("|").some((x) => staff.has(x));
  const nav = useMemo(() => (s ? NAV.filter(([, , , r]) => allowed(r)) : []), [s]); // eslint-disable-line react-hooks/exhaustive-deps
  if (!s) return null;

  const logout = () => {
    staff.set(null);
    router.replace("/equipe/connexion");
  };
  const title = path === "/equipe/profil" ? "Mon profil" : NAV.find(([h]) => h === path)?.[2] || "Administration";
  const toAnnotate = staff.has("annotator") ? summary?.to_annotate ?? 0 : 0;
  const toValidate = staff.has("validator") ? summary?.to_validate_for_me ?? 0 : 0;
  const pending = toAnnotate + toValidate;
  const initials = s.user.username ? s.user.username.replace(/[^A-Za-z0-9]/g, "").slice(0, 2).toUpperCase() || "EG" : "EG";
  const toggle = (p: Panel) => setPanel((cur) => (cur === p ? null : p));

  return (
    <div className="shell">
      <nav className="side" aria-label="Espace équipe">
        <div className="logo"><img src="/logo-echoguinee.png" alt="EchoGuinée" /></div>
        {nav.map(([href, icon, label]) => (
          <Link key={href} href={href} className={path === href ? "active" : ""}><Icon name={icon} size={20} />{label}</Link>
        ))}
        <a href="/api/v1/docs" target="_blank" rel="noreferrer"><Icon name="file" size={20} />API (OpenAPI)</a>
      </nav>
      <div className="staff-col">
        <header className="topbar" ref={bar}>
          <h2 className="tb-title">{title}</h2>
          <div className="tb-tools">
            <span className={`tb-net ${online ? "on" : "off"}`} role="status">
              <i aria-hidden="true" />{online ? "En ligne" : "Hors ligne"}
            </span>
            <button className="tb-search" onClick={() => { setPanel(null); setSearch(true); }} aria-label="Rechercher une page (Ctrl K)">
              <Icon name="search" size={18} /><span>Rechercher</span><kbd>Ctrl K</kbd>
            </button>
            <div className="tb-pop">
              <button className="tb-icon" aria-label="Aide" aria-expanded={panel === "help"} onClick={() => toggle("help")}><Icon name="help" size={20} /></button>
              {panel === "help" && (
                <div className="tb-menu wide" role="dialog" aria-label="Aide">
                  <strong>Comment ça marche</strong>
                  <ol className="small">
                    <li><b>Annoter</b> : écrire ce qui est dit, marquer début et fin de la parole.</li>
                    <li><b>Valider</b> : une <i>autre</i> personne écoute et confirme. On ne valide jamais son propre travail.</li>
                    <li><b>Exporter</b> : seules les voix validées partent dans le corpus officiel.</li>
                  </ol>
                  <p className="small muted">Raccourci : <kbd>Ctrl K</kbd> pour aller à n’importe quelle page.</p>
                  <a className="small" href="/api/v1/docs" target="_blank" rel="noreferrer">Documentation de l’API</a>
                </div>
              )}
            </div>
            {canReview && (
              <div className="tb-pop">
                <button className="tb-icon" aria-label={`Notifications : ${pending} en attente`} aria-expanded={panel === "bell"} onClick={() => { loadSummary(); toggle("bell"); }}>
                  <Icon name="bell" size={20} />
                  {pending > 0 && <b className="tb-badge">{pending > 99 ? "99+" : pending}</b>}
                </button>
                {panel === "bell" && (
                  <div className="tb-menu" role="dialog" aria-label="Notifications">
                    <strong>À traiter</strong>
                    {pending === 0 && <p className="small muted">Rien en attente pour toi. Bravo !</p>}
                    {toAnnotate > 0 && <Link href="/equipe/annoter" className="tb-item"><Icon name="layers" size={18} />{toAnnotate} enregistrement(s) à annoter</Link>}
                    {toValidate > 0 && <Link href="/equipe/valider" className="tb-item"><Icon name="check" size={18} />{toValidate} enregistrement(s) à valider</Link>}
                    {!!summary?.blocked_own_work && <p className="small muted">{summary.blocked_own_work} annoté(s) par toi : à faire valider par une autre personne.</p>}
                  </div>
                )}
              </div>
            )}
            <div className="tb-pop">
              <button className="tb-user" aria-label="Mon compte" aria-expanded={panel === "user"} onClick={() => toggle("user")}>
                <span className="tb-avatar" aria-hidden="true">{initials}</span>
                <span className="tb-who"><b>{s.user.username}</b><small>{roleLabel(s.user.roles)}</small></span>
                <Icon name="chevron" size={18} />
              </button>
              {panel === "user" && (
                <div className="tb-menu" role="menu">
                  <div className="small muted" style={{ padding: "2px 4px 8px" }}>Rôles : {s.user.roles.map((r) => ROLE_FR[r] || r).join(", ")}</div>
                  <Link href="/equipe/profil" className="tb-item" role="menuitem"><Icon name="users" size={18} />Mon profil</Link>
                  <button className="tb-item danger" role="menuitem" onClick={logout}><Icon name="logout" size={18} />Déconnexion</button>
                </div>
              )}
            </div>
          </div>
        </header>
        <main className="main">{role && !staff.has(role) ? <div className="error">Ton rôle ne permet pas d’accéder à cette page.</div> : children(s)}</main>
      </div>
      {search && <SearchPalette items={[...nav.map(([h, i, l]) => [h, i, l] as [string, IconName, string]), ["/equipe/profil", "users", "Mon profil"]]} onClose={() => setSearch(false)} onGo={(h) => { setSearch(false); router.push(h); }} />}
    </div>
  );
}

function SearchPalette({ items, onClose, onGo }: { items: [string, IconName, string][]; onClose: () => void; onGo: (href: string) => void }) {
  const [q, setQ] = useState("");
  const [sel, setSel] = useState(0);
  const norm = (t: string) => t.normalize("NFD").replace(/[̀-ͯ]/g, "").toLowerCase();
  const found = items.filter(([, , l]) => norm(l).includes(norm(q)));
  return (
    <div className="palette-bg" onMouseDown={onClose}>
      <div className="palette" role="dialog" aria-label="Rechercher une page" onMouseDown={(e) => e.stopPropagation()}>
        <div className="palette-in">
          <Icon name="search" size={20} />
          <input autoFocus placeholder="Aller à… (ex. valider, exports)" value={q}
            onChange={(e) => { setQ(e.target.value); setSel(0); }}
            onKeyDown={(e) => {
              if (e.key === "ArrowDown") { e.preventDefault(); setSel((v) => Math.min(v + 1, found.length - 1)); }
              if (e.key === "ArrowUp") { e.preventDefault(); setSel((v) => Math.max(v - 1, 0)); }
              if (e.key === "Enter" && found[sel]) onGo(found[sel][0]);
            }} />
          <kbd>Échap</kbd>
        </div>
        <ul>
          {found.map(([h, i, l], k) => (
            <li key={h}><button className={k === sel ? "on" : ""} onMouseEnter={() => setSel(k)} onClick={() => onGo(h)}><Icon name={i} size={18} />{l}</button></li>
          ))}
          {found.length === 0 && <li className="small muted" style={{ padding: 12 }}>Aucune page ne correspond.</li>}
        </ul>
      </div>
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
