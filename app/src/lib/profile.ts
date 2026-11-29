import { useEffect, useState } from 'react';
import type { ProfileKey } from './format';
import { useSession } from './session';
import { rpc, supabase } from './supabase';

/**
 * Profil « d'accueil » de l'utilisateur pour l'entreprise courante :
 * - administrateur WESHA,
 * - chef d'entreprise (owner / admin / manager) d'une entreprise qui travaille sur les chantiers,
 * - technicien,
 * - client ou fournisseur si son organisation n'apparaît sur les chantiers qu'à ce titre.
 */
export function useHomeProfile(): ProfileKey | null {
  const s = useSession();
  const orgId = s.current?.organization_id;
  const [kinds, setKinds] = useState<string[] | null>(null);
  useEffect(() => {
    if (!orgId) { setKinds([]); return; }
    let alive = true;
    supabase.from('site_participants').select('kind').eq('organization_id', orgId).then(({ data, error }) => {
      if (!alive) return;
      setKinds(error ? [] : ((data ?? []) as { kind: string }[]).map((r) => r.kind));
    });
    return () => { alive = false; };
  }, [orgId]);
  if (!s.current) return s.isAdmin ? 'admin' : null;
  if (kinds === null) return null;
  const onlyAs = (k: string) => kinds.length > 0 && kinds.every((x) => x === k);
  if (onlyAs('client')) return 'client';
  if (onlyAs('fournisseur')) return 'fournisseur';
  if (s.isOwnerAdmin) return 'chef';
  if (s.current.role === 'manager') return 'charge_affaires';
  if (s.current.role === 'guest') return 'secretaire';
  if (s.current.role === 'technician') return 'technicien';
  return s.isAdmin ? 'admin' : 'technicien';
}

/** Profil sur un chantier donné, calculé par la base (règles d'accès). */
export function useSiteProfile(siteId: string, fallback: ProfileKey): ProfileKey | null {
  const [p, setP] = useState<ProfileKey | null>(null);
  useEffect(() => {
    let alive = true;
    rpc<string | null>('my_site_profile', { p_site: siteId })
      .then((r) => alive && setP(((r as ProfileKey) ?? fallback)))
      .catch(() => alive && setP(fallback)); // base pas encore à jour
    return () => { alive = false; };
  }, [siteId, fallback]);
  return p;
}
