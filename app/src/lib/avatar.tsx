import { useEffect, useState } from 'react';
import { supabase } from './supabase';

/**
 * Photos de profil (§127). Le serveur ne renvoie que les photos que
 * l'utilisateur connecté a le droit de voir (accord + visibilité choisie
 * par la personne). Sans photo visible : initiales.
 */
export function useAvatars(userIds: string[]): Record<string, string> {
  const key = [...new Set(userIds)].sort().join(',');
  const [urls, setUrls] = useState<Record<string, string>>({});
  useEffect(() => {
    let alive = true;
    const ids = key ? key.split(',') : [];
    if (!ids.length) { setUrls({}); return; }
    (async () => {
      const { data, error } = await supabase.rpc('visible_profile_photos', { p_users: ids });
      if (error || !data?.length) { if (alive) setUrls({}); return; }
      const rows = data as { user_id: string; photo_path: string }[];
      const signed = await supabase.storage.from('profile-photos').createSignedUrls(rows.map((r) => r.photo_path), 600);
      const out: Record<string, string> = {};
      rows.forEach((r, i) => { const u = signed.data?.[i]?.signedUrl; if (u) out[r.user_id] = u; });
      if (alive) setUrls(out);
    })().catch(() => alive && setUrls({})); // base pas encore à jour
    return () => { alive = false; };
  }, [key]);
  return urls;
}

export function initials(name: string): string {
  const parts = name.trim().split(/\s+/).filter(Boolean);
  return ((parts[0]?.[0] ?? '') + (parts.length > 1 ? parts[parts.length - 1][0] : '')).toUpperCase() || '?';
}

export function Avatar({ name, url, size = 40 }: { name: string; url?: string | null; size?: number }) {
  return url ? (
    <img className="avatar" src={url} alt="" width={size} height={size} style={{ width: size, height: size }} />
  ) : (
    <span className="avatar avatar-initials" style={{ width: size, height: size, fontSize: size * 0.4 }} aria-hidden>
      {initials(name)}
    </span>
  );
}

/**
 * Recadrage carré et réencodage JPEG dans le téléphone.
 * Le réencodage par le canevas supprime toutes les métadonnées de la
 * photo d'origine (EXIF, dont la position GPS). Aucune analyse du visage.
 */
export async function cropToSquareJpeg(file: File, zoom = 1, size = 512): Promise<Blob> {
  const bmp = await createImageBitmap(file, { imageOrientation: 'from-image' } as ImageBitmapOptions);
  const side = Math.min(bmp.width, bmp.height) / Math.max(1, zoom);
  const sx = (bmp.width - side) / 2;
  const sy = (bmp.height - side) / 2;
  const canvas = document.createElement('canvas');
  canvas.width = size; canvas.height = size;
  const ctx = canvas.getContext('2d');
  if (!ctx) throw new Error('Image illisible.');
  ctx.drawImage(bmp, sx, sy, side, side, 0, 0, size, size);
  bmp.close();
  return await new Promise<Blob>((resolve, reject) =>
    canvas.toBlob((b) => (b ? resolve(b) : reject(new Error('Image illisible.'))), 'image/jpeg', 0.85));
}
