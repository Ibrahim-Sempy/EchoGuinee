"use client";
// État persistant du contributeur sur l'appareil (localStorage) et session équipe (sessionStorage).
import { apiFetch, type User } from "./api";

const K = {
  lang: "eg.lang",
  token: "eg.device.token",
  user: "eg.device.user",
  consent: "eg.consent",
  speaker: "eg.speaker",
  staff: "eg.staff",
};

export type LocalConsent = { id: string; version: string; uses: string[]; code: string; granted_at: string; withdrawn?: boolean };
export type LocalSpeaker = { code: string; gender?: string | null; age_band?: string | null; region?: string | null };

function read<T>(key: string, store: Storage = localStorage): T | null {
  if (typeof window === "undefined") return null;
  try {
    const v = store.getItem(key);
    return v ? (JSON.parse(v) as T) : null;
  } catch {
    return null;
  }
}
function write(key: string, value: unknown, store: Storage = localStorage) {
  if (value === null || value === undefined) store.removeItem(key);
  else store.setItem(key, JSON.stringify(value));
}

export const session = {
  get lang(): string | null {
    return read<string>(K.lang);
  },
  set lang(v: string | null) {
    write(K.lang, v);
  },
  get token(): string | null {
    return read<string>(K.token);
  },
  get user(): User | null {
    return read<User>(K.user);
  },
  get consent(): LocalConsent | null {
    return read<LocalConsent>(K.consent);
  },
  set consent(v: LocalConsent | null) {
    write(K.consent, v);
  },
  get speaker(): LocalSpeaker | null {
    return read<LocalSpeaker>(K.speaker);
  },
  set speaker(v: LocalSpeaker | null) {
    write(K.speaker, v);
  },
  get activeConsent(): LocalConsent | null {
    const c = this.consent;
    return c && !c.withdrawn ? c : null;
  },
};

/** Inscrit anonymement l'appareil si nécessaire (aucune donnée personnelle). Nécessite une connexion. */
export async function ensureDevice(): Promise<string> {
  const existing = session.token;
  if (existing) return existing;
  const res = await apiFetch<{ token: string; user: User }>("/auth/device", {
    method: "POST",
    body: JSON.stringify({ device_label: navigator.userAgent.slice(0, 100) }),
  });
  write(K.token, res.token);
  write(K.user, res.user);
  return res.token;
}

// ---------------------------------------------------------------- Équipe
export type StaffSession = { token: string; user: User };

export const staff = {
  get(): StaffSession | null {
    return typeof window === "undefined" ? null : read<StaffSession>(K.staff, sessionStorage);
  },
  set(v: StaffSession | null) {
    write(K.staff, v, sessionStorage);
  },
  has(role: string): boolean {
    const s = this.get();
    return !!s && (s.user.roles.includes(role) || s.user.roles.includes("admin"));
  },
};
