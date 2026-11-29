import { createContext, useCallback, useContext, useEffect, useMemo, useState, type ReactNode } from 'react';
import type { Session } from '@supabase/supabase-js';
import { clearOffline } from './offline';
import { must, supabase } from './supabase';

export interface Org {
  id: string;
  legal_name: string;
  siren: string | null;
  naf_code: string | null;
  verification: 'pending' | 'verified' | 'rejected' | 'suspended';
  is_demo: boolean;
}
export interface Membership {
  id: string;
  organization_id: string;
  role: 'owner' | 'admin' | 'manager' | 'technician' | 'guest';
  job_title: string | null;
  organizations: Org;
}
export interface Profile {
  id: string;
  first_name: string;
  last_name: string;
  phone: string | null;
  avail_from: string;
  avail_to: string;
}

interface Ctx {
  ready: boolean;
  session: Session | null;
  userId: string | null;
  email: string | null;
  profile: Profile | null;
  memberships: Membership[];
  current: Membership | null;
  isManager: boolean;
  isOwnerAdmin: boolean;
  isAdmin: boolean;
  managerOrgIds: string[];
  setCurrentOrg: (id: string) => void;
  reload: () => Promise<void>;
  signOut: () => Promise<void>;
}

const SessionCtx = createContext<Ctx | null>(null);
const ORG_KEY = 'wesha-current-org';

export function SessionProvider({ children }: { children: ReactNode }) {
  const [session, setSession] = useState<Session | null>(null);
  const [ready, setReady] = useState(false);
  const [profile, setProfile] = useState<Profile | null>(null);
  const [memberships, setMemberships] = useState<Membership[]>([]);
  const [isAdmin, setIsAdmin] = useState(false);
  const [orgId, setOrgId] = useState<string | null>(() => {
    try { return localStorage.getItem(ORG_KEY); } catch { return null; }
  });

  const load = useCallback(async (s: Session | null) => {
    if (!s) {
      setProfile(null);
      setMemberships([]);
      setIsAdmin(false);
      return;
    }
    const uid = s.user.id;
    const [p, m, a] = await Promise.all([
      must(supabase.from('profiles').select('id, first_name, last_name, phone, avail_from, avail_to').eq('id', uid).maybeSingle()),
      must(
        supabase
          .from('memberships')
          .select('id, organization_id, role, job_title, organizations(id, legal_name, siren, naf_code, verification, is_demo)')
          .eq('user_id', uid)
          .eq('status', 'active'),
      ),
      must(supabase.from('platform_admins').select('user_id').eq('user_id', uid)),
    ]);
    setProfile(p as Profile | null);
    setMemberships(((m ?? []) as unknown as Membership[]).filter((x) => x.organizations));
    setIsAdmin(((a ?? []) as unknown[]).length > 0);
  }, []);

  useEffect(() => {
    let alive = true;
    supabase.auth.getSession().then(async ({ data }) => {
      if (!alive) return;
      setSession(data.session);
      try { await load(data.session); } catch { /* affichage géré plus loin */ }
      setReady(true);
    });
    const { data: sub } = supabase.auth.onAuthStateChange((event, s) => {
      setSession(s);
      if (event === 'SIGNED_IN' || event === 'SIGNED_OUT' || event === 'USER_UPDATED') {
        void load(s).catch(() => undefined);
      }
    });
    return () => {
      alive = false;
      sub.subscription.unsubscribe();
    };
  }, [load]);

  const current = useMemo(
    () => memberships.find((m) => m.organization_id === orgId) ?? memberships[0] ?? null,
    [memberships, orgId],
  );

  const value: Ctx = {
    ready,
    session,
    userId: session?.user.id ?? null,
    email: session?.user.email ?? null,
    profile,
    memberships,
    current,
    isManager: !!current && ['owner', 'admin', 'manager'].includes(current.role),
    isOwnerAdmin: !!current && ['owner', 'admin'].includes(current.role),
    isAdmin,
    managerOrgIds: memberships.filter((m) => ['owner', 'admin', 'manager'].includes(m.role)).map((m) => m.organization_id),
    setCurrentOrg: (id) => {
      setOrgId(id);
      try { localStorage.setItem(ORG_KEY, id); } catch { /* stockage indisponible */ }
    },
    reload: () => load(session),
    signOut: async () => {
      await clearOffline(); // la copie hors ligne part avec la session
      await supabase.auth.signOut();
      setSession(null);
      await load(null);
    },
  };
  return <SessionCtx.Provider value={value}>{children}</SessionCtx.Provider>;
}

export function useSession(): Ctx {
  const c = useContext(SessionCtx);
  if (!c) throw new Error('SessionProvider manquant');
  return c;
}
