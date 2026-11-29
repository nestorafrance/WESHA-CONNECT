-- =====================================================================
-- WESHA CONNECT — Tests du terrain : chantier partagé interentreprises
-- B (ascensoriste) crée le chantier et invite A (métallier).
-- C est une entreprise vérifiée mais étrangère au chantier.
-- Transaction annulée à la fin. Jamais en production.
-- =====================================================================
\set ON_ERROR_STOP on
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;

create function pg_temp.login(p_uid uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
$$;
create function pg_temp.ok(p_cond boolean, p_msg text) returns void language plpgsql as $$
begin
  if p_cond is distinct from true then raise exception 'ÉCHEC : %', p_msg; end if;
  raise notice 'OK  %', p_msg;
end $$;
create function pg_temp.fails(p_sql text, p_expected text, p_msg text) returns void language plpgsql as $$
begin
  begin
    execute p_sql;
  exception when others then
    if sqlerrm ilike '%' || p_expected || '%' then
      raise notice 'OK  % (refusé : %)', p_msg, sqlerrm; return;
    end if;
    raise exception 'ÉCHEC : % — erreur inattendue : %', p_msg, sqlerrm;
  end;
  raise exception 'ÉCHEC : % — aucune erreur, l''action a été acceptée', p_msg;
end $$;
create temp table ids (k text primary key, v text);
grant all on ids to public;
create function pg_temp.id(p_k text) returns uuid language sql as $$ select v::uuid from ids where k = p_k $$;
create function pg_temp.txt(p_k text) returns text language sql as $$ select v from ids where k = p_k $$;
grant execute on all functions in schema pg_temp to public;

-- Mise en place (accès technique direct, hors application) -----------
insert into auth.users (id, email) values
  ('a1000000-0000-4000-8000-000000000001', 'gerant.a@t.wesha'),
  ('a1000000-0000-4000-8000-000000000002', 'tech.a@t.wesha'),
  ('b1000000-0000-4000-8000-000000000001', 'gerant.b@t.wesha'),
  ('b1000000-0000-4000-8000-000000000002', 'tech.b@t.wesha'),
  ('c1000000-0000-4000-8000-000000000001', 'gerant.c@t.wesha');
update public.profiles set first_name = 'Karim', last_name = 'Benali' where id = 'a1000000-0000-4000-8000-000000000002';
insert into public.organizations (id, siren, legal_name, verification, created_by) values
  ('0a000000-0000-4000-8000-00000000000a', '311111111', 'Métallerie A', 'verified', 'a1000000-0000-4000-8000-000000000001'),
  ('0b000000-0000-4000-8000-00000000000b', '322222222', 'Ascenseurs B', 'verified', 'b1000000-0000-4000-8000-000000000001'),
  ('0c000000-0000-4000-8000-00000000000c', '333333333', 'Plomberie C',  'verified', 'c1000000-0000-4000-8000-000000000001');
insert into public.memberships (id, organization_id, user_id, role) values
  ('aa000000-0000-4000-8000-000000000001', '0a000000-0000-4000-8000-00000000000a', 'a1000000-0000-4000-8000-000000000001', 'owner'),
  ('aa000000-0000-4000-8000-000000000002', '0a000000-0000-4000-8000-00000000000a', 'a1000000-0000-4000-8000-000000000002', 'technician'),
  ('bb000000-0000-4000-8000-000000000001', '0b000000-0000-4000-8000-00000000000b', 'b1000000-0000-4000-8000-000000000001', 'owner'),
  ('bb000000-0000-4000-8000-000000000002', '0b000000-0000-4000-8000-00000000000b', 'b1000000-0000-4000-8000-000000000002', 'technician'),
  ('cc000000-0000-4000-8000-000000000001', '0c000000-0000-4000-8000-00000000000c', 'c1000000-0000-4000-8000-000000000001', 'owner');

-- ===== B crée le chantier et invite A ===================================
select pg_temp.login('b1000000-0000-4000-8000-000000000001');
set local role authenticated;
insert into ids select 'site', public.create_site('0b000000-0000-4000-8000-00000000000b', 'Résidence Les Tilleuls', 'Ascensoriste',
  p_address => '10 rue des Tilleuls', p_city => 'Paris', p_access_notes => 'Entrée par la rue arrière')::text;
select public.set_site_secret(pg_temp.id('site'), 'Portail : 4589B');
insert into ids select 'tok', public.create_site_invitation(pg_temp.id('site'), 'Métallier');
select pg_temp.fails('select * from public.site_secrets', 'permission denied', 'les codes d''accès ne sont jamais lisibles directement');
reset role;

select pg_temp.login('c1000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select count(*) from public.sites) = 0, 'C ne voit pas le chantier');
select pg_temp.fails(format($q$select public.create_intervention('0c000000-0000-4000-8000-00000000000c', %L, 'Intrusion', 'pose')$q$, pg_temp.id('site')),
                     'FORBIDDEN', 'C ne peut pas créer d''intervention sur un chantier où il n''est pas invité');
reset role;

select pg_temp.login('a1000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select valid from public.peek_site_invitation(pg_temp.txt('tok'))), 'A voit l''aperçu de l''invitation');
select public.accept_site_invitation(pg_temp.txt('tok'), '0a000000-0000-4000-8000-00000000000a');
select pg_temp.ok((select count(*) from public.sites) = 1, 'A voit le chantier après acceptation');
select pg_temp.ok((select count(*) from public.organizations where id = '0b000000-0000-4000-8000-00000000000b') = 1,
                  'A voit le nom de son partenaire B');
select pg_temp.ok((select count(*) from public.organizations where id = '0c000000-0000-4000-8000-00000000000c') = 0,
                  'A ne voit pas C, qui n''est pas sur le chantier');
insert into ids select 'job', public.create_job('0a000000-0000-4000-8000-00000000000a', pg_temp.id('site'), 'MET-2026-118', 'Portes palières')::text;
insert into ids select 'int1', public.create_intervention('0a000000-0000-4000-8000-00000000000a', pg_temp.id('site'),
  'Pose portes palières', 'pose', (now() at time zone 'Europe/Paris')::date, p_job => pg_temp.id('job'))::text;
insert into ids select 'int2', public.create_intervention('0a000000-0000-4000-8000-00000000000a', pg_temp.id('site'),
  'Réglage interne', 'autre', p_shared => false)::text;
select public.assign_technician(pg_temp.id('int1'), 'aa000000-0000-4000-8000-000000000002');
select pg_temp.ok((select go_decider_org_id from public.interventions where id = pg_temp.id('int1')) = '0b000000-0000-4000-8000-00000000000b',
                  'par défaut, le GO revient à l''entreprise propriétaire du chantier');
reset role;

select pg_temp.login('c1000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.fails(format($q$select public.accept_site_invitation(%L, '0c000000-0000-4000-8000-00000000000c')$q$, pg_temp.txt('tok')),
                     'INVALID_INVITATION', 'un lien d''invitation déjà utilisé ne sert plus');
reset role;

-- ===== Le technicien de A =============================================
select pg_temp.login('a1000000-0000-4000-8000-000000000002');
set local role authenticated;
select pg_temp.ok((select count(*) from public.sites) = 1, 'le technicien affecté voit le chantier');
select pg_temp.ok((select count(*) from public.interventions) = 1, 'le technicien ne voit que son intervention');
select pg_temp.ok((select count(*) from public.jobs) = 0, 'le technicien ne voit pas les affaires (références internes)');
select pg_temp.ok((select count(*) from public.notifications where title = 'Nouvelle intervention') = 1, 'le technicien est prévenu de son affectation');
select pg_temp.fails(format($q$select public.set_intervention_status(%L, 'en_cours')$q$, pg_temp.id('int1')),
                     'GO_REQUIRED', 'pas de démarrage sans GO, même à la date prévue');
select pg_temp.ok(public.get_site_secret(pg_temp.id('site')) = 'Portail : 4589B', 'le technicien lit les codes le jour de son intervention');
select public.request_go(pg_temp.id('int1'), 'Gaine libérée ?');
select pg_temp.fails(format($q$select public.decide_go(%L, true)$q$, pg_temp.id('int1')),
                     'FORBIDDEN', 'le technicien ne peut pas s''accorder le GO');
reset role;

-- ===== B décide du GO ===================================================
select pg_temp.login('b1000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select count(*) from public.interventions where id = pg_temp.id('int1')) = 1, 'B voit l''intervention partagée de A');
select pg_temp.ok((select count(*) from public.interventions where id = pg_temp.id('int2')) = 0, 'B ne voit pas l''intervention non partagée de A');
select pg_temp.ok((select count(*) from public.jobs) = 0, 'B ne voit pas la référence d''affaire de A');
select pg_temp.ok((select count(*) from public.notifications where title = 'Demande de GO') = 1, 'B reçoit la demande de GO');
select pg_temp.fails(format($q$select public.decide_go(%L, false)$q$, pg_temp.id('int1')),
                     'REASON_REQUIRED', 'un refus de GO doit être motivé');
select public.decide_go(pg_temp.id('int1'), true, 'Gaine libre, accès niveau 3 OK');
select pg_temp.ok((select status::text from public.interventions where id = pg_temp.id('int1')) = 'autorise', 'le GO passe l''intervention en « autorisé »');
reset role;

-- ===== Terrain : démarrage, message interne, signalement ==============
select pg_temp.login('a1000000-0000-4000-8000-000000000002');
set local role authenticated;
select public.set_intervention_status(pg_temp.id('int1'), 'en_cours');
select public.post_message(pg_temp.id('site'), '0a000000-0000-4000-8000-00000000000a', 'internal', 'Note interne : prévoir 2 chevilles de plus');
select public.post_message(pg_temp.id('site'), '0a000000-0000-4000-8000-00000000000a', 'shared', 'Arrivés sur place, début de pose');
insert into storage.objects (bucket_id, name, owner_id) values ('site-media', pg_temp.txt('site') || '/photo1.jpg', auth.uid()::text);
insert into ids select 'media', public.register_media(pg_temp.id('site'), '0a000000-0000-4000-8000-00000000000a',
  pg_temp.txt('site') || '/photo1.jpg', 'anomalie', 'Gaine encombrée', pg_temp.id('int1'))::text;
select pg_temp.fails(format($q$select public.register_media(%L, '0a000000-0000-4000-8000-00000000000a', %L, 'avant')$q$,
                            pg_temp.id('site'), pg_temp.txt('site') || '/inexistante.jpg'),
                     'FILE_NOT_FOUND', 'on ne peut pas déclarer une photo qui n''a pas été envoyée');
insert into ids select 'rep', public.create_report(pg_temp.id('site'), '0a000000-0000-4000-8000-00000000000a', 'danger',
  'Trémie non protégée au niveau 3', 'critique', pg_temp.id('int1'), 'Niveau 3')::text;
select pg_temp.ok((select status::text from public.interventions where id = pg_temp.id('int1')) = 'bloque', 'un danger signalé bloque l''intervention');
select pg_temp.fails(format($q$select public.set_intervention_status(%L, 'en_cours')$q$, pg_temp.id('int1')),
                     'BLOCKED_NEEDS_MANAGER', 'le technicien ne lève pas seul un blocage');
select pg_temp.ok((select author_label from public.reports where id = pg_temp.id('rep')) = 'Karim B. · Métallerie A', 'l''auteur du signalement est identifié');
reset role;

select pg_temp.login('b1000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select count(*) from public.messages where channel = 'internal') = 0, 'B ne lit pas les messages internes de A');
select pg_temp.ok((select count(*) from public.messages where channel = 'shared') = 1, 'B lit les messages partagés du chantier');
select pg_temp.ok((select count(*) from public.reports) = 1, 'B voit le signalement partagé');
select pg_temp.ok((select count(*) from public.notifications where level = 'red') >= 1, 'B reçoit une alerte rouge pour le danger');
select pg_temp.ok((select count(*) from storage.objects where bucket_id = 'site-media') = 1, 'B voit la photo partagée');
select pg_temp.ok((select count(*) from public.intervention_events where intervention_id = pg_temp.id('int1')) >= 1
                  and (select count(*) from public.intervention_events where intervention_id = pg_temp.id('int1') and kind <> 'status') = 0,
                  'B (autre entreprise) ne voit que les changements de statut, pas le journal interne de A');
select public.resolve_report(pg_temp.id('rep'), 'leve', 'Garde-corps posé');
reset role;

-- ===== Tiers et non-affectés ==========================================
select pg_temp.login('c1000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select count(*) from public.interventions) + (select count(*) from public.reports)
                  + (select count(*) from public.messages) + (select count(*) from public.media) = 0,
                  'C ne voit ni intervention, ni signalement, ni message, ni photo');
select pg_temp.ok((select count(*) from storage.objects where bucket_id = 'site-media') = 0, 'C ne voit aucun fichier photo');
select pg_temp.fails(format($q$select public.get_site_secret(%L)$q$, pg_temp.id('site')), 'NOT_ALLOWED_TODAY', 'C ne lit pas les codes');
select pg_temp.fails(format($q$insert into storage.objects (bucket_id, name) values ('site-media', %L)$q$, pg_temp.txt('site') || '/intrus.jpg'),
                     'row-level security', 'C ne peut pas déposer de photo sur le chantier');
reset role;

select pg_temp.login('b1000000-0000-4000-8000-000000000002');
set local role authenticated;
select pg_temp.ok((select count(*) from public.sites) = 0, 'un technicien de B non affecté ne voit pas le chantier');
select pg_temp.fails(format($q$select public.get_site_secret(%L)$q$, pg_temp.id('site')), 'NOT_ALLOWED_TODAY', 'ni ses codes');
reset role;

-- ===== Levée du blocage, codes hors date, diffusion ====================
select pg_temp.login('a1000000-0000-4000-8000-000000000001');
set local role authenticated;
select public.set_intervention_status(pg_temp.id('int1'), 'en_cours', 'Blocage levé après pose du garde-corps');
select public.update_intervention(pg_temp.id('int1'), jsonb_build_object('date_planned', ((now() at time zone 'Europe/Paris')::date + 1)::text));
insert into ids select 'bc', public.create_broadcast(pg_temp.id('site'), '0a000000-0000-4000-8000-00000000000a', 'go',
  'Demande de GO pose niveau 4', 'Merci de confirmer', array['0b000000-0000-4000-8000-00000000000b'::uuid])::text;
select pg_temp.fails(format($q$select public.create_broadcast(%L, '0a000000-0000-4000-8000-00000000000a', 'information', 'x', null, array['0c000000-0000-4000-8000-00000000000c'::uuid])$q$,
                            pg_temp.id('site')),
                     'RECIPIENT_NOT_ON_SITE', 'on ne diffuse pas à une entreprise étrangère au chantier');
reset role;

select pg_temp.login('a1000000-0000-4000-8000-000000000002');
set local role authenticated;
select pg_temp.fails(format($q$select public.get_site_secret(%L)$q$, pg_temp.id('site')), 'NOT_ALLOWED_TODAY',
                     'le technicien ne lit plus les codes quand l''intervention n''est pas aujourd''hui');
select pg_temp.ok((select count(*) from public.broadcasts) = 0, 'le technicien ne voit pas une diffusion qui ne lui est pas adressée');
reset role;

select pg_temp.login('b1000000-0000-4000-8000-000000000001');
set local role authenticated;
select public.broadcast_mark(pg_temp.id('bc'), 'validate');
reset role;
select pg_temp.login('a1000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select decision from public.broadcast_recipients where broadcast_id = pg_temp.id('bc')) = 'validated',
                  'l''émetteur voit la validation de son destinataire');
reset role;

\echo '>>> TOUS LES TESTS TERRAIN SONT PASSÉS'
rollback;
