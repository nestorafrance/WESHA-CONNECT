// WESHA CONNECT — Recherche d'entreprise par SIRET / SIREN / nom
// Source : API Recherche d'entreprises (État, données publiques, sans clé).
// Appel réservé aux utilisateurs connectés (JWT vérifié par Supabase).
// Les noms des dirigeants ne sont PAS renvoyés : on indique seulement si le
// nom du déclarant figure parmi eux (présomption, jamais une preuve).
import { createClient } from 'npm:@supabase/supabase-js@2';

const ALLOWED = ['https://wesha-connect.netlify.app', 'http://localhost:5173', 'http://localhost:4173'];
function cors(req: Request) {
  const o = req.headers.get('origin') ?? '';
  return {
    'Access-Control-Allow-Origin': ALLOWED.includes(o) || o.endsWith('--wesha-connect.netlify.app') ? o : ALLOWED[0],
    'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
    'Access-Control-Allow-Methods': 'POST, OPTIONS',
    'Vary': 'Origin',
  };
}

const FORMS: Record<string, string> = {
  '1000': 'Entrepreneur individuel', '5498': 'EURL', '5499': 'SARL', '5710': 'SAS', '5720': 'SASU',
  '5599': 'SA', '5505': 'SA', '5202': 'SNC', '6540': 'SCI', '9220': 'Association',
};

const norm = (s: string) =>
  s.normalize('NFD').replace(/[̀-ͯ]/g, '').toUpperCase().replace(/[^A-Z]/g, '');

Deno.serve(async (req) => {
  const headers = { ...cors(req), 'Content-Type': 'application/json' };
  if (req.method === 'OPTIONS') return new Response('ok', { headers });
  try {
    const { q } = await req.json();
    const query = String(q ?? '').replace(/\s/g, '').trim() || String(q ?? '').trim();
    if (!query || query.length < 3 || query.length > 100) {
      return new Response(JSON.stringify({ error: 'Saisissez un SIRET (14 chiffres), un SIREN (9 chiffres) ou un nom.' }), { status: 400, headers });
    }
    const isNumber = /^\d+$/.test(query);
    const url = `https://recherche-entreprises.api.gouv.fr/search?q=${encodeURIComponent(isNumber ? query : String(q).trim())}&page=1&per_page=5`;
    const r = await fetch(url, { headers: { Accept: 'application/json' } });
    if (r.status === 429) {
      return new Response(JSON.stringify({ error: 'Le service public est momentanément saturé. Réessayez dans une minute.' }), { status: 503, headers });
    }
    if (!r.ok) {
      return new Response(JSON.stringify({ error: 'Le répertoire officiel ne répond pas. Réessayez plus tard.' }), { status: 502, headers });
    }
    const data = await r.json();

    // nom du déclarant, pour la présomption « dirigeant listé »
    let declarant = '';
    const auth = req.headers.get('Authorization') ?? '';
    if (auth) {
      const sb = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_ANON_KEY')!, {
        global: { headers: { Authorization: auth } },
      });
      const { data: u } = await sb.auth.getUser();
      if (u?.user) {
        const { data: p } = await sb.from('profiles').select('first_name, last_name').eq('id', u.user.id).maybeSingle();
        if (p) declarant = norm(`${p.first_name}${p.last_name}`);
      }
    }

    // deno-lint-ignore no-explicit-any
    const results = (data.results ?? []).map((e: any) => {
      // deno-lint-ignore no-explicit-any
      const etab = (e.matching_etablissements ?? []).find((m: any) => query.length === 14 && m.siret === query) ?? null;
      const siege = e.siege ?? {};
      const place = etab ?? siege;
      // deno-lint-ignore no-explicit-any
      const dirigeants = (e.dirigeants ?? []).filter((d: any) => d.type_dirigeant === 'personne physique');
      const listed =
        declarant.length > 3 &&
        // deno-lint-ignore no-explicit-any
        dirigeants.some((d: any) => {
          const n = norm(`${d.prenoms ?? ''}${d.nom ?? ''}`);
          const n2 = norm(`${(d.prenoms ?? '').split(' ')[0]}${d.nom ?? ''}`);
          return n === declarant || n2 === declarant;
        });
      return {
        siren: e.siren,
        siret: place.siret ?? siege.siret ?? null,
        legal_name: e.nom_raison_sociale || e.nom_complet,
        display_name: e.nom_complet,
        legal_form: FORMS[String(e.nature_juridique)] ?? `Forme ${e.nature_juridique ?? 'inconnue'}`,
        naf_code: e.activite_principale ?? place.activite_principale ?? null,
        admin_state: e.etat_administratif ?? null,
        establishment_state: place.etat_administratif ?? null,
        address: place.adresse ?? null,
        postal_code: place.code_postal ?? null,
        city: place.libelle_commune ?? null,
        is_head_office: !etab || etab.siret === siege.siret,
        directors_count: dirigeants.length,
        declarant_listed_as_director: listed,
      };
    });
    return new Response(JSON.stringify({ results, source: 'API Recherche d’entreprises (data.gouv.fr)' }), { headers });
  } catch (_e) {
    return new Response(JSON.stringify({ error: 'Recherche impossible pour le moment.' }), { status: 500, headers });
  }
});
