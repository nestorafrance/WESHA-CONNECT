import { useEffect, useState } from 'react';
import { deviceKey } from './offline';
import { isPermanentServerError, newItem, processQueue, type QueueItem, type SurveyPayload } from './queueCore';
import { humanError, supabase } from './supabase';

/**
 * File d'attente des relevés sur l'appareil (IndexedDB), chiffrée avec la
 * clé non exportable de l'appareil. Survit à la fermeture de l'application
 * et au redémarrage du téléphone. Envoi automatique au retour du réseau.
 */

const DB = 'wesha-queue';
function openDb(): Promise<IDBDatabase> {
  return new Promise((resolve, reject) => {
    const r = indexedDB.open(DB, 1);
    r.onupgradeneeded = () => { r.result.createObjectStore('ops'); r.result.createObjectStore('blobs'); };
    r.onsuccess = () => resolve(r.result);
    r.onerror = () => reject(r.error);
  });
}
function req<T>(store: string, mode: IDBTransactionMode, fn: (s: IDBObjectStore) => IDBRequest<T>): Promise<T> {
  return openDb().then((db) => new Promise<T>((resolve, reject) => {
    const t = db.transaction(store, mode);
    const q = fn(t.objectStore(store));
    t.oncomplete = () => resolve(q.result);
    t.onerror = () => reject(t.error ?? q.error);
  }));
}
interface Sealed { iv: Uint8Array; ct: ArrayBuffer }
async function seal(data: ArrayBuffer): Promise<Sealed> {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  return { iv, ct: await crypto.subtle.encrypt({ name: 'AES-GCM', iv }, await deviceKey(), data) };
}
async function open(s: Sealed): Promise<ArrayBuffer> {
  return crypto.subtle.decrypt({ name: 'AES-GCM', iv: s.iv as BufferSource }, await deviceKey(), s.ct);
}
const enc = new TextEncoder(), dec = new TextDecoder();

async function saveItem(it: QueueItem) {
  const s = await seal(enc.encode(JSON.stringify(it)).buffer as ArrayBuffer);
  await req('ops', 'readwrite', (st) => st.put(s, it.opId));
  emit();
}
export async function listQueue(): Promise<QueueItem[]> {
  const all = (await req('ops', 'readonly', (st) => st.getAll())) as Sealed[];
  const out: QueueItem[] = [];
  for (const s of all) {
    try { out.push(JSON.parse(dec.decode(await open(s))) as QueueItem); } catch { /* clé d'un autre appareil / donnée altérée : ignorée, jamais envoyée */ }
  }
  return out.sort((a, b) => a.createdAt - b.createdAt);
}
async function saveBlob(opId: string, b: Blob) {
  const s = await seal(await b.arrayBuffer());
  await req('blobs', 'readwrite', (st) => st.put({ ...s, type: b.type }, opId));
}
async function loadBlob(opId: string): Promise<Blob | null> {
  const s = (await req('blobs', 'readonly', (st) => st.get(opId))) as (Sealed & { type: string }) | undefined;
  return s ? new Blob([await open(s)], { type: s.type }) : null;
}
export async function localPhotoUrl(opId: string): Promise<string | null> {
  try { const b = await loadBlob(opId); return b ? URL.createObjectURL(b) : null; } catch { return null; }
}

/** Enregistre un relevé sur l'appareil (immédiat, sans réseau), puis tente l'envoi. */
export async function enqueueSurvey(userId: string, p: Omit<SurveyPayload, 'hasBlob' | 'blobPath' | 'recordedAt'>, blob?: Blob): Promise<QueueItem> {
  const opId = crypto.randomUUID();
  const ext = blob?.type === 'image/png' ? 'png' : 'jpg';
  const payload: SurveyPayload = {
    ...p, recordedAt: new Date().toISOString(), hasBlob: !!blob,
    blobPath: blob ? `${p.org}/${p.site}/${p.access}/${opId}.${ext}` : null,
  };
  if (blob) await saveBlob(opId, blob);
  const it = newItem(userId, opId, payload);
  await saveItem(it);
  void flushQueue(userId);
  return it;
}

let running: Promise<unknown> | null = null;
let again = false;
export function flushQueue(userId: string): Promise<unknown> {
  if (!navigator.onLine) return Promise.resolve();
  if (running) { again = true; return running; }   // un relevé ajouté pendant un envoi part juste après
  running = (async () => {
    try {
     do {
      again = false;
      const items = await listQueue();
      await processQueue(items, userId, {
        save: saveItem,
        message: humanError,
        isPermanent: isPermanentServerError,
        upload: async (it) => {
          const b = await loadBlob(it.opId);
          if (!b) throw new Error('INVALID_INPUT: photo introuvable sur l’appareil');
          const up = await supabase.storage.from('survey-media').upload(it.payload.blobPath!, b, { contentType: b.type, upsert: false });
          // déjà déposée lors d'un essai précédent interrompu : on continue
          if (up.error && !/exist|duplicate|409/i.test(up.error.message)) throw up.error;
        },
        // appel direct : on garde le code d'erreur brut (FORBIDDEN…) pour distinguer refus et coupure
        send: async (it) => {
          const { data, error } = await supabase.rpc('record_survey', {
            p_access: it.payload.access, p_category: 'brut', p_vals: it.payload.vals, p_client_op: it.opId,
            p_method: it.payload.method, p_int: it.payload.intervention, p_position: it.payload.position,
            p_photo: it.payload.blobPath, p_note: it.payload.note, p_recorded_at: it.payload.recordedAt,
          });
          if (error) throw error;
          return data as string;
        },
      });
     } while (again && navigator.onLine);
    } finally { running = null; }
  })();
  return running;
}

/** Retire de l'appareil ce qui est envoyé depuis plus de 7 jours (jamais ce qui ne l'est pas). */
export async function pruneSent(): Promise<void> {
  const limit = Date.now() - 7 * 86_400_000;
  for (const it of await listQueue()) {
    if (it.status === 'envoye' && it.createdAt < limit) {
      await req('ops', 'readwrite', (st) => st.delete(it.opId));
      await req('blobs', 'readwrite', (st) => st.delete(it.opId));
    }
  }
}

const subs = new Set<() => void>();
function emit() { subs.forEach((f) => f()); }

export function useQueue(userId: string | null) {
  const [items, setItems] = useState<QueueItem[]>([]);
  useEffect(() => {
    if (!userId) return;
    let alive = true;
    const load = () => void listQueue().then((l) => alive && setItems(l.filter((i) => i.userId === userId))).catch(() => {});
    subs.add(load); load();
    const online = () => void flushQueue(userId);
    window.addEventListener('online', online);
    const t = window.setInterval(() => void flushQueue(userId), 60_000);
    void flushQueue(userId);
    return () => { alive = false; subs.delete(load); window.removeEventListener('online', online); window.clearInterval(t); };
  }, [userId]);
  return items;
}
