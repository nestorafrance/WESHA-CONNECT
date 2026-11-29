import { vault } from './offline';
import { must, supabase } from './supabase';

/** Contexte d'une intervention de relevé (chantier, ascenseurs, niveaux, portes). */
export interface SurveyCtx {
  intervention: { id: string; title: string; organization_id: string; site_id: string };
  siteName: string;
  structures: { id: string; label: string }[];
  levels: { id: string; structure_id: string; label: string; sort_order: number }[];
  accesses: { id: string; level_id: string; structure_id: string; face: string; access_type: string; added_on_site: boolean }[];
}

/** Contexte de l'intervention : en ligne, puis copie chiffrée pour le terrain sans réseau. */
export async function loadSurveyContext(intId: string, userId: string): Promise<{ ctx: SurveyCtx; savedAt: number | null }> {
  const key = `survey:${intId}`;
  try {
    if (!navigator.onLine) throw new Error('offline');
    const it = await must(supabase.from('interventions').select('id, title, organization_id, site_id').eq('id', intId).single()) as SurveyCtx['intervention'];
    const site = await must(supabase.from('sites').select('name').eq('id', it.site_id).single()) as { name: string };
    const structures = await must(supabase.from('survey_structures').select('id, label').eq('site_id', it.site_id).eq('organization_id', it.organization_id).order('label')) as SurveyCtx['structures'];
    const levels = await must(supabase.from('survey_levels').select('id, structure_id, label, sort_order').eq('site_id', it.site_id).eq('organization_id', it.organization_id).order('sort_order')) as SurveyCtx['levels'];
    const accesses = await must(supabase.from('survey_accesses').select('id, level_id, structure_id, face, access_type, added_on_site').eq('site_id', it.site_id).eq('organization_id', it.organization_id)) as SurveyCtx['accesses'];
    const ctx = { intervention: it, siteName: site.name, structures, levels, accesses };
    try { await vault.save(key, userId, ctx, 7); } catch { /* stockage plein : on continue en ligne */ }
    return { ctx, savedAt: null };
  } catch (e) {
    const local = await vault.load<SurveyCtx>(key, userId);
    if (local) return { ctx: local.data, savedAt: local.savedAt };
    throw e;
  }
}

