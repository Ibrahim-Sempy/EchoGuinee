"use client";
// Accueil : les six modules. Les modules non encore implémentés sont signalés comme tels.
import Link from "next/link";
import { useRouter } from "next/navigation";
import { useEffect, useState } from "react";
import { Icon, type IconName } from "@/components/Icon";
import { TopBar } from "@/components/ui";
import { apiFetch, type Prompt } from "@/lib/api";
import { session } from "@/lib/session";

type Mod = { href: string; icon: IconName; title: string; text: string; ready: boolean };

const MODULES: Mod[] = [
  { href: "/enregistrer?mode=guided", icon: "mic", title: "Voix", text: "Dis des phrases utiles dans ta langue.", ready: true },
  { href: "/jeux", icon: "game", title: "Jeux", text: "Missions : téléphone, marché.", ready: true },
  { href: "/images", icon: "image", title: "Images", text: "Décris une scène de la vie.", ready: true },
  { href: "/textes", icon: "text", title: "Textes", text: "Propose mots, proverbes, traductions.", ready: true },
  { href: "/quiz", icon: "quiz", title: "Quiz", text: "Écoute une voix, trouve le sens.", ready: true },
  { href: "/defis", icon: "trophy", title: "Défis", text: "Objectifs par langue et région, badges.", ready: true },
];

type Rewards = { xp: number; coins: number; xp_pending: number; level: number; next_level_xp: number; badges: { earned: boolean }[] };

export default function Home() {
  const router = useRouter();
  const [lang, setLang] = useState<string | null>(null);
  const [rewards, setRewards] = useState<Rewards | null>(null);
  const [scenes, setScenes] = useState<Prompt[]>([]);

  useEffect(() => {
    if (!session.lang) return router.replace("/");
    setLang(session.lang);
    const t = session.token;
    if (t) apiFetch<Rewards>("/me/progress", { token: t }).then(setRewards).catch(() => undefined);
    try {
      setScenes(JSON.parse(localStorage.getItem("eg.prompts.image") || "[]"));
    } catch {
      // cache illisible : ignoré
    }
    apiFetch<Prompt[]>("/prompts?kind=image").then((p) => {
      setScenes(p);
      localStorage.setItem("eg.prompts.image", JSON.stringify(p));
    }).catch(() => undefined);
  }, [router]);

  const langName = (() => {
    try {
      return (JSON.parse(localStorage.getItem("eg.languages") || "[]") as { iso_code: string; native_name: string }[])
        .find((l) => l.iso_code === lang)?.native_name;
    } catch {
      return null;
    }
  })();

  return (
    <main className="app">
      <TopBar title="EchoGuinée" />
      <div className="container stack">
        <div className="panel spread">
          <div>
            <div className="small muted">Ta langue</div>
            <strong style={{ fontSize: 20 }}>{langName || lang}</strong>
          </div>
          <Link href="/" className="btn outline small">Changer</Link>
        </div>

        {rewards && (
          <Link href="/defis" className="card stack" style={{ textDecoration: "none", gap: 8 }}>
            <div className="spread">
              <div>
                <div className="small muted">Niveau {rewards.level} · {rewards.badges.filter((b) => b.earned).length} badge(s)</div>
                <strong>{rewards.xp} XP · {rewards.coins} EchoCoins</strong>
              </div>
              {rewards.xp_pending > 0 && (
                <span className="badge pending" title="Confirmés après validation par un relecteur">+{rewards.xp_pending} XP en attente</span>
              )}
            </div>
            <div className="progress"><div style={{ width: `${Math.min(100, (rewards.xp / Math.max(1, rewards.next_level_xp)) * 100)}%` }} /></div>
          </Link>
        )}

        <Link href="/enregistrer?mode=guided" className="btn primary block" style={{ minHeight: 64, fontSize: 19 }}>
          <Icon name="mic" size={26} /> Enregistrer ma voix
        </Link>

        <h2 style={{ fontSize: 18, marginTop: 8 }}>Que veux-tu faire ?</h2>
        <div className="modules">
          {MODULES.map((m) =>
            m.ready ? (
              <Link key={m.title} href={m.href} className="module">
                <span className="ico"><Icon name={m.icon} /></span>
                <strong>{m.title}</strong>
                <span>{m.text}</span>
              </Link>
            ) : (
              <Link key={m.title} href={m.href} className="module soon">
                <span className="ico"><Icon name={m.icon} /></span>
                <strong>{m.title}</strong>
                <span>{m.text}</span>
                <span className="badge neutral" style={{ alignSelf: "flex-start" }}>En préparation</span>
              </Link>
            ),
          )}
        </div>

        {scenes.length > 0 && (
          <section className="stack" style={{ gap: 6 }}>
            <div className="spread"><strong>{scenes.length} scènes à décrire</strong><Link href="/images" className="small">Tout voir →</Link></div>
            <div className="thumbs" style={{ paddingBottom: 6 }}>
              {scenes.filter((q) => q.image).map((q, k) => (
                <Link key={q.id} href={`/images?i=${k}`} className="scene" aria-label={`Décrire : ${q.image!.concept}`}>
                  <img src={q.image!.url} alt="" loading="lazy" />
                </Link>
              ))}
            </div>
          </section>
        )}

        <Link href="/mes-contributions" className="btn outline block">Mes contributions</Link>
        <p className="small muted center">Les points sont confirmés seulement après validation humaine de ta contribution.</p>
      </div>
    </main>
  );
}
