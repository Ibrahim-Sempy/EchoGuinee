// Client HTTP de l'API EchoGuinée (via le proxy /api/v1 de Next.js).

export const API = "/api/v1";

export class ApiError extends Error {
  constructor(public status: number, message: string, public body?: unknown) {
    super(message);
  }
}

function detailMessage(body: unknown, fallback: string): string {
  if (body && typeof body === "object" && "detail" in body) {
    const d = (body as { detail: unknown }).detail;
    if (typeof d === "string") return d;
    if (d && typeof d === "object" && "message" in d) return String((d as { message: unknown }).message);
    if (Array.isArray(d)) return d.map((e) => (e && typeof e === "object" && "msg" in e ? e.msg : String(e))).join(" ; ");
  }
  return fallback;
}

export async function apiFetch<T>(path: string, init: RequestInit & { token?: string | null } = {}): Promise<T> {
  const headers = new Headers(init.headers);
  if (init.token) headers.set("Authorization", `Bearer ${init.token}`);
  if (init.body && !(init.body instanceof FormData) && !headers.has("Content-Type")) {
    headers.set("Content-Type", "application/json");
  }
  const res = await fetch(API + path, { ...init, headers });
  const ct = res.headers.get("content-type") || "";
  const body = ct.includes("application/json") ? await res.json() : null;
  if (!res.ok) throw new ApiError(res.status, detailMessage(body, `Erreur ${res.status}`), body);
  return body as T;
}

export async function apiBlob(path: string, token?: string | null): Promise<Blob> {
  const res = await fetch(API + path, { headers: token ? { Authorization: `Bearer ${token}` } : {} });
  if (!res.ok) throw new ApiError(res.status, `Erreur ${res.status}`);
  return res.blob();
}

// ---------------------------------------------------------------- Types
export type Language = {
  id: number;
  iso_code: string;
  name_fr: string;
  native_name: string;
  collection_enabled: boolean;
  variants: { id: number; code: string; name: string }[];
};

export type Prompt = {
  id: number;
  kind: "sentence" | "image" | "free" | "quiz" | "game";
  domain: string;
  text_ref: string | null;
  intent: string | null;
  params: Record<string, string>;
  image: { id: number; concept: string; alt_fr: string; url: string } | null;
};

export type Intent = { id: number; code: string; domain: string; label_fr: string; parameters: string[] };

export type User = { id: string; pseudonym: string; username: string | null; roles: string[]; has_speaker_profile: boolean };

export type Annotation = {
  id: number;
  source: string;
  transcription: string | null;
  translation_fr: string | null;
  intent: string | null;
  params: Record<string, string>;
  speech_start_s: number | null;
  speech_end_s: number | null;
  notes: string | null;
};

export type RecordingOut = {
  id: string;
  code: string;
  language: string;
  mode: string;
  status: "pending_annotation" | "annotated" | "validated" | "rejected" | "withdrawn";
  duration_s: number;
  speech_start_s: number | null;
  speech_end_s: number | null;
  prompt_id?: number | null;
  prompt_text: string | null;
  intent: string | null;
  quality: { warnings?: string[]; peak?: number };
  received_at: string;
  annotation: Annotation | null;
  duplicate: boolean;
};

export type ConsentOut = {
  id: string;
  document_version: string;
  uses: string[];
  granted_at: string;
  withdrawn_at: string | null;
  withdrawal_code: string | null;
};

export const STATUS_LABEL: Record<string, string> = {
  pending_annotation: "À annoter",
  annotated: "À valider",
  validated: "Validé",
  rejected: "Rejeté",
  withdrawn: "Retiré",
};
