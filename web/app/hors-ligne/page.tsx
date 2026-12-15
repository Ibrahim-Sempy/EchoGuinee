import Link from "next/link";
import { Icon } from "@/components/Icon";

// Affichée quand une page n'a jamais été ouverte et qu'il n'y a pas de réseau.
export default function Offline() {
  return (
    <main className="app">
      <div className="container stack center" style={{ marginTop: "10vh" }}>
        <div style={{ color: "var(--muted)" }}><Icon name="cloudOff" size={64} /></div>
        <h1 style={{ fontSize: 24 }}>Pas de connexion</h1>
        <p className="muted">Tu peux quand même enregistrer ta voix : tes contributions restent sur ton téléphone et partiront toutes seules quand le réseau reviendra.</p>
        <Link className="btn primary block" href="/enregistrer?mode=guided"><Icon name="mic" /> Enregistrer ma voix</Link>
        <Link className="btn outline block" href="/mes-contributions">Mes contributions</Link>
      </div>
    </main>
  );
}
