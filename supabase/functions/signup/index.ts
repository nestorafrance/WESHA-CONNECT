// WESHA CONNECT — Création de compte (pilote)
// Crée un compte e-mail + mot de passe directement confirmé, sans dépendre
// de l'envoi d'e-mails de Supabase (limité aux comptes de l'équipe projet).
// Limite assumée du pilote : l'adresse e-mail n'est pas prouvée. Les droits
// d'administration d'une entreprise exigent de toute façon la vérification
// du Kbis par WESHA, et une invitation exige la même adresse e-mail.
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

const EMAIL = /^[^@\s]+@[^@\s]+\.[^@\s]{2,}$/;

Deno.serve(async (req) => {
  const headers = { ...cors(req), 'Content-Type': 'application/json' };
  const fail = (status: number, error: string) => new Response(JSON.stringify({ error }), { status, headers });
  if (req.method === 'OPTIONS') return new Response('ok', { headers });
  if (req.method !== 'POST') return fail(405, 'Méthode non autorisée.');
  try {
    const b = await req.json();
    if (b.website) return fail(400, 'Requête refusée.'); // champ piège anti-robots
    const email = String(b.email ?? '').trim().toLowerCase();
    const password = String(b.password ?? '');
    const first_name = String(b.first_name ?? '').trim().slice(0, 100);
    const last_name = String(b.last_name ?? '').trim().slice(0, 100);
    const phone = String(b.phone ?? '').trim().slice(0, 30) || null;
    if (!EMAIL.test(email) || email.length > 254) return fail(400, 'Adresse e-mail invalide.');
    if (password.length < 10) return fail(400, 'Le mot de passe doit contenir au moins 10 caractères.');
    if (!/[A-Za-z]/.test(password) || !/\d/.test(password)) return fail(400, 'Le mot de passe doit contenir des lettres et des chiffres.');
    if (!first_name || !last_name) return fail(400, 'Nom et prénom obligatoires.');

    const admin = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data, error } = await admin.auth.admin.createUser({
      email, password, email_confirm: true, user_metadata: { first_name, last_name },
    });
    if (error || !data.user) {
      if (/already|exists|registered/i.test(error?.message ?? '')) return fail(409, 'Un compte existe déjà avec cette adresse.');
      return fail(400, 'Création du compte impossible.');
    }
    await admin.from('profiles').update({ first_name, last_name, phone }).eq('id', data.user.id);
    return new Response(JSON.stringify({ ok: true }), { headers });
  } catch (_e) {
    return fail(500, 'Création du compte impossible pour le moment.');
  }
});
