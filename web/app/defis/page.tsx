"use client";
// Défis : objectifs collectifs réels (par langue et par région, agrégés et anonymes), ma progression et mes badges,
// classement des contributeurs (pseudonymes, adultes seulement) et parrainage.
import Link from "next/link";
import { useEffect, useState } from "react";
import { Icon } from "@/components/Icon";
import { TopBar } from "@/components/ui";
import { apiFetch } from "@/lib/api";
import { ensureDevice, session } from "@/lib/session";

type Community = {
  total_validated: number; national_target: number;
  languages: { iso_code: string; name: string; validated: number; target: number; open: boolean }[];
  regions: { region: string; validated: number }[]; regions_hidden: number; k_anonymity: number;
};
type Progress = {
  level: number; xp: number; coins: number; next_level_xp: number; xp_pending: number;
  validated_recordings: number; validated_texts: number;
  badges: { code: string; name: string; description: string; earned: boolean }[];
};

type Row = { rank: number; pseudonym: string; xp: number; level: number; me: boolean };
type Board = { top: Row[]; me: Row | null; total: number; note: string | null };
type Referral = {
  code: string; invited: number; confirmed: number; xp_earned: number; reward_xp: number; reward_coins: number;
  sponsor: string | null; rule: string;
};

export default function Challenges() {
  const [c, setC] = useState<Community | null>(null);
  const [p, setP] = useState<Progress | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [lang, setLang] = useState<string | null>(null);
  const [tab, setTab] = useState<"defis" | "classement" | "parrainage">("defis");
  const [board, setBoard] = useState<Board | null>(null);
  const [ref, setRef] = useState<Referral | null>(null);
  const [code, setCode] = useState("");
  const [refMsg, setRefMsg] = useState<{ ok: boolean; text: string } | null>(null);
  const [copied, setCopied] = useState(false);
  const [pseudo, setPseudo] = useState("");
  const [pseudoMsg, setPseudoMsg] = useState<{ ok: boolean; text: string } | null>(null);

  const savePseudo = async () => {
    try {
      const t = await ensureDevice();
      const u = await apiFetch<{ pseudonym: string }>("/auth/me/pseudonym", { method: "PUT", token: t, body: JSON.stringify({ pseudonym: pseudo }) });
      setPseudoMsg({ ok: true, text: `Pseudonyme enregistré : ${u.pseudonym}` });
      setPseudo("");
      apiFetch<Referral>("/me/referral", { token: t }).then(setRef).catch(() => undefined);
      apiFetch<Board>("/leaderboard", { token: t }).then(setBoard).catch(() => undefined);
    } catch (e) {
      setPseudoMsg({ ok: false, text: e instanceof Error ? e.message : "Erreur" });
    }
  };

  useEffect(() => {
    setLang(session.lang);
    apiFetch<Community>("/community/stats").then(setC).catch(() => setError("Connexion nécessaire pour voir les défis."));
    ensureDevice()
      .then((t) => {
        apiFetch<Progress>("/me/progress", { token: t }).then(setP).catch(() => undefined);
        apiFetch<Board>("/leaderboard", { token: t }).then(setBoard).catch(() => undefined);
        apiFetch<Referral>("/me/referral", { token: t }).then(setRef).catch(() => undefined);
      })
      .catch(() => undefined);
  }, []);

  const sendCode = async () => {
    if (!code.trim()) return;
    try {
      const r = await apiFetch<Referral>("/me/referral", { method: "POST", token: await ensureDevice(), body: JSON.stringify({ code }) });
      setRef(r);
      setRefMsg({ ok: true, text: `Merci ! ${r.sponsor} est ton parrain.` });
    } catch (e) {
      setRefMsg({ ok: false, text: e instanceof Error ? e.message : "Erreur" });
    }
  };
  const invite = async () => {
    if (!ref) return;
    const text = `Rejoins EchoGuinée et prête ta voix à nos langues ! Mon code de parrainage : ${ref.code}`;
    try {
      if (navigator.share) await navigator.share({ text });
      else {
        await navigator.clipboard.writeText(text);
        setCopied(true);
      }
    } catch {
      // partage annulé
    }
  };
  const rowView = (r: Row) => (
    <div className="item" key={r.pseudonym} style={r.me ? { borderColor: "var(--orange)", borderWidth: 2, background: "#fff6ec" } : undefined}>
      <strong>{r.rank}. {r.pseudonym}{r.me && " (moi)"}</strong><span>{r.xp} XP · niv. {r.level}</span>
    </div>
  );

  const mine = c?.languages.find((l) => l.iso_code === lang);
  const pct = (a: number, b: number) => Math.min(100, Math.round((a / Math.max(1, b)) * 100));

  return (
    <main className="app">
      <TopBar title="Défis" back="/accueil" />
      <div className="container stack">
        {error && <div className="error">{error}</div>}
        <div className="row" role="tablist" style={{ gap: 8, flexWrap: "wrap" }}>
          {([["defis", "Défis"], ["classement", "Classement"], ["parrainage", "Parrainage"]] as const).map(([k, l]) => (
            <button key={k} role="tab" aria-selected={tab === k} className={`btn ${tab === k ? "primary" : "outline"}`} onClick={() => setTab(k)}>{l}</button>
          ))}
        </div>

        {tab === "classement" && (
          <section className="card stack">
            <h2 style={{ fontSize: 18 }}>Classement des contributeurs</h2>
            {!board ? <p className="small muted">Classement indisponible (connexion ou serveur à mettre à jour).</p> : (
              <>
                <div className="small muted">{board.total} classé(s) · seuls les points validés comptent</div>
                {board.top.length === 0 && <p className="small muted">Personne n’est encore classé : le classement démarre à la première contribution validée.</p>}
                <div className="list">{board.top.map(rowView)}</div>
                {board.me && !board.top.some((r) => r.me) && <><div className="center muted">…</div><div className="list">{rowView(board.me)}</div></>}
                {board.note && <div className="notice small">{board.note}</div>}
              </>
            )}
            <p className="small muted">Seul ton pseudonyme aléatoire est affiché : jamais ton nom, ton âge, ta région ni ta voix. Les mineurs et les comptes de l’équipe ne sont pas classés.</p>
          </section>
        )}

        {tab === "parrainage" && (!ref ? <div className="card small muted">Parrainage indisponible (connexion ou serveur à mettre à jour).</div> : (
          <>
            <section style={{ background: "var(--navy)", color: "white", borderRadius: 14, padding: 20 }}>
              <div className="small" style={{ color: "#ffb35c", fontWeight: 700, letterSpacing: 1 }}>MON CODE DE PARRAINAGE</div>
              <div style={{ fontSize: 30, fontWeight: 800, letterSpacing: 3, margin: "6px 0", userSelect: "all" }}>{ref.code}</div>
              <p>Invite un proche : tu gagnes {ref.reward_xp} XP et {ref.reward_coins} EchoCoins quand sa première voix est validée.</p>
              <button className="btn primary block" onClick={invite}>{copied ? "Invitation copiée" : "Inviter un proche"}</button>
            </section>
            <section className="card stack">
              <h2 style={{ fontSize: 18 }}>Mon pseudonyme (= mon code)</h2>
              <p className="small muted">Il apparaît dans le classement. N’utilise pas ton vrai nom. 3 à 20 caractères : lettres, chiffres, _ ou -.</p>
              <div className="row" style={{ gap: 8 }}>
                <input value={pseudo} maxLength={20} onChange={(e) => setPseudo(e.target.value)} placeholder="Ex. Lion_de_Kankan" style={{ flex: 1 }} />
                <button className="btn navy" onClick={savePseudo} disabled={pseudo.trim().length < 3}>Changer</button>
              </div>
              {pseudoMsg && <div className={pseudoMsg.ok ? "success" : "error"}>{pseudoMsg.text}</div>}
            </section>
            <div className="kpis" style={{ gridTemplateColumns: "repeat(3, 1fr)" }}>
              <div className="kpi"><span>Invité(s)</span><b>{ref.invited}</b></div>
              <div className="kpi"><span>Voix validée(s)</span><b>{ref.confirmed}</b></div>
              <div className="kpi"><span>XP gagnés</span><b>{ref.xp_earned}</b></div>
            </div>
            <section className="card stack">
              <h2 style={{ fontSize: 18 }}>On m’a invité</h2>
              {ref.sponsor ? <strong>Ton parrain : {ref.sponsor}</strong> : (
                <>
                  <p className="small muted">{ref.rule}</p>
                  <label className="field">Code de mon parrain<input value={code} onChange={(e) => setCode(e.target.value.toUpperCase())} placeholder="Ex. UAB12CD" /></label>
                  <button className="btn primary" onClick={sendCode}>Valider le code</button>
                </>
              )}
              {refMsg && <div className={refMsg.ok ? "success" : "error"}>{refMsg.text}</div>}
            </section>
            <p className="small muted">Un seul parrain par personne, pas de parrainage de soi-même. La récompense arrive seulement après validation d’une vraie voix.</p>
          </>
        ))}

        {tab === "defis" && <>

        {mine && (
          <section style={{ background: "var(--navy)", color: "white", borderRadius: 14, padding: 20 }}>
            <div className="small" style={{ color: "#ffb35c", fontWeight: 700, letterSpacing: 1 }}>DÉFI DE TA LANGUE</div>
            <h2 style={{ color: "white", fontSize: 22, margin: "6px 0" }}>{mine.target} phrases validées en {mine.name}</h2>
            <div className="progress" style={{ background: "#22385a", height: 10, margin: "12px 0 8px" }}><div style={{ width: `${pct(mine.validated, mine.target)}%` }} /></div>
            <div className="spread small"><span>{mine.validated} validée{mine.validated > 1 ? "s" : ""}</span><span>{pct(mine.validated, mine.target)} %</span></div>
            <Link href="/enregistrer?mode=guided" className="btn primary block" style={{ marginTop: 14 }}><Icon name="mic" /> J’ajoute ma voix</Link>
          </section>
        )}

        {p && (
          <section className="card stack">
            <div className="spread">
              <div><div className="small muted">Mon niveau</div><strong style={{ fontSize: 22 }}>Niveau {p.level}</strong></div>
              <div style={{ textAlign: "right" }}><strong>{p.xp} XP</strong><div className="small muted">{p.coins} EchoCoins</div></div>
            </div>
            <div className="progress"><div style={{ width: `${pct(p.xp, p.next_level_xp)}%` }} /></div>
            <div className="small muted">{Math.max(0, p.next_level_xp - p.xp)} XP avant le niveau {p.level + 1}{p.xp_pending > 0 && ` · ${p.xp_pending} XP en attente de validation`}</div>
            <div className="modules" style={{ gridTemplateColumns: "1fr 1fr 1fr", gap: 8 }}>
              {p.badges.map((b) => (
                <div key={b.code} className="center" title={b.description} style={{ padding: 10, borderRadius: 12, border: "1px solid var(--line)", opacity: b.earned ? 1 : 0.4 }}>
                  <div style={{ color: b.earned ? "var(--orange)" : "var(--muted)" }}><Icon name="trophy" size={28} /></div>
                  <div className="small" style={{ fontWeight: 700 }}>{b.name}</div>
                  <div className="small muted" style={{ fontSize: 12 }}>{b.description}</div>
                </div>
              ))}
            </div>
          </section>
        )}

        {c && (
          <section className="card stack">
            <h2 style={{ fontSize: 18 }}>Toutes les langues</h2>
            <div className="small muted">Objectif national : {c.total_validated} / {c.national_target} phrases validées</div>
            {c.languages.filter((l) => l.open).map((l) => (
              <div key={l.iso_code} className="quota" style={{ gridTemplateColumns: "100px 1fr 64px", margin: "4px 0" }}>
                <span>{l.name}</span><div className="progress"><div style={{ width: `${pct(l.validated, l.target)}%` }} /></div><small>{l.validated}/{l.target}</small>
              </div>
            ))}
          </section>
        )}

        {c && (
          <section className="card stack">
            <h2 style={{ fontSize: 18 }}>Défi des régions</h2>
            {c.regions.length === 0 ? (
              <p className="small muted">Le classement apparaîtra dès qu’une région comptera au moins {c.k_anonymity} locuteurs validés.</p>
            ) : (
              <div className="list">
                {c.regions.map((r, i) => (
                  <div className="item" key={r.region}><strong>{i + 1}. {r.region}</strong><span>{r.validated} phrases</span></div>
                ))}
              </div>
            )}
            <p className="small muted">Classement collectif uniquement : aucune personne n’y apparaît. Une région n’est affichée qu’à partir de {c.k_anonymity} locuteurs, pour qu’on ne puisse reconnaître personne.</p>
          </section>
        )}

        <div className="notice small">Bientôt : défis des écoles, quartiers et communes. Les mineurs n’apparaissent jamais dans un classement public.</div>
        </>}
      </div>
    </main>
  );
}
