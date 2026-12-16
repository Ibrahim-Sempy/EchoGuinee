"use client";
// Quiz : (1) écouter une vraie voix validée et retrouver son sens — seules les voix dont le consentement
// autorise l'usage « éducation » sont utilisées ; (2) « Nos langues » : questions de culture, toujours disponibles.
import Link from "next/link";
import { useCallback, useEffect, useRef, useState } from "react";
import { Icon } from "@/components/Icon";
import { TopBar } from "@/components/ui";
import { apiBlob, apiFetch } from "@/lib/api";
import { ensureDevice, session } from "@/lib/session";

type Q = { available: boolean; type?: "voice" | "culture"; pool_size: number; voice_pool_size?: number; question_id?: string; question?: string; audio_url?: string | null; options?: string[] };
type A = {
  correct: boolean; answer: string; transcription: string | null; explanation?: string | null;
  coins?: number; bonus?: number; streak?: number; wallet?: number; no_coins_reason?: string | null;
};
const WINS = ["Waouh !", "Bravo, champion !", "Incroyable !", "Tu gères !", "Excellent !", "Trop fort !"];
const MISSES = ["Hihi, raté !", "Ha ha ! Même le griot se trompe parfois.", "Oups ! Presque…", "Raté ! On rigole, mais tu vas l’avoir.", "Ha ha, pas cette fois !"];

export default function Quiz() {
  const [q, setQ] = useState<Q | null>(null);
  const [choice, setChoice] = useState<string | null>(null);
  const [result, setResult] = useState<A | null>(null);
  const [score, setScore] = useState({ ok: 0, total: 0 });
  const [playing, setPlaying] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const audio = useRef<HTMLAudioElement | null>(null);
  const token = useRef<string | null>(null);
  const seen = useRef<string[]>([]);

  const next = useCallback(async () => {
    setChoice(null);
    setResult(null);
    setError(null);
    audio.current?.pause();
    audio.current = null;
    try {
      token.current = await ensureDevice();
      const lang = session.lang;
      if (!lang) return setError("Choisis d’abord ta langue sur la page d’accueil.");
      const nq = await apiFetch<Q>(`/quiz/next?lang=${lang}&seen=${encodeURIComponent(seen.current.join(","))}`, { token: token.current });
      if (nq.type === "culture" && nq.question_id) seen.current = [...seen.current, nq.question_id].slice(-30);
      setQ(nq);
    } catch (e) {
      setError(e instanceof Error ? e.message : "Connexion nécessaire pour le quiz.");
    }
  }, []);
  useEffect(() => {
    next();
  }, [next]);

  const play = async () => {
    if (!q?.audio_url) return;
    if (!audio.current) {
      const blob = await apiBlob(q.audio_url.replace("/api/v1", ""), token.current);
      audio.current = new Audio(URL.createObjectURL(blob));
      audio.current.onended = () => setPlaying(false);
    }
    audio.current.currentTime = 0;
    await audio.current.play();
    setPlaying(true);
  };

  const answer = async (opt: string) => {
    if (result || !q?.question_id) return;
    setChoice(opt);
    const r = await apiFetch<A>("/quiz/answer", { method: "POST", token: token.current, body: JSON.stringify({ question_id: q.question_id, choice: opt }) });
    setResult(r);
    setScore((s) => ({ ok: s.ok + (r.correct ? 1 : 0), total: s.total + 1 }));
  };

  return (
    <main className="app">
      <TopBar title="Quiz" back="/accueil" />
      <div className="container stack">
        {error && <div className="error">{error}</div>}
        {q?.available && (
          <>
            <div className="spread">
              <span className="badge neutral">{q.type === "culture" ? "Nos langues" : `Écoute · ${q.pool_size} voix validée${q.pool_size > 1 ? "s" : ""}`}</span>
              <strong>{result?.wallet != null && <>🪙 {result.wallet} · </>}Score : {score.ok} / {score.total}</strong>
            </div>
            {q.type === "culture" ? (
              <div className="panel stack">
                <div className="small muted">Question de culture</div>
                <p style={{ margin: 0, fontWeight: 800, fontSize: 19 }}>{q.question}</p>
              </div>
            ) : (
              <div className="panel center stack">
                <p style={{ margin: 0, fontWeight: 700 }}>Écoute cette voix. Que veut dire cette personne ?</p>
                <button className="mic" style={{ width: 96, height: 96 }} onClick={play} aria-label="Écouter la voix">
                  <Icon name={playing ? "speaker" : "play"} size={40} />
                </button>
              </div>
            )}
            <div className="stack" role="radiogroup" aria-label="Réponses">
              {q.options!.map((o) => {
                const good = result && o === result.answer;
                const bad = result && o === choice && !result.correct;
                return (
                  <button key={o} role="radio" aria-checked={choice === o} className="choice" onClick={() => answer(o)} disabled={!!result && !good && !bad}
                    style={{ fontSize: 16, borderColor: good ? "var(--green)" : bad ? "var(--red)" : undefined, background: good ? "var(--green-soft)" : bad ? "var(--red-soft)" : undefined }}>
                    <span className="grow">{o}</span>
                    {good && <Icon name="check" className="ok" />}
                    {bad && <Icon name="x" className="ko" />}
                  </button>
                );
              })}
            </div>
            {result && (
              <div key={score.total} className={`celebrate ${result.correct ? "win" : "miss"}`} role="status">
                <div className="emoji" aria-hidden>{result.correct ? "🤩" : "😂"}</div>
                <strong className="title">{result.correct ? WINS[score.total % WINS.length] : MISSES[score.total % MISSES.length]}</strong>
                {result.correct && (result.coins ?? 0) > 0 && (
                  <div className="coins">
                    {Array.from({ length: Math.min(6, result.coins ?? 0) }, (_, i) => <span key={i} style={{ animationDelay: `${i * 0.1}s` }}>🪙</span>)}
                    <div>+{result.coins} pièces{(result.bonus ?? 0) > 0 && ` (dont +${result.bonus} bonus de série 🔥)`}</div>
                  </div>
                )}
                {result.correct && !result.coins && result.no_coins_reason && <div className="small">{result.no_coins_reason}</div>}
                {result.correct && (result.streak ?? 0) >= 2 && <div className="small">Série de {result.streak} bonnes réponses 🔥</div>}
                {!result.correct && <div className="small">Pas grave : retente ta chance !</div>}
              </div>
            )}
            {result && (
              <div className={result.correct ? "success" : "notice"}>
                {result.correct ? <>Bonne réponse : <strong>{result.answer}</strong>{/[.!?…]$/.test(result.answer.trim()) ? "" : "."}</> : <>La bonne réponse était : <strong>{result.answer}</strong>{/[.!?…]$/.test(result.answer.trim()) ? "" : "."}</>}{" "}
                {result.transcription && <>Dans la langue : <strong>{result.transcription}</strong></>}
                {result.explanation && <> {result.explanation}</>}
              </div>
            )}
            {result && <button className="btn primary block" onClick={next}>Question suivante <Icon name="arrow" /></button>}
            {result && <Link className="btn outline block" href="/enregistrer?mode=guided"><Icon name="mic" /> Le dire à ma façon</Link>}
            <p className="small muted center">Le quiz ne rapporte pas de points : seules les contributions validées en rapportent.</p>
          </>
        )}
      </div>
    </main>
  );
}
