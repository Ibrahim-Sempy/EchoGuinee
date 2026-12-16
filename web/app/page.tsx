"use client";
// Écran 1 — Bienvenue et choix de la langue (liste servie par l'API, mise en cache pour le hors-ligne).
import { useRouter } from "next/navigation";
import { useEffect, useState } from "react";
import { Icon } from "@/components/Icon";
import { AudioHint } from "@/components/ui";
import { apiFetch, type Language } from "@/lib/api";
import { session } from "@/lib/session";

const CACHE = "eg.languages";

export default function Welcome() {
  const router = useRouter();
  const [langs, setLangs] = useState<Language[]>([]);
  const [selected, setSelected] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    setSelected(session.lang);
    const cached = localStorage.getItem(CACHE);
    if (cached) setLangs(JSON.parse(cached));
    apiFetch<Language[]>("/languages")
      .then((l) => {
        setLangs(l);
        localStorage.setItem(CACHE, JSON.stringify(l));
      })
      .catch(() => !cached && setError("Impossible de charger les langues. Vérifie ta connexion."));
  }, []);

  const choose = (iso: string) => {
    setSelected(iso);
    session.lang = iso;
  };

  return (
    <main className="app">
      <div className="container stack">
        <img src="/logo-echoguinee.png" alt="EchoGuinée — Nos langues. Nos voix. Notre avenir." className="brand-logo" />
        <div className="center">
          <h1 style={{ fontSize: 28 }}>Bienvenue !</h1>
          <p className="muted">Contribue à la construction d’un corpus vocal en langues guinéennes.</p>
        </div>
        <AudioHint k="welcome" label="Écouter la présentation" french="Bienvenue sur EchoGuinée. Nos langues, nos voix, notre avenir. Touche le nom de ta langue, puis appuie sur le bouton orange." />
        <h2 style={{ fontSize: 18, marginTop: 8 }}>Choisis ta langue</h2>
        {error && <div className="error">{error}</div>}
        <div className="stack" role="radiogroup" aria-label="Langue">
          {langs.map((l) => (
            <button
              key={l.iso_code}
              role="radio"
              aria-checked={selected === l.iso_code}
              className="choice"
              disabled={!l.collection_enabled}
              onClick={() => choose(l.iso_code)}
            >
              <Icon name="users" />
              <span className="grow">
                {l.native_name}
                {l.native_name !== l.name_fr && <span className="sub"> · {l.name_fr}</span>}
                {!l.collection_enabled && <span className="sub" style={{ display: "block" }}>Bientôt disponible</span>}
              </span>
              <span className="radio" />
            </button>
          ))}
        </div>
        <button className="btn primary block" disabled={!selected} onClick={() => router.push("/accueil")}>
          Commencer <Icon name="arrow" />
        </button>
        <a href="/equipe/connexion" className="small muted center" style={{ marginTop: 8 }}>Espace équipe (annotation, validation)</a>
      </div>
    </main>
  );
}
