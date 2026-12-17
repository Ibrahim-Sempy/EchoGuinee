"use client";
// Écran 2 — Consentement éclairé, granulaire et traçable, avec code de retrait.
import { useRouter, useSearchParams } from "next/navigation";
import { Suspense, useEffect, useState } from "react";
import { Icon } from "@/components/Icon";
import { AudioHint, TopBar } from "@/components/ui";
import { apiFetch, type ConsentOut } from "@/lib/api";
import { ensureDevice, session } from "@/lib/session";

type Doc = { version: string; title: string; body: string };

const USES: [string, string][] = [
  ["research", "Recherche sur les langues guinéennes"],
  ["products", "Création de services numériques dans nos langues (ex. commandes vocales)"],
  ["education", "Éducation et apprentissage des langues"],
];

function Consent() {
  const router = useRouter();
  const next = useSearchParams().get("next") || "/enregistrer?mode=guided";
  const [doc, setDoc] = useState<Doc | null>(null);
  const [voluntary, setVoluntary] = useState(false);
  const [adult, setAdult] = useState(false);
  const [uses, setUses] = useState<string[]>([]);
  const [code, setCode] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    apiFetch<Doc>("/consent/current").then(setDoc).catch((e) => setError(e.message || "Connexion nécessaire pour lire le consentement."));
  }, []);

  const toggle = (u: string) => setUses((s) => (s.includes(u) ? s.filter((x) => x !== u) : [...s, u]));
  // Au moins un usage de base ; la publication ouverte (CC BY 4.0) est une case à part, facultative.
  const canAccept = doc && voluntary && adult && uses.some((u) => u !== "public_cc_by");

  const accept = async () => {
    if (!doc) return;
    setBusy(true);
    setError(null);
    try {
      const token = await ensureDevice();
      const c = await apiFetch<ConsentOut>("/consents", {
        method: "POST",
        token,
        body: JSON.stringify({ document_version: doc.version, uses, adult_confirmed: adult, method: "checkbox", client: "web" }),
      });
      session.consent = { id: c.id, version: c.document_version, uses: c.uses, code: c.withdrawal_code!, granted_at: c.granted_at };
      setCode(c.withdrawal_code);
    } catch (e) {
      setError(e instanceof Error ? e.message : "Erreur inconnue.");
    } finally {
      setBusy(false);
    }
  };

  if (code) {
    return (
      <main className="app">
        <TopBar title="Consentement" />
        <div className="container stack center">
          <div style={{ color: "var(--green)" }}><Icon name="shield" size={64} /></div>
          <h1>Merci !</h1>
          <p>Voici ton <strong>code de retrait</strong>. Il te permet de supprimer tes enregistrements à tout moment.</p>
          <div className="panel" style={{ fontSize: 30, fontWeight: 800, letterSpacing: 2 }}>{code}</div>
          <p className="small muted">Note-le ou prends-le en photo. Il est aussi gardé sur ce téléphone, dans « Mes contributions ».</p>
          <button className="btn primary block" onClick={() => router.push(next)}>J’ai noté mon code, continuer</button>
        </div>
      </main>
    );
  }

  return (
    <main className="app">
      <TopBar title="Consentement" back />
      <div className="container stack">
        <div className="panel center">
          <div style={{ color: "var(--orange)" }}><Icon name="shield" size={56} /></div>
          <h1 style={{ fontSize: 24 }}>{doc?.title || "Ton consentement"}</h1>
        </div>
        <AudioHint k="consent" label="Écouter les conditions" french={doc ? `${doc.title}. ${doc.body} Pour accepter, coche : je participe volontairement, et : j’ai 18 ans ou plus. Puis choisis à quoi ta voix peut servir, et appuie sur Accepter.` : undefined} />
        {doc && (
          <details className="card" open>
            <summary style={{ fontWeight: 700, cursor: "pointer" }}>Lire les conditions (version {doc.version})</summary>
            <div style={{ whiteSpace: "pre-line", marginTop: 10, fontSize: 15 }}>{doc.body}</div>
          </details>
        )}
        <div>
          <label className="check"><input type="checkbox" checked={voluntary} onChange={(e) => setVoluntary(e.target.checked)} />Je participe volontairement.</label>
          <label className="check"><input type="checkbox" checked={adult} onChange={(e) => setAdult(e.target.checked)} />J’ai 18 ans ou plus.</label>
        </div>
        <div className="card">
          <strong>J’autorise l’utilisation de ma voix pour :</strong>
          {USES.map(([k, l]) => (
            <label className="check" key={k}><input type="checkbox" checked={uses.includes(k)} onChange={() => toggle(k)} />{l}</label>
          ))}
          <p className="small muted">Choisis au moins un usage. Tes enregistrements ne seront jamais utilisés pour un usage que tu n’as pas coché.</p>
        </div>
        <div className="card">
          <strong>Publication ouverte (facultatif)</strong>
          <label className="check"><input type="checkbox" checked={uses.includes("public_cc_by")} onChange={() => toggle("public_cc_by")} />J’accepte que mes voix validées soient publiées pour tout le monde, sous licence CC BY 4.0.</label>
          <p className="small muted">Sans cette case, ta voix n’est jamais redistribuée publiquement. Une copie publiée ne peut plus être rappelée.</p>
        </div>
        {error && <div className="error">{error}</div>}
        <button className="btn navy block" disabled={!canAccept || busy} onClick={accept}>{busy ? "Enregistrement…" : "Accepter et continuer"}</button>
        <button className="btn outline block" onClick={() => router.push("/accueil")}>Refuser</button>
        <p className="small muted center">Si tu refuses, tu peux quand même utiliser EchoGuinée sans enregistrer ta voix.</p>
      </div>
    </main>
  );
}

export default function Page() {
  return (
    <Suspense>
      <Consent />
    </Suspense>
  );
}
