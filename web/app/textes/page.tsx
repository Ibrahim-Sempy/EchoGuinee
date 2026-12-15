"use client";
// Textes : mots, phrases, proverbes, variantes, traductions. Statut « proposé » jusqu'à relecture.
// Enregistré d'abord sur l'appareil, puis envoyé (même file que les audios).
import { useRouter, useSearchParams } from "next/navigation";
import { Suspense, useEffect, useState } from "react";
import { TopBar } from "@/components/ui";
import { outbox, syncOutbox, uuid, type TextMeta } from "@/lib/outbox";
import { ensureDevice, session } from "@/lib/session";

const KINDS: [string, string][] = [
  ["word", "Un mot"], ["phrase", "Une phrase"], ["proverb", "Un proverbe"], ["expression", "Une expression"],
  ["synonym", "Un synonyme"], ["spelling_variant", "Une autre écriture"], ["translation", "Une traduction"],
  ["image_description", "Description d’image"],
];

function TextForm() {
  const router = useRouter();
  const qp = useSearchParams();
  const [kind, setKind] = useState(qp.get("kind") || "word");
  const [text, setText] = useState("");
  const [source, setSource] = useState("");
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);
  const imageId = qp.get("image");

  useEffect(() => {
    if (!session.lang) router.replace("/");
  }, [router]);

  const submit = async () => {
    if (!text.trim()) return;
    try {
      await ensureDevice();
    } catch {
      /* hors connexion : l'inscription se fera plus tard */
    }
    const meta: TextMeta = {
      id: uuid(), language: session.lang!, kind, text: text.trim(),
      source_text: kind === "translation" ? source.trim() || null : null,
      source_language: null, // langue d'origine non déclarée : on n'invente pas

      image_id: imageId ? Number(imageId) : null,
    };
    await outbox.put({ id: meta.id, kind: "text", status: "pending", meta, label: meta.text.slice(0, 60), attempts: 0,
      createdAt: new Date().toISOString(), updatedAt: new Date().toISOString() });
    const r = await syncOutbox().catch(() => null);
    setText("");
    setSource("");
    setMsg({ ok: true, text: r && r.sent ? "Merci ! Proposition envoyée pour relecture." : "Enregistrée sur ton téléphone, envoi automatique dès que possible." });
  };

  return (
    <main className="app">
      <TopBar title="Textes" back="/accueil" />
      <div className="container stack">
        <p className="muted">Propose un contenu dans ta langue. Il sera relu par d’autres locuteurs avant d’être validé.</p>
        <div className="segmented">
          {KINDS.filter(([k]) => k !== "image_description" || imageId).map(([k, l]) => (
            <button key={k} aria-pressed={kind === k} onClick={() => setKind(k)}>{l}</button>
          ))}
        </div>
        {kind === "translation" && (
          <label className="field">Texte d’origine (en français ou dans une autre langue)
            <textarea value={source} onChange={(e) => setSource(e.target.value)} maxLength={2000} />
          </label>
        )}
        <label className="field">Dans ma langue
          <textarea value={text} onChange={(e) => setText(e.target.value)} maxLength={2000} />
        </label>
        {msg && <div className={msg.ok ? "success" : "error"}>{msg.text}</div>}
        <button className="btn primary block" disabled={!text.trim()} onClick={submit}>Proposer</button>
        <p className="small muted">Le français n’est qu’une langue de référence possible : tu peux aussi traduire entre deux langues guinéennes.</p>
      </div>
    </main>
  );
}

export default function Page() {
  return (
    <Suspense>
      <TextForm />
    </Suspense>
  );
}
