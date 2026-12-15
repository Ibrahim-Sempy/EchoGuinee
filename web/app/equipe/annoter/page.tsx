"use client";
// Annotation : transcription dans la langue parlée, sens en français (facultatif), intention, bornes de parole.
import { useCallback, useEffect, useState } from "react";
import { SecureAudio, StaffShell } from "@/components/StaffShell";
import { fmt } from "@/components/ui";
import { apiFetch, type Intent, type Language, type RecordingOut } from "@/lib/api";
import type { StaffSession } from "@/lib/session";

function Annotate({ s }: { s: StaffSession }) {
  const [lang, setLang] = useState("");
  const [langs, setLangs] = useState<Language[]>([]);
  const [intents, setIntents] = useState<Intent[]>([]);
  const [queue, setQueue] = useState<RecordingOut[]>([]);
  const [cur, setCur] = useState<RecordingOut | null>(null);
  const [form, setForm] = useState({ transcription: "", translation_fr: "", intent: "", params: "{}", start: "", end: "", notes: "" });
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);

  const load = useCallback(() => {
    apiFetch<RecordingOut[]>(`/review/queue?stage=annotation${lang ? `&language=${lang}` : ""}`, { token: s.token })
      .then((q) => {
        setQueue(q);
        pick(q[0] || null);
      })
      .catch((e) => setMsg({ ok: false, text: e.message }));
  }, [lang, s.token]);

  useEffect(() => {
    apiFetch<Language[]>("/languages").then(setLangs);
    apiFetch<Intent[]>("/intents").then(setIntents);
  }, []);
  useEffect(load, [load]);

  const pick = (r: RecordingOut | null) => {
    setCur(r);
    if (r) setForm({ transcription: "", translation_fr: "", intent: r.intent || "", params: "{}", start: r.speech_start_s?.toFixed(2) ?? "", end: r.speech_end_s?.toFixed(2) ?? "", notes: "" });
  };

  const submit = async () => {
    if (!cur) return;
    let params: Record<string, string>;
    try {
      params = JSON.parse(form.params || "{}");
    } catch {
      return setMsg({ ok: false, text: "Paramètres : JSON invalide, ex. {\"volume\": \"2Go\"}" });
    }
    try {
      await apiFetch(`/recordings/${cur.id}/annotations`, {
        method: "POST", token: s.token,
        body: JSON.stringify({
          transcription: form.transcription, translation_fr: form.translation_fr || null, intent: form.intent || null, params,
          speech_start_s: form.start ? Number(form.start) : null, speech_end_s: form.end ? Number(form.end) : null, notes: form.notes || null,
        }),
      });
      setMsg({ ok: true, text: `${cur.code} annoté. Il part en validation chez une autre personne.` });
      load();
    } catch (e) {
      setMsg({ ok: false, text: e instanceof Error ? e.message : "Erreur" });
    }
  };

  const set = (k: keyof typeof form) => (e: React.ChangeEvent<HTMLInputElement | HTMLTextAreaElement | HTMLSelectElement>) => setForm({ ...form, [k]: e.target.value });

  return (
    <>
      <div className="spread"><h1>Annotations</h1>
        <select value={lang} onChange={(e) => setLang(e.target.value)} className="btn outline small">
          <option value="">Toutes les langues</option>
          {langs.map((l) => <option key={l.iso_code} value={l.iso_code}>{l.native_name}</option>)}
        </select>
      </div>
      <p className="muted">{queue.length} enregistrement(s) à annoter (hors de tes propres contributions).</p>
      {msg && <div className={msg.ok ? "success" : "error"} style={{ marginBottom: 12 }}>{msg.text}</div>}
      {!cur ? <div className="card muted">File vide. Merci !</div> : (
        <div className="grid2">
          <section className="card stack">
            <div className="spread"><strong>{cur.code}</strong><span className="badge neutral">{cur.language} · {fmt(cur.duration_s)}</span></div>
            {cur.prompt_text && <div className="panel"><small className="muted">Référence de sens</small><br />« {cur.prompt_text} »</div>}
            <SecureAudio recId={cur.id} token={s.token} />
            {cur.quality.warnings && cur.quality.warnings.length > 0 && <div className="notice">Alerte qualité : {cur.quality.warnings.join(", ")}</div>}
            <label className="field">Transcription exacte (dans la langue parlée) *<textarea value={form.transcription} onChange={set("transcription")} /></label>
            <label className="field">Sens en français<textarea value={form.translation_fr} onChange={set("translation_fr")} /></label>
            <div className="row">
              <label className="field" style={{ flex: 1 }}>Intention
                <select value={form.intent} onChange={set("intent")}>
                  <option value="">Aucune</option>
                  {intents.map((i) => <option key={i.code} value={i.code}>{i.code}</option>)}
                </select>
              </label>
              <label className="field" style={{ flex: 1 }}>Paramètres (JSON)<input value={form.params} onChange={set("params")} /></label>
            </div>
            <div className="row">
              <label className="field" style={{ flex: 1 }}>Début parole (s)<input type="number" step="0.01" value={form.start} onChange={set("start")} /></label>
              <label className="field" style={{ flex: 1 }}>Fin parole (s)<input type="number" step="0.01" value={form.end} onChange={set("end")} /></label>
            </div>
            <label className="field">Notes<input value={form.notes} onChange={set("notes")} /></label>
            <button className="btn primary" disabled={!form.transcription.trim()} onClick={submit}>Enregistrer l’annotation</button>
          </section>
          <section className="card">
            <h3>File d’attente</h3>
            <div className="list">
              {queue.map((r) => (
                <button key={r.id} className="item" style={{ background: r.id === cur.id ? "var(--orange-soft)" : "transparent", border: 0, borderBottom: "1px solid var(--line)", cursor: "pointer", textAlign: "left", padding: "10px 6px" }} onClick={() => pick(r)}>
                  <span>{r.code}<br /><small className="muted">{r.prompt_text || "libre"}</small></span>
                  <span className="small">{r.language}</span>
                </button>
              ))}
            </div>
          </section>
        </div>
      )}
    </>
  );
}

export default function Page() {
  return <StaffShell role="annotator">{(s) => <Annotate s={s} />}</StaffShell>;
}
