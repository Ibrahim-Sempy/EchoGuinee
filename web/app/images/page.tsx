"use client";
// Images : décrire une scène à l'oral ou par écrit. Les descriptions sont reliées au même concept visuel,
// sans être considérées comme des traductions équivalentes.
// Défilement : glisser au doigt (ou molette / pavé tactile), flèches, clavier ← →, ou toucher une vignette.
import Link from "next/link";
import { useCallback, useEffect, useRef, useState } from "react";
import { Icon } from "@/components/Icon";
import { TopBar } from "@/components/ui";
import { apiFetch, type Prompt } from "@/lib/api";

export default function Images() {
  const [prompts, setPrompts] = useState<Prompt[]>([]);
  const [i, setI] = useState(0);
  const track = useRef<HTMLDivElement>(null);
  const thumbs = useRef<HTMLDivElement>(null);
  const start = useRef(0);

  useEffect(() => {
    start.current = Number(new URLSearchParams(window.location.search).get("i") || 0);
    const cached = localStorage.getItem("eg.prompts.image");
    if (cached) setPrompts(JSON.parse(cached));
    apiFetch<Prompt[]>("/prompts?kind=image").then((p) => {
      setPrompts(p);
      localStorage.setItem("eg.prompts.image", JSON.stringify(p));
    }).catch(() => undefined);
  }, []);

  const go = useCallback((k: number, smooth = true) => {
    const t = track.current;
    if (!t || k < 0 || k >= t.children.length) return;
    // défilement horizontal seulement : la page ne doit pas sauter verticalement
    t.scrollTo({ left: (t.children[k] as HTMLElement).offsetLeft - t.offsetLeft, behavior: smooth ? "smooth" : "auto" });
  }, []);

  // image de départ (?i= depuis l'accueil)
  useEffect(() => {
    if (prompts.length && start.current > 0) {
      go(Math.min(start.current, prompts.length - 1), false);
      start.current = 0;
    }
  }, [prompts.length, go]);

  // vignette active toujours visible
  useEffect(() => {
    const box = thumbs.current;
    const th = box?.children[i] as HTMLElement | undefined;
    if (box && th) box.scrollTo({ left: th.offsetLeft - box.offsetLeft - (box.clientWidth - th.offsetWidth) / 2, behavior: "smooth" });
  }, [i]);

  const onScroll = () => {
    const t = track.current;
    if (!t || !t.children.length) return;
    const w = (t.children[0] as HTMLElement).offsetWidth + 12; // largeur + écart
    const k = Math.round(t.scrollLeft / Math.max(1, w));
    if (k !== i) setI(Math.max(0, Math.min(prompts.length - 1, k)));
  };

  const p = prompts[i];
  return (
    <main className="app">
      <TopBar title="Images" back="/accueil" />
      <div className="container stack">
        {!p ? (
          <div className="notice">Chargement des images… (connexion nécessaire la première fois)</div>
        ) : (
          <>
            <div className="spread">
              <button className="iconbtn" aria-label="Image précédente" disabled={i === 0} onClick={() => go(i - 1)} style={{ transform: "scaleX(-1)" }}><Icon name="arrow" /></button>
              <div className="center"><strong>Image {i + 1} sur {prompts.length}</strong><div className="small muted">Glisse pour changer d’image</div></div>
              <button className="iconbtn" aria-label="Image suivante" disabled={i === prompts.length - 1} onClick={() => go(i + 1)}><Icon name="arrow" /></button>
            </div>
            <div className="carousel" ref={track} onScroll={onScroll} tabIndex={0} aria-label="Images à décrire"
              onKeyDown={(e) => { if (e.key === "ArrowRight") { e.preventDefault(); go(i + 1); } if (e.key === "ArrowLeft") { e.preventDefault(); go(i - 1); } }}>
              {prompts.map((q, k) => (
                <figure className="slide" key={q.id} aria-hidden={k !== i}>
                  <img src={q.image!.url} alt={q.image!.alt_fr} loading={Math.abs(k - i) <= 1 ? "eager" : "lazy"} draggable={false} />
                  <figcaption><small>{q.image!.concept}</small>{q.text_ref}</figcaption>
                </figure>
              ))}
            </div>
            <div className="thumbs" ref={thumbs}>
              {prompts.map((q, k) => (
                <button key={q.id} className={k === i ? "on" : ""} aria-label={`Image ${k + 1} : ${q.image!.concept}`} aria-current={k === i} onClick={() => go(k)}>
                  <img src={q.image!.url} alt="" loading="lazy" />
                </button>
              ))}
            </div>
            <div className="row" style={{ gap: 10 }}>
              <Link className="btn primary" style={{ flex: 1 }} href={`/enregistrer?mode=image&prompt=${p.id}`}><Icon name="mic" /> À l’oral</Link>
              <Link className="btn outline" style={{ flex: 1 }} href={`/textes?kind=image_description&image=${p.image!.id}`}><Icon name="text" /> Par écrit</Link>
            </div>
          </>
        )}
      </div>
    </main>
  );
}
