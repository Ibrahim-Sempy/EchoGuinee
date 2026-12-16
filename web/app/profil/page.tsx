"use client";
// Fiche locuteur pseudonyme : aucun nom, aucun numéro. Tous les champs sont facultatifs.
import { useRouter, useSearchParams } from "next/navigation";
import { Suspense, useEffect, useState } from "react";
import { TopBar } from "@/components/ui";
import { apiFetch } from "@/lib/api";
import { ensureDevice, session } from "@/lib/session";

const GENDERS: [string, string][] = [["F", "Femme"], ["M", "Homme"], ["X", "Autre"], ["", "Je préfère ne pas dire"]];
const AGES = ["18-29", "30-49", "50-64", "65+"];

function ProfileForm() {
  const router = useRouter();
  const next = useSearchParams().get("next") || "/accueil";
  const [gender, setGender] = useState("");
  const [age, setAge] = useState("");
  const [region, setRegion] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [editing, setEditing] = useState(false);

  useEffect(() => {
    const s = session.speaker;
    if (s) {
      setEditing(true);
      setGender(s.gender || "");
      setAge(s.age_band || "");
      setRegion(s.region || "");
    }
  }, []);

  const save = async () => {
    setBusy(true);
    setError(null);
    try {
      const token = await ensureDevice();
      const sp = await apiFetch<{ code: string; gender: string | null; age_band: string | null; region: string | null }>("/me/speaker", {
        method: "PUT",
        token,
        body: JSON.stringify({ gender: gender || null, age_band: age || null, region: region.trim() || null, mother_language: session.lang }),
      });
      session.speaker = sp;
      router.push(next);
    } catch (e) {
      setError(!navigator.onLine
        ? "Hors connexion : ton profil n’a pas changé. Réessaie quand le réseau revient."
        : e instanceof Error ? e.message : "Erreur inconnue. Vérifie ta connexion.");
    } finally {
      setBusy(false);
    }
  };

  return (
    <main className="app">
      <TopBar title="Mon profil" back />
      <div className="container stack">
        <div className="notice">Pas de compte, pas de mot de passe : ton profil est lié à cet appareil. Nous ne demandons ni ton nom ni ton numéro. Ces informations aident seulement à représenter toutes les voix de Guinée. Tu peux ne rien remplir.</div>
        <div>
          <div className="field">Je suis</div>
          <div className="segmented">
            {GENDERS.map(([v, l]) => (
              <button key={l} aria-pressed={gender === v} onClick={() => setGender(v)}>{l}</button>
            ))}
          </div>
        </div>
        <div>
          <div className="field">Mon âge</div>
          <div className="segmented">
            {AGES.map((a) => (
              <button key={a} aria-pressed={age === a} onClick={() => setAge(age === a ? "" : a)}>{a.replace("-", " à ")} ans</button>
            ))}
          </div>
          <p className="small muted" style={{ marginTop: 8 }}>La collecte vocale est réservée aux personnes de 18 ans et plus.</p>
        </div>
        <label className="field">
          Ma région
          <select value={region} onChange={(e) => setRegion(e.target.value)}>
            <option value="">Je préfère ne pas dire</option>
            {["Conakry", "Boké", "Kindia", "Mamou", "Labé", "Faranah", "Kankan", "Nzérékoré", "Hors de Guinée"].map((r) => (
              <option key={r}>{r}</option>
            ))}
          </select>
        </label>
        {error && <div className="error">{error}</div>}
        <button className="btn primary block" disabled={busy} onClick={save}>{busy ? "Enregistrement…" : editing ? "Enregistrer mon profil" : "Continuer"}</button>
      </div>
    </main>
  );
}

export default function Page() {
  return (
    <Suspense>
      <ProfileForm />
    </Suspense>
  );
}
