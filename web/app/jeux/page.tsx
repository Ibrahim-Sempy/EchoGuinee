"use client";
// Jeux : missions du quotidien. Simulation pure — aucun paiement, aucune connexion à un opérateur.
// La réponse vocale est une vraie contribution, rattachée à l'intention (ex. ACHAT_PASS_INTERNET).
import Link from "next/link";
import { useEffect, useState } from "react";
import { Icon } from "@/components/Icon";
import { TopBar } from "@/components/ui";
import { apiFetch, type Prompt } from "@/lib/api";

export default function Games() {
  const [prompts, setPrompts] = useState<Prompt[]>([]);
  useEffect(() => {
    const cached = localStorage.getItem("eg.prompts.game");
    if (cached) setPrompts(JSON.parse(cached));
    apiFetch<Prompt[]>("/prompts?kind=game").then((p) => {
      setPrompts(p);
      localStorage.setItem("eg.prompts.game", JSON.stringify(p));
    }).catch(() => undefined);
  }, []);

  const telecom = prompts.find((p) => p.domain === "telecom");
  const market = prompts.find((p) => p.domain === "commerce");

  return (
    <main className="app">
      <TopBar title="Jeux" back="/accueil" />
      <div className="container stack">
        <section className="card stack">
          <div className="row"><span className="module" style={{ minHeight: 0, padding: 0, border: 0 }}><span className="ico"><Icon name="phone" /></span></span><h2 style={{ fontSize: 20, margin: 0 }}>Mon téléphone</h2></div>
          <div style={{ background: "var(--navy)", color: "white", borderRadius: 14, padding: 18 }}>
            <div className="small" style={{ color: "#c3cddb" }}>Solde virtuel</div>
            <div style={{ fontSize: 28, fontWeight: 800 }}>25 000 GNF</div>
            <div className="small" style={{ color: "#c3cddb", marginTop: 6 }}>Pass disponibles : 1 Go · 2 Go · 5 Go</div>
          </div>
          <p><strong>Mission :</strong> {telecom?.text_ref || "Demande un forfait Internet dans ta langue."}</p>
          {telecom && <span className="badge neutral" style={{ alignSelf: "flex-start" }}>Intention : {telecom.intent}</span>}
          <Link className="btn primary block" href={telecom ? `/enregistrer?mode=game&prompt=${telecom.id}` : "#"} aria-disabled={!telecom}>
            <Icon name="mic" /> Parler dans ma langue
          </Link>
          <p className="small muted">Simulation : aucun achat n’est effectué et EchoGuinée n’est relié à aucun opérateur. Ta phrase aide les futurs services à comprendre nos langues.</p>
        </section>

        <section className="card stack">
          <div className="row"><span className="module" style={{ minHeight: 0, padding: 0, border: 0 }}><span className="ico"><Icon name="basket" /></span></span><h2 style={{ fontSize: 20, margin: 0 }}>Au marché</h2></div>
          <p><strong>Mission :</strong> {market?.text_ref || "Demande le prix d’un kilo de riz."}</p>
          <Link className="btn primary block" href={market ? `/enregistrer?mode=game&prompt=${market.id}` : "#"} aria-disabled={!market}>
            <Icon name="mic" /> Parler dans ma langue
          </Link>
        </section>
      </div>
    </main>
  );
}
