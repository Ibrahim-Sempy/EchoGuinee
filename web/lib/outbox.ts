"use client";
// File d'envoi hors ligne (IndexedDB).
// - Chaque contribution est écrite sur l'appareil AVANT toute tentative d'envoi.
// - L'identifiant (UUID) est créé sur l'appareil : un renvoi après coupure ne crée pas de doublon
//   (le serveur répond 200 « duplicate » au lieu de 201).
// - Erreur réseau / 5xx → réessai plus tard ; refus métier (4xx) → « à corriger », jamais supprimé en silence.
import { API, ApiError } from "./api";
import { session } from "./session";

export type OutboxStatus = "draft" | "pending" | "sending" | "sent" | "failed";

export type RecordingMeta = {
  id: string;
  language: string;
  consent_id: string;
  mode: "guided" | "free" | "image" | "game" | "quiz" | "tale";
  prompt_id: number | null;
  context: Record<string, unknown>;
  client_created_at: string;
  transcription?: string | null;
  translation_fr?: string | null;
  replaces?: string | null; // « Refaire » : remplace une de mes voix déjà reçues
};

export type TextMeta = {
  id: string;
  language: string;
  kind: string;
  text: string;
  source_text?: string | null;
  source_language?: string | null;
  intent?: string | null;
  image_id?: number | null;
};

export type OutboxItem = {
  id: string;
  kind: "recording" | "text";
  status: OutboxStatus;
  meta: RecordingMeta | TextMeta;
  audio?: Blob; // supprimé après confirmation d'envoi pour libérer l'espace
  duration?: number;
  label: string;
  attempts: number;
  error?: string;
  serverCode?: string;
  createdAt: string;
  updatedAt: string;
};

const DB_NAME = "echoguinee";
const STORE = "outbox";

function openDb(): Promise<IDBDatabase> {
  return new Promise((resolve, reject) => {
    const req = indexedDB.open(DB_NAME, 1);
    req.onupgradeneeded = () => {
      const store = req.result.createObjectStore(STORE, { keyPath: "id" });
      store.createIndex("status", "status");
    };
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error);
  });
}

async function tx<T>(mode: IDBTransactionMode, fn: (s: IDBObjectStore) => IDBRequest<T> | void): Promise<T | undefined> {
  const db = await openDb();
  return new Promise((resolve, reject) => {
    const t = db.transaction(STORE, mode);
    const req = fn(t.objectStore(STORE));
    t.oncomplete = () => {
      db.close();
      resolve(req ? (req as IDBRequest<T>).result : undefined);
    };
    t.onerror = () => reject(t.error);
    t.onabort = () => reject(t.error);
  });
}

export const outbox = {
  async put(item: OutboxItem) {
    item.updatedAt = new Date().toISOString();
    await tx("readwrite", (s) => s.put(item));
    notify();
  },
  async get(id: string) {
    return tx<OutboxItem>("readonly", (s) => s.get(id));
  },
  async all(): Promise<OutboxItem[]> {
    const items = (await tx<OutboxItem[]>("readonly", (s) => s.getAll())) || [];
    return items.sort((a, b) => b.createdAt.localeCompare(a.createdAt));
  },
  async remove(id: string) {
    await tx("readwrite", (s) => s.delete(id));
    notify();
  },
  /** Demande au navigateur de ne pas effacer le stockage local en cas de manque d'espace. */
  async persist() {
    try {
      await navigator.storage?.persist?.();
    } catch {
      /* facultatif */
    }
  },
};

// ---------------------------------------------------------------- Synchronisation
let syncing: Promise<SyncResult> | null = null;
export type SyncResult = { sent: number; failed: number; waiting: number };

const listeners = new Set<() => void>();
export function onOutboxChange(fn: () => void) {
  listeners.add(fn);
  return () => {
    listeners.delete(fn);
  };
}
function notify() {
  listeners.forEach((fn) => fn());
}

async function sendOne(item: OutboxItem, token: string): Promise<{ code?: string }> {
  if (item.kind === "recording") {
    const form = new FormData();
    form.append("metadata", JSON.stringify(item.meta));
    form.append("audio", item.audio!, `${item.id}.wav`);
    const res = await fetch(`${API}/recordings`, { method: "POST", body: form, headers: { Authorization: `Bearer ${token}` } });
    const body = await res.json().catch(() => null);
    if (!res.ok) throw new ApiError(res.status, body?.detail ? String(body.detail) : `Erreur ${res.status}`);
    return { code: body?.code };
  }
  const res = await fetch(`${API}/texts`, {
    method: "POST",
    body: JSON.stringify(item.meta),
    headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
  });
  const body = await res.json().catch(() => null);
  if (!res.ok) throw new ApiError(res.status, body?.detail ? String(body.detail) : `Erreur ${res.status}`);
  return {};
}

export function syncOutbox(): Promise<SyncResult> {
  if (syncing) return syncing;
  syncing = (async () => {
    const result: SyncResult = { sent: 0, failed: 0, waiting: 0 };
    const token = session.token;
    const items = (await outbox.all()).filter((i) => i.status === "pending" || i.status === "sending");
    if (!token || !navigator.onLine) {
      result.waiting = items.length;
      return result;
    }
    for (const item of items.reverse()) {
      item.status = "sending";
      item.attempts += 1;
      await outbox.put(item);
      try {
        const { code } = await sendOne(item, token);
        item.status = "sent";
        item.serverCode = code;
        item.error = undefined;
        delete item.audio; // l'original est désormais conservé côté serveur
        result.sent++;
      } catch (e) {
        if (e instanceof ApiError && e.status >= 400 && e.status < 500 && e.status !== 401 && e.status !== 408 && e.status !== 429) {
          item.status = "failed";
          item.error = e.message;
          result.failed++;
        } else {
          item.status = "pending"; // réseau coupé ou serveur indisponible : réessai automatique
          item.error = e instanceof Error ? e.message : String(e);
          result.waiting++;
        }
      }
      await outbox.put(item);
    }
    return result;
  })().finally(() => {
    syncing = null;
  });
  return syncing;
}

/** Lance la synchronisation au retour du réseau et périodiquement. */
export function startAutoSync() {
  const run = () => void syncOutbox().catch(() => undefined);
  window.addEventListener("online", run);
  const t = window.setInterval(run, 30_000);
  run();
  return () => {
    window.removeEventListener("online", run);
    window.clearInterval(t);
  };
}

export function uuid(): string {
  return crypto.randomUUID();
}
