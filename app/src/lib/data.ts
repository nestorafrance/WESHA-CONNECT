import { must, rpc, supabase } from './supabase';

export interface Intervention {
  id: string;
  organization_id: string;
  site_id: string;
  job_id: string | null;
  title: string;
  kind: string;
  zone: string | null;
  equipment: string | null;
  status: string;
  go_required: boolean;
  go_status: string;
  go_decider_org_id: string;
  date_requested: string | null;
  date_planned: string | null;
  date_confirmed: string | null;
  date_actual: string | null;
  start_time: string | null;
  progress: number;
  shared: boolean;
  notes: string | null;
  sites?: { name: string; city: string | null } | null;
  exec?: { legal_name: string } | null;
  decider?: { legal_name: string } | null;
}

export const INT_SELECT =
  '*, sites(name, city), exec:organizations!interventions_organization_id_fkey(legal_name), decider:organizations!interventions_go_decider_org_id_fkey(legal_name)';

export interface Site {
  id: string;
  owner_org_id: string;
  name: string;
  reference: string | null;
  address: string | null;
  postal_code: string | null;
  city: string | null;
  client_name: string | null;
  access_notes: string | null;
  parking_notes: string | null;
  delivery_notes: string | null;
  hours: string | null;
  amenities: string | null;
  safety_notes: string | null;
  contacts: string | null;
  latitude: number | null;
  longitude: number | null;
  owner?: { legal_name: string } | null;
}
export const SITE_SELECT = '*, owner:organizations!sites_owner_org_id_fkey(legal_name)';

export type ParticipantKind = 'entreprise' | 'client' | 'fournisseur';
export interface Participant {
  organization_id: string;
  role_label: string;
  kind?: ParticipantKind;
  organizations: { legal_name: string } | null;
}

export async function loadParticipants(siteId: string): Promise<Participant[]> {
  try {
    return (await must(
      supabase.from('site_participants').select('organization_id, role_label, kind, organizations(legal_name)').eq('site_id', siteId),
    )) as unknown as Participant[];
  } catch {
    // base pas encore à jour (colonne « kind » absente) : tout le monde est « entreprise »
    return (await must(
      supabase.from('site_participants').select('organization_id, role_label, organizations(legal_name)').eq('site_id', siteId),
    )) as unknown as Participant[];
  }
}

export interface Member {
  id: string;
  user_id: string;
  role: string;
  job_title: string | null;
  status: string;
  function_code?: string | null;
  trade_code?: string | null;
  btp_card_required?: boolean;
  name: string;
  phone: string | null;
}

/** Membres d'une entreprise avec leurs noms (visibles des seuls collègues) */
export async function loadMembers(orgId: string, includeRevoked = false): Promise<Member[]> {
  const build = (cols: string) => {
    let q = supabase.from('memberships').select(cols).eq('organization_id', orgId);
    if (!includeRevoked) q = q.eq('status', 'active');
    return q;
  };
  let ms: Omit<Member, 'name' | 'phone'>[] = [];
  // colonnes ajoutées par étapes : on retombe sur les plus anciennes si la base n'est pas encore à jour
  for (const cols of ['id, user_id, role, job_title, status, function_code, trade_code, btp_card_required',
    'id, user_id, role, job_title, status, function_code, trade_code', 'id, user_id, role, job_title, status']) {
    try { ms = (await must(build(cols))) as unknown as Omit<Member, 'name' | 'phone'>[]; break; } catch { /* colonne absente */ }
  }
  const ids = ms.map((m) => m.user_id);
  const ps = ids.length
    ? ((await must(supabase.from('profiles').select('id, first_name, last_name, phone').in('id', ids))) as {
        id: string; first_name: string; last_name: string; phone: string | null;
      }[])
    : [];
  return ms.map((m) => {
    const p = ps.find((x) => x.id === m.user_id);
    return { ...m, name: p ? `${p.first_name} ${p.last_name}`.trim() || 'Sans nom' : 'Membre', phone: p?.phone ?? null };
  });
}

/** Compression d'une photo de chantier (max 1600 px, JPEG) */
export async function compressImage(file: File): Promise<Blob> {
  try {
    const bmp = await createImageBitmap(file);
    const scale = Math.min(1, 1600 / Math.max(bmp.width, bmp.height));
    const c = document.createElement('canvas');
    c.width = Math.round(bmp.width * scale);
    c.height = Math.round(bmp.height * scale);
    c.getContext('2d')!.drawImage(bmp, 0, 0, c.width, c.height);
    const blob = await new Promise<Blob | null>((r) => c.toBlob(r, 'image/jpeg', 0.82));
    return blob ?? file;
  } catch {
    return file;
  }
}

export async function uploadPhoto(opts: {
  siteId: string; orgId: string; file: File; category: string; caption?: string; interventionId?: string | null; shared?: boolean;
  materialRequestId?: string | null;
}) {
  const blob = await compressImage(opts.file);
  const path = `${opts.siteId}/${crypto.randomUUID()}.jpg`;
  const up = await supabase.storage.from('site-media').upload(path, blob, { contentType: 'image/jpeg' });
  if (up.error) throw up.error;
  const id = await rpc<string>('register_media', {
    p_site: opts.siteId, p_org: opts.orgId, p_path: path, p_category: opts.category,
    p_caption: opts.caption || null, p_int: opts.interventionId || null, p_shared: opts.shared ?? true,
  });
  if (opts.materialRequestId) await rpc('attach_media_to_material_request', { p_media: id, p_req: opts.materialRequestId });
  return id;
}

export async function signedUrls(paths: string[]): Promise<Record<string, string>> {
  if (!paths.length) return {};
  const { data } = await supabase.storage.from('site-media').createSignedUrls(paths, 900);
  const out: Record<string, string> = {};
  (data ?? []).forEach((d) => { if (d.path && d.signedUrl) out[d.path] = d.signedUrl; });
  return out;
}
