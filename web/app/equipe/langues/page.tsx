"use client";
// Langues (ajout, ouverture de la collecte, quotas) et consignes audio enregistrées directement dans le navigateur.
import { useCallback, useEffect, useRef, useState } from "react";
import { Icon } from "@/components/Icon";
import { StaffShell } from "@/components/StaffShell";
import { API, apiFetch } from "@/lib/api";
import { recordingSupported, startRecording, type RecorderHandle } from "@/lib/recorder";
import type { StaffSession } from "@/lib/session";

type Lang = { id: number; iso_code: string; name_fr: string; native_name: string; is_active: boolean; collection_enabled: boolean;
  target_recordings: number; sort_order: number; instruction_keys: string[]; recordings: number };
type PromptRow = { id: number; kind: string; text_ref: string; is_active: boolean };

const FIXED_KEYS: [string, string][] = [
  ["welcome", "Choix de la langue : présentation d’EchoGuinée"],
  ["home", "Accueil : comment utiliser l’application"],
  ["profile", "Profil : je suis, mon âge, ma région"],
  ["consent", "Consentement : lecture des conditions"],
  ["record", "Enregistrer : comment faire"],
  ["prompt-free", "Enregistrement libre"],
  ["me", "Onglet Moi : réécouter, refaire, supprimer mes voix"],
];

function InstructionRow({ s, lang, k, label, present, onChange, ver }: { s: StaffSession; lang: string; k: string; label: string; present: boolean; onChange: () => void; ver: number }) {
  const [state, setState] = useState<"idle" | "rec" | "busy">("idle");
  const [err, setErr] = useState<string | null>(null);
  const h = useRef<RecorderHandle | null>(null);

  const toggle = async () => {
    setErr(null);
    if (state === "rec") {
      setState("busy");
      try {
        const wav = await h.current!.stop();
        const f = new FormData();
        f.append("key", k);
        f.append("language", lang);
        f.append("audio", wav, `${k}.wav`);
        const res = await fetch(`${API}/admin/instructions`, { method: "POST", body: f, headers: { Authorization: `Bearer ${s.token}` } });
        if (!res.ok) throw new Error((await res.json().catch(() => null))?.detail || `Erreur ${res.status}`);
        onChange();
      } catch (e) {
        setErr(e instanceof Error ? e.message : String(e));
      }
      setState("idle");
      return;
    }
    const unsupported = recordingSupported();
    if (unsupported) return setErr(unsupported);
    try {
      h.current = await startRecording();
      setState("rec");
    } catch (e) {
      setErr("Micro indisponible : " + (e instanceof Error ? e.message : String(e)));
    }
  };

  const remove = async () => {
    if (!confirm("Supprimer cette consigne audio ?")) return;
    await apiFetch(`/admin/instructions/${lang}/${k}`, { method: "DELETE", token: s.token }).catch(() => undefined);
    onChange();
  };

  return (
    <tr>
      <td>{label}<br /><code className="small muted">{k}</code></td>
      <td>{present ? <span className="badge validated">Enregistrée</span> : <span className="badge pending">Manquante</span>}</td>
      <td>{present && <audio controls preload="none" src={`${API}/instructions/${k}?lang=${lang}&v=${ver}`} style={{ height: 36, maxWidth: 240 }} />}</td>
      <td style={{ whiteSpace: "nowrap" }}>
        <button className={`btn small ${state === "rec" ? "navy" : "primary"}`} onClick={toggle} disabled={state === "busy"}>
          <Icon name={state === "rec" ? "stop" : "mic"} size={16} /> {state === "rec" ? "Arrêter et enregistrer" : state === "busy" ? "Envoi…" : present ? "Réenregistrer" : "Enregistrer"}
        </button>{" "}
        {present && <button className="btn outline small" onClick={remove}>Supprimer</button>}
        {err && <div className="small" style={{ color: "var(--red)" }}>{err}</div>}
      </td>
    </tr>
  );
}

function Languages({ s }: { s: StaffSession }) {
  const [langs, setLangs] = useState<Lang[]>([]);
  const [prompts, setPrompts] = useState<PromptRow[]>([]);
  const [sel, setSel] = useState<string>("");
  const [ver, setVer] = useState(0); // évite de rejouer une ancienne version en cache
  const [form, setForm] = useState({ iso_code: "", name_fr: "", native_name: "" });
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);

  const load = useCallback(() => {
    setVer((v) => v + 1);
    apiFetch<Lang[]>("/admin/languages", { token: s.token }).then((l) => {
      setLangs(l);
      setSel((cur) => cur || l.find((x) => x.collection_enabled)?.iso_code || l[0]?.iso_code || "");
    }).catch((e) => setMsg({ ok: false, text: e.message }));
    apiFetch<PromptRow[]>("/admin/prompts", { token: s.token }).then((p) => setPrompts(p.filter((x) => x.is_active))).catch(() => undefined);
  }, [s.token]);
  useEffect(load, [load]);

  const patch = async (l: Lang, body: Partial<Lang>) => {
    try {
      await apiFetch(`/admin/languages/${l.id}`, { method: "PATCH", token: s.token, body: JSON.stringify(body) });
      load();
    } catch (e) {
      setMsg({ ok: false, text: e instanceof Error ? e.message : "Erreur" });
    }
  };

  const create = async (e: React.FormEvent) => {
    e.preventDefault();
    try {
      await apiFetch("/admin/languages", { method: "POST", token: s.token, body: JSON.stringify({ ...form, iso_code: form.iso_code.trim().toLowerCase() }) });
      setMsg({ ok: true, text: `${form.native_name} ajoutée (collecte fermée tant que tu ne l’ouvres pas).` });
      setForm({ iso_code: "", name_fr: "", native_name: "" });
      load();
    } catch (err) {
      setMsg({ ok: false, text: err instanceof Error ? err.message : "Erreur" });
    }
  };

  const current = langs.find((l) => l.iso_code === sel);
  const keys: [string, string][] = [...FIXED_KEYS, ...prompts.map((p) => [`prompt-${p.id}`, `Consigne ${p.kind === "image" ? "image" : p.kind === "game" ? "jeu" : "phrase"} : « ${p.text_ref} »`] as [string, string])];
  const done = current ? keys.filter(([k]) => current.instruction_keys.includes(k)).length : 0;

  return (
    <>
      <h1>Langues & consignes audio</h1>
      <p className="muted">Ajouter une langue ou ouvrir sa collecte ne demande aucune modification du code. Les consignes audio permettent à une personne qui ne lit pas le français de contribuer.</p>
      {msg && <div className={msg.ok ? "success" : "error"} style={{ marginBottom: 12 }}>{msg.text}</div>}
      <section className="card" style={{ overflowX: "auto" }}>
        <table className="data">
          <thead><tr><th>Langue</th><th>Code</th><th>Collecte</th><th>Objectif</th><th>Enregistrements</th><th>Consignes audio</th><th>Visible</th></tr></thead>
          <tbody>
            {langs.map((l) => (
              <tr key={l.id} style={{ background: l.iso_code === sel ? "var(--orange-soft)" : undefined, cursor: "pointer" }} onClick={() => setSel(l.iso_code)}>
                <td><strong>{l.native_name}</strong> <span className="muted small">{l.name_fr}</span></td>
                <td><code>{l.iso_code}</code></td>
                <td onClick={(e) => e.stopPropagation()}>
                  <button className={`btn small ${l.collection_enabled ? "primary" : "outline"}`} onClick={() => patch(l, { collection_enabled: !l.collection_enabled })}>
                    {l.collection_enabled ? "Ouverte" : "Fermée"}
                  </button>
                </td>
                <td onClick={(e) => e.stopPropagation()}>
                  <input type="number" min={1} defaultValue={l.target_recordings} style={{ width: 90, padding: 6, border: "1px solid var(--line)", borderRadius: 8 }}
                    onBlur={(e) => Number(e.target.value) !== l.target_recordings && patch(l, { target_recordings: Number(e.target.value) })} />
                </td>
                <td>{l.recordings}</td>
                <td>{l.instruction_keys.length} / {keys.length}</td>
                <td onClick={(e) => e.stopPropagation()}>
                  <input type="checkbox" checked={l.is_active} onChange={() => patch(l, { is_active: !l.is_active })} aria-label="Langue visible" />
                </td>
              </tr>
            ))}
          </tbody>
        </table>
        <form className="row" style={{ marginTop: 14, alignItems: "flex-end" }} onSubmit={create}>
          <label className="field" style={{ margin: 0 }}>Code ISO 639-3<input value={form.iso_code} onChange={(e) => setForm({ ...form, iso_code: e.target.value })} placeholder="ex. bsp" maxLength={3} required style={{ width: 110 }} /></label>
          <label className="field" style={{ margin: 0 }}>Nom en français<input value={form.name_fr} onChange={(e) => setForm({ ...form, name_fr: e.target.value })} required /></label>
          <label className="field" style={{ margin: 0 }}>Nom dans la langue<input value={form.native_name} onChange={(e) => setForm({ ...form, native_name: e.target.value })} required /></label>
          <button className="btn navy">Ajouter la langue</button>
        </form>
      </section>

      {current && (
        <section className="card" style={{ marginTop: 14, overflowX: "auto" }}>
          <div className="spread">
            <h3>Consignes audio en {current.native_name}</h3>
            <span className={`badge ${done === keys.length ? "validated" : "pending"}`}>{done} / {keys.length} enregistrées</span>
          </div>
          <p className="small muted">Parle lentement et clairement, comme à une personne âgée qui découvre l’application. Une consigne dure de 1 à 120 secondes.</p>
          <table className="data">
            <thead><tr><th>Écran / consigne</th><th>État</th><th>Écoute</th><th /></tr></thead>
            <tbody>
              {keys.map(([k, label]) => (
                <InstructionRow key={`${current.iso_code}-${k}`} s={s} lang={current.iso_code} k={k} label={label} present={current.instruction_keys.includes(k)} onChange={load} ver={ver} />
              ))}
            </tbody>
          </table>
        </section>
      )}
    </>
  );
}

export default function Page() {
  return <StaffShell role="admin">{(s) => <Languages s={s} />}</StaffShell>;
}
