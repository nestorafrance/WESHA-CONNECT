-- =====================================================================
-- WESHA CONNECT — Données de démonstration (pilote)
-- Prérequis : les 6 comptes démo existent (créés via la fonction signup).
-- Entreprises marquées is_demo = true (sans SIREN réel).
-- Passe par les mêmes fonctions que l'application (historique + notifications).
-- =====================================================================
begin;
create function pg_temp.login(p_email text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', (select id from auth.users where email = p_email), 'role', 'authenticated')::text, true);
$$;
create temp table ids (k text primary key, v text);
grant all on ids to public;
create function pg_temp.id(p_k text) returns uuid language sql as $$ select v::uuid from ids where k = p_k $$;
create function pg_temp.txt(p_k text) returns text language sql as $$ select v from ids where k = p_k $$;
-- Les rattachements sont mémorisés dans ids (le rôle authenticated ne lit pas auth.users)
create function pg_temp.mem(p_email text) returns uuid language sql as $$ select v::uuid from ids where k = 'mem:' || p_email $$;
grant execute on all functions in schema pg_temp to public;

insert into ids values ('A', gen_random_uuid()::text), ('B', gen_random_uuid()::text);
insert into public.organizations (id, siren, legal_name, legal_form, naf_code, verification, verified_at, is_demo, created_by)
select pg_temp.id('A'), null, 'Métallerie Démo (pilote)', 'SAS', '43.32B', 'verified', now(), true, id from auth.users where email = 'gerant.metallerie@example.com';
insert into public.organizations (id, siren, legal_name, legal_form, naf_code, verification, verified_at, is_demo, created_by)
select pg_temp.id('B'), null, 'Ascenseurs Démo (pilote)', 'SA', '43.29B', 'verified', now(), true, id from auth.users where email = 'conducteur.ascenseurs@example.com';
insert into public.establishments (organization_id, address, postal_code, city, is_head_office) values
  (pg_temp.id('A'), 'Zone artisanale (fictive)', '93000', 'Bobigny', true),
  (pg_temp.id('B'), 'Agence Paris Est (fictive)', '75012', 'Paris', true);
insert into public.organization_trades (organization_id, trade_code, is_primary) values
  (pg_temp.id('A'), 'metallier', true), (pg_temp.id('A'), 'serrurier', false), (pg_temp.id('B'), 'ascensoriste', true);
insert into public.organization_specialties values (pg_temp.id('A'), 'met_ascenseur'), (pg_temp.id('B'), 'asc_installation');
insert into public.memberships (organization_id, user_id, role, job_title)
select pg_temp.id('A'), id, r.role::public.member_role, r.title from auth.users u
join (values ('gerant.metallerie@example.com','owner','Gérant'),
             ('charge.affaires@example.com','manager','Chargée d''affaires'),
             ('technicien.karim@example.com','technician','Poseur'),
             ('technicien.lucas@example.com','technician','Soudeur-poseur')) r(email, role, title) on r.email = u.email;
insert into public.memberships (organization_id, user_id, role, job_title)
select pg_temp.id('B'), id, 'owner', 'Conductrice de travaux' from auth.users where email = 'conducteur.ascenseurs@example.com';
insert into ids select 'mem:' || u.email, m.id::text from public.memberships m join auth.users u on u.id = m.user_id
 where m.organization_id in (pg_temp.id('A'), pg_temp.id('B'));
update public.memberships set manager_membership_id = pg_temp.mem('charge.affaires@example.com')
 where id in (pg_temp.mem('technicien.karim@example.com'), pg_temp.mem('technicien.lucas@example.com'));
insert into public.platform_admins (user_id) select id from auth.users where email = 'admin.wesha@example.com';

select pg_temp.login('conducteur.ascenseurs@example.com');
set local role authenticated;
insert into ids select 'site', public.create_site(pg_temp.id('B'), 'Résidence Les Tilleuls (démo)', 'Ascensoriste',
  p_reference => 'ASC-TIL-01', p_address => '12 rue des Tilleuls', p_postal_code => '75011', p_city => 'Paris',
  p_client_name => 'Bailleur Démo',
  p_access_notes => 'Entrée chantier rue arrière, portail gris. Hauteur maximale 3,50 m.',
  p_parking_notes => '2 places réservées devant le n° 14 (badge sur le tableau de bord).',
  p_delivery_notes => 'Livraisons 8 h – 10 h, zone B (cour). Monte-charge à réserver la veille.',
  p_hours => 'Lundi – vendredi, 7 h 30 – 17 h',
  p_amenities => 'Base vie au RDC du bâtiment A : toilettes, eau potable, vestiaires.',
  p_safety_notes => 'Casque, chaussures, gilet obligatoires. Point de rassemblement : parvis côté rue. Permis feu auprès du conducteur de travaux.',
  p_contacts => 'Julie Moreau, conductrice de travaux (messagerie WESHA)')::text;
select public.set_site_secret(pg_temp.id('site'), 'Portail rue arrière : 4589B · Local technique : clé chez le gardien (loge bât. A)');
insert into ids select 'tok', public.create_site_invitation(pg_temp.id('site'), 'Métallier');
insert into ids select 'montage', public.create_intervention(pg_temp.id('B'), pg_temp.id('site'), 'Montage ascenseur A — gaine 1', 'essais',
  (now() at time zone 'Europe/Paris')::date - 10, p_go_required => false, p_equipment => 'Ascenseur A')::text;
select public.set_intervention_status(pg_temp.id('montage'), 'termine', 'Montage terminé, gaine libérée');
reset role;

select pg_temp.login('gerant.metallerie@example.com');
set local role authenticated;
select public.accept_site_invitation(pg_temp.txt('tok'), pg_temp.id('A'));
-- §122 : le chargé d'affaires ne voit que les chantiers que le dirigeant lui attribue
select public.assign_site_staff(pg_temp.id('site'), pg_temp.mem('charge.affaires@example.com'));
select public.set_member_function(pg_temp.mem('charge.affaires@example.com'), 'charge_affaires', 'metallier');
select public.set_member_function(pg_temp.mem('technicien.karim@example.com'), 'technicien', 'metallier');
select public.set_member_function(pg_temp.mem('technicien.lucas@example.com'), 'technicien', 'metallier');
reset role;

select pg_temp.login('charge.affaires@example.com');
set local role authenticated;
insert into ids select 'job', public.create_job(pg_temp.id('A'), pg_temp.id('site'), 'MET-2026-118', 'Portes palières et habillages')::text;
insert into ids select 'releve', public.create_intervention(pg_temp.id('A'), pg_temp.id('site'), 'Relevé de cotes portes palières', 'releve',
  (now() at time zone 'Europe/Paris')::date - 6, '08:00', 'Niveaux 0 à 4', 'Ascenseur A', pg_temp.id('job'))::text;
insert into ids select 'fab', public.create_intervention(pg_temp.id('A'), pg_temp.id('site'), 'Fabrication portes palières (atelier)', 'fabrication',
  (now() at time zone 'Europe/Paris')::date - 2, null, null, 'Ascenseur A', pg_temp.id('job'), false)::text;
insert into ids select 'pose', public.create_intervention(pg_temp.id('A'), pg_temp.id('site'), 'Pose portes palières niveaux 1 à 4', 'pose',
  (now() at time zone 'Europe/Paris')::date, '08:00', 'Niveaux 1 à 4', 'Ascenseur A', pg_temp.id('job'))::text;
insert into ids select 'habillage', public.create_intervention(pg_temp.id('A'), pg_temp.id('site'), 'Pose habillages cabine', 'pose',
  (now() at time zone 'Europe/Paris')::date + 7, '09:00', 'Cabine', 'Ascenseur A', pg_temp.id('job'))::text;
select public.assign_technician(pg_temp.id('releve'), pg_temp.mem('technicien.karim@example.com'));
select public.assign_technician(pg_temp.id('fab'), pg_temp.mem('technicien.lucas@example.com'));
select public.assign_technician(pg_temp.id('pose'), pg_temp.mem('technicien.karim@example.com'));
select public.assign_technician(pg_temp.id('pose'), pg_temp.mem('technicien.lucas@example.com'));
select public.assign_technician(pg_temp.id('habillage'), pg_temp.mem('technicien.karim@example.com'));
select public.request_go(pg_temp.id('releve'), 'Montage terminé : demande de GO pour les relevés');
reset role;

select pg_temp.login('conducteur.ascenseurs@example.com');
set local role authenticated;
select public.decide_go(pg_temp.id('releve'), true, 'Gaine 1 libérée, accès aux paliers OK');
reset role;

select pg_temp.login('technicien.karim@example.com');
set local role authenticated;
select public.set_intervention_status(pg_temp.id('releve'), 'en_cours');
select public.set_intervention_progress(pg_temp.id('releve'), 100, 'Toutes les cotes relevées');
select public.set_intervention_status(pg_temp.id('releve'), 'a_verifier', 'Relevés terminés, à valider');
select public.post_message(pg_temp.id('site'), pg_temp.id('A'), 'shared', 'Bonjour, relevés terminés. Les plans partent en fabrication.');
select public.post_message(pg_temp.id('site'), pg_temp.id('A'), 'internal', 'Prévoir 2 boîtes de chevilles M8 pour la pose de demain.');
select public.request_go(pg_temp.id('pose'), 'Portes livrées sur site, prêts à poser dès validation');
select public.create_report(pg_temp.id('site'), pg_temp.id('A'), 'zone_occupee',
  'Palier du niveau 3 encombré par des plaques de plâtre : impossible de manutentionner les portes.', 'haute', null, 'Niveau 3');
reset role;

select pg_temp.login('charge.affaires@example.com');
set local role authenticated;
select public.set_intervention_status(pg_temp.id('releve'), 'termine', 'Cotes validées');
select public.set_intervention_progress(pg_temp.id('fab'), 60, 'Découpe et pliage terminés');
select public.create_broadcast(pg_temp.id('site'), pg_temp.id('A'), 'planning', 'Planning pose portes palières',
  'Pose prévue aujourd''hui (niveaux 1 et 2) et demain (niveaux 3 et 4), 2 techniciens. Besoin du palier niveau 3 dégagé.',
  array[pg_temp.id('B')], true);
reset role;

select pg_temp.login('conducteur.ascenseurs@example.com');
set local role authenticated;
select public.post_message(pg_temp.id('site'), pg_temp.id('B'), 'shared', 'Bien reçu. Je fais dégager le palier du niveau 3 ce matin.');
select public.create_broadcast(pg_temp.id('site'), pg_temp.id('B'), 'consigne', 'Coactivité gaine 2 — mardi matin',
  'Le plombier intervient en gaine 2 mardi de 8 h à 12 h : accès au palier du niveau 2 interdit sur ce créneau.',
  array[pg_temp.id('A')], true);
reset role;
commit;

-- Relevés (migration 14) : intervention de relevé pour le technicien Karim,
-- ascenseur ASC1 avec 3 portes. Ajouté en ligne le 29/11/2026.
-- (exécuté une seule fois en tant que gérant de la métallerie de démonstration :
--  create_intervention(…, 'releve'), assign_technician, create_survey_structure('ASC1'),
--  add_survey_level RDC / R+1 / R+2, add_survey_access face A)
