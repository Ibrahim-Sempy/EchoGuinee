"use client";
// Quiz & pièces : réussite, pièces distribuées (plafonnées), réponses hors connexion, questions les plus difficiles.
import { useEffect, useState } from "react";
import { StaffShell } from "@/components/StaffShell";
import { apiFetch } from "@/lib/api";
import type { StaffSession } from "@/lib/session";

type Stats = {
  answers: number; correct: number; success_rate: number; players: number; offline_answers: number; coins_given: number;
  rules: { coins_per_answer: number; streak_every: number; streak_bonus: number; daily_cap: number };
  culture_questions: number;
  hardest: { question_id: string; kind: string; question: string; answers: number; success_rate: number }[];
};

function Quiz({ s }: { s: StaffSession }) {
  const [st, setSt] = useState<Stats | null>(null);
  const [err, setErr] = useState<string | null>(null);
  useEffect(() => {
    apiFetch<Stats>("/admin/quiz-stats", { token: s.token }).then(setSt).catch((e) => setErr(e.message));
  }, [s.token]);
  if (err) return <div className="error">{err}</div>;
  if (!st) return <p className="muted">Chargement…</p>;
  return (
    <>
      <h1>Quiz & pièces</h1>
      <p className="muted">Le quiz encourage les contributeurs avec des pièces (EchoCoins). Elles ne donnent aucun XP : le classement reste fondé sur les voix validées. Les questions « Nos langues » se jouent aussi hors connexion ; les réponses sont envoyées au retour du réseau.</p>
      <div className="kpis">
        <div className="kpi"><span>Réponses</span><b>{st.answers}</b><span>{st.players} joueur(s)</span></div>
        <div className="kpi"><span>Taux de réussite</span><b>{st.success_rate} %</b><span>{st.correct} bonnes réponses</span></div>
        <div className="kpi"><span>Pièces distribuées</span><b>{st.coins_given}</b><span>par le quiz</span></div>
        <div className="kpi"><span>Jouées hors connexion</span><b>{st.offline_answers}</b><span>envoyées ensuite</span></div>
      </div>
      <div className="grid2 stretch">
        <section className="card">
          <h3>Règles des pièces</h3>
          <ul>
            <li>{st.rules.coins_per_answer} pièces par bonne réponse (une seule fois par question et par jour).</li>
            <li>Bonus de série : +{st.rules.streak_bonus} pièces toutes les {st.rules.streak_every} bonnes réponses d’affilée.</li>
            <li>Plafond : {st.rules.daily_cap} pièces de quiz par jour et par personne.</li>
            <li>Réponse ratée : 0 pièce, la série repart à zéro (et l’appli en rit gentiment).</li>
          </ul>
          <p className="small muted">{st.culture_questions} questions « Nos langues » (à faire relire par un linguiste) + questions d’écoute tirées des voix validées dont le consentement couvre l’éducation.</p>
        </section>
        <section className="card">
          <h3>Questions les plus difficiles</h3>
          <table className="data">
            <thead><tr><th>Question</th><th>Réponses</th><th>Réussite</th></tr></thead>
            <tbody>
              {st.hardest.map((h) => <tr key={h.question_id}><td>{h.question}</td><td>{h.answers}</td><td>{h.success_rate} %</td></tr>)}
              {st.hardest.length === 0 && <tr><td colSpan={3} className="muted">Personne n’a encore joué.</td></tr>}
            </tbody>
          </table>
        </section>
      </div>
    </>
  );
}

export default function Page() {
  return <StaffShell role="admin">{(s) => <Quiz s={s} />}</StaffShell>;
}
