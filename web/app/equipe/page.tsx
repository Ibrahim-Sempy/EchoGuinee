"use client";
// Écran 5 — Tableau de bord : données réelles de la base (aucun chiffre fictif).
import { useEffect, useState } from "react";
import { Icon, type IconName } from "@/components/Icon";
import { SecureAudio, StaffShell } from "@/components/StaffShell";
import { Badge, fmt } from "@/components/ui";
import Link from "next/link";
import { apiFetch, STATUS_LABEL, type RecordingOut } from "@/lib/api";
import { staff, type StaffSession } from "@/lib/session";

type Stats = {
  recordings: number; speakers: number; validated: number; pending_annotation: number; annotated: number;
  rejected: number; withdrawn: number; validated_minutes: number; languages_active: number;
  texts_proposed: number; texts_validated: number;
  per_language: { iso_code: string; name: string; collected: number; validated: number; target: number }[];
};

function Donut({ parts }: { parts: [number, string][] }) {
  const total = parts.reduce((a, [v]) => a + v, 0) || 1;
  const r = 52, c = 2 * Math.PI * r;
  let off = 0;
  return (
    <svg width="140" height="140" viewBox="0 0 140 140" role="img" aria-label="Répartition des statuts">
      <circle cx="70" cy="70" r={r} fill="none" stroke="#e8edf3" strokeWidth="16" />
      {parts.map(([v, color], i) => {
        const len = (v / total) * c;
        const el = <circle key={i} cx="70" cy="70" r={r} fill="none" stroke={color} strokeWidth="16" strokeDasharray={`${len} ${c - len}`} strokeDashoffset={-off} transform="rotate(-90 70 70)" />;
        off += len;
        return el;
      })}
      <text x="70" y="68" textAnchor="middle" fontSize="24" fontWeight="800" fill="#0B1F3B">{Math.round((parts[0][0] / total) * 100)} %</text>
      <text x="70" y="88" textAnchor="middle" fontSize="12" fill="#5b6b80">validés</text>
    </svg>
  );
}

function Dashboard({ s }: { s: StaffSession }) {
  const [stats, setStats] = useState<Stats | null>(null);
  const [recent, setRecent] = useState<RecordingOut[]>([]);
  const [open, setOpen] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [com, setCom] = useState<{ ranked: number; top: { rank: number; pseudonym: string; xp: number; level: number }[];
    referrals: number; referrals_confirmed: number; sponsors: number } | null>(null);

  useEffect(() => {
    apiFetch<Stats>("/admin/stats", { token: s.token }).then(setStats).catch((e) => setError(e.message));
    apiFetch<RecordingOut[]>("/admin/recordings?limit=15", { token: s.token }).then(setRecent).catch(() => undefined);
    if (staff.has("admin")) apiFetch<typeof com>("/admin/community", { token: s.token }).then(setCom).catch(() => undefined);
  }, [s.token]);

  if (error) return <div className="error">{error}</div>;
  if (!stats) return <p className="muted">Chargement…</p>;
  const pending = stats.pending_annotation + stats.annotated;
  const langName = Object.fromEntries(stats.per_language.map((l) => [l.iso_code, l.name]));

  return (
    <>
      <h1>Tableau de bord</h1>
      <p className="muted">Suivi de la collecte et de la validation — données réelles de la plateforme.</p>
      {/* Cartes compactes : icône, chiffre, libellé ; celles du haut ouvrent la file correspondante. */}
      <div className="kpis" style={{ marginBottom: 0 }}>
        {staff.has("annotator") && <Kpi href="/equipe/annoter" icon="layers" value={stats.pending_annotation} label="À annoter" hot={stats.pending_annotation > 0} />}
        {staff.has("validator") && <Kpi href="/equipe/valider" icon="check" value={stats.annotated} label="À valider" hot={stats.annotated > 0} />}
        {staff.has("validator") && <Kpi href="/equipe/textes" icon="text" value={stats.texts_proposed} label={`Textes à relire · ${stats.texts_validated} validés`} hot={stats.texts_proposed > 0} />}
        {staff.has("admin") && <Kpi href="/equipe/exports" icon="download" value={stats.validated} label="Prêts à exporter" />}
      </div>
      <div className="kpis">
        <Kpi icon="mic" value={stats.recordings} label="Enregistrements" />
        <Kpi icon="users" value={stats.speakers} label="Locuteurs" />
        <Kpi icon="check" value={stats.validated} label={`Validés · ${stats.validated_minutes.toLocaleString("fr-FR")} min`} good />
        <Kpi icon="globe" value={stats.languages_active} label="Langues actives" />
      </div>
      <div className="grid2 stretch">
        <section className="card">
          <h3>Progression des quotas par langue</h3>
          {stats.per_language.map((l) => (
            <div className="quota" key={l.iso_code}>
              <span>{l.name}</span>
              <div className="progress"><div style={{ width: `${Math.min(100, (l.validated / Math.max(1, l.target)) * 100)}%` }} /></div>
              <small>{l.validated} / {l.target}</small>
            </div>
          ))}
          <p className="small muted">Barre : enregistrements validés par rapport à l’objectif.</p>
        </section>
        <section className="card fill">
          <h3>Statut des contributions</h3>
          <div className="donut">
            <Donut parts={[[stats.validated, "#0B1F3B"], [pending, "#F57C00"], [stats.rejected, "#c9d3de"]]} />
            <div className="legend">
              <span><i style={{ background: "#0B1F3B" }} />Validés : {stats.validated}</span>
              <span><i style={{ background: "#F57C00" }} />En attente : {pending}</span>
              <span><i style={{ background: "#c9d3de" }} />Rejetés : {stats.rejected}</span>
              <span title="Consentement retiré : audios supprimés, hors du graphique"><i className="hollow" />Retirés : {stats.withdrawn}</span>
            </div>
          </div>
        </section>
      </div>
      <section className="card" style={{ marginTop: 14, overflowX: "auto" }}>
        <h3>Contributions récentes</h3>
        <table className="data">
          <thead><tr><th>ID</th><th>Langue</th><th>Phrase de référence</th><th>Durée</th><th>Statut</th><th>Écoute</th></tr></thead>
          <tbody>
            {recent.map((r) => (
              <tr key={r.id}>
                <td>{r.code}</td>
                <td>{langName[r.language] || r.language} <span className="small muted">{r.language}</span></td>
                <td>{r.prompt_text || "—"}</td>
                <td>{fmt(r.duration_s)}</td>
                <td><Badge status={r.status} label={STATUS_LABEL[r.status]} /></td>
                <td>{r.status === "withdrawn" ? "—" : open === r.id ? <SecureAudio recId={r.id} token={s.token} /> : <button className="iconbtn" style={{ width: 36, height: 36 }} aria-label="Écouter" onClick={() => setOpen(r.id)}><Icon name="play" size={18} /></button>}</td>
              </tr>
            ))}
            {recent.length === 0 && <tr><td colSpan={6} className="muted">Aucune contribution pour l’instant.</td></tr>}
          </tbody>
        </table>
      </section>
      {com && (
        <div className="grid2 stretch" style={{ marginTop: 16 }}>
          <section className="card">
            <h3>Classement des contributeurs</h3>
            <p className="small muted">{com.ranked} classé(s) · pseudonymes seulement · mineurs et équipe exclus · XP confirmés après validation.</p>
            <table className="data">
              <thead><tr><th>#</th><th>Pseudonyme</th><th>XP</th><th>Niveau</th></tr></thead>
              <tbody>
                {com.top.map((r) => <tr key={r.pseudonym}><td>{r.rank}</td><td>{r.pseudonym}</td><td>{r.xp}</td><td>{r.level}</td></tr>)}
                {com.top.length === 0 && <tr><td colSpan={4} className="muted">Personne n’est encore classé : il faut d’abord valider des contributions.</td></tr>}
              </tbody>
            </table>
          </section>
          <section className="card">
            <h3>Parrainage</h3>
            <div className="kpis" style={{ gridTemplateColumns: "repeat(3, 1fr)" }}>
              <div className="kpi"><span>Filleuls inscrits</span><b>{com.referrals}</b></div>
              <div className="kpi"><span>1re voix validée</span><b>{com.referrals_confirmed}</b></div>
              <div className="kpi"><span>Parrains</span><b>{com.sponsors}</b></div>
            </div>
            <p className="small muted" style={{ marginTop: 10 }}>Le code de parrainage est le pseudonyme du parrain. Il gagne 50 XP et 5 EchoCoins seulement quand la première voix de son filleul est validée : s’inscrire ne rapporte rien.</p>
          </section>
        </div>
      )}
    </>
  );
}

export default function Page() {
  return <StaffShell>{(s) => <Dashboard s={s} />}</StaffShell>;
}

function Kpi({ icon, value, label, href, hot, good }: { icon: IconName; value: number; label: string; href?: string; hot?: boolean; good?: boolean }) {
  const body = (
    <>
      <span className="kpi-ico"><Icon name={icon} size={20} /></span>
      <span className="kpi-txt"><b style={good ? { color: "var(--green)" } : undefined}>{value.toLocaleString("fr-FR")}</b><span>{label}</span></span>
      {href && <span className="kpi-go" aria-hidden="true">→</span>}
    </>
  );
  return href
    ? <Link href={href} className={`kpi row${hot ? " hot" : ""}`}>{body}</Link>
    : <div className="kpi row">{body}</div>;
}
