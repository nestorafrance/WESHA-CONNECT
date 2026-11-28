-- =====================================================================
-- WESHA CONNECT — Tests des 5 profils (client, fournisseur, admin, GPS)
-- B (entreprise) crée le chantier, invite A (entreprise), K (client),
-- F (fournisseur). Z est un administrateur WESHA.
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

insert into auth.users (id, email) values
  ('a2000000-0000-4000-8000-000000000001', 'gerant.a@p.wesha'),
  ('a2000000-0000-4000-8000-000000000002', 'tech.a@p.wesha'),
  ('b2000000-0000-4000-8000-000000000001', 'gerant.b@p.wesha'),
  ('d2000000-0000-4000-8000-000000000001', 'client.k@p.wesha'),
  ('d2000000-0000-4000-8000-000000000002', 'client2.k@p.wesha'),
  ('e2000000-0000-4000-8000-000000000001', 'fourn.f@p.wesha'),
  ('f2000000-0000-4000-8000-000000000001', 'admin@p.wesha');
insert into public.organizations (id, siren, legal_name, verification, created_by) values
  ('0a200000-0000-4000-8000-00000000000a', '411111111', 'Métallerie A', 'verified', 'a2000000-0000-4000-8000-000000000001'),
  ('0b200000-0000-4000-8000-00000000000b', '422222222', 'Ascenseurs B', 'verified', 'b2000000-0000-4000-8000-000000000001'),
  ('0d200000-0000-4000-8000-00000000000d', '444444444', 'Bailleur K',   'verified', 'd2000000-0000-4000-8000-000000000001'),
  ('0e200000-0000-4000-8000-00000000000e', '455555555', 'Négoce F',     'verified', 'e2000000-0000-4000-8000-000000000001');
insert into public.memberships (id, organization_id, user_id, role) values
  ('aa200000-0000-4000-8000-000000000001', '0a200000-0000-4000-8000-00000000000a', 'a2000000-0000-4000-8000-000000000001', 'owner'),
  ('aa200000-0000-4000-8000-000000000002', '0a200000-0000-4000-8000-00000000000a', 'a2000000-0000-4000-8000-000000000002', 'technician'),
  ('bb200000-0000-4000-8000-000000000001', '0b200000-0000-4000-8000-00000000000b', 'b2000000-0000-4000-8000-000000000001', 'owner'),
  ('dd200000-0000-4000-8000-000000000001', '0d200000-0000-4000-8000-00000000000d', 'd2000000-0000-4000-8000-000000000001', 'owner'),
  ('dd200000-0000-4000-8000-000000000002', '0d200000-0000-4000-8000-00000000000d', 'd2000000-0000-4000-8000-000000000002', 'technician'),
  ('ee200000-0000-4000-8000-000000000001', '0e200000-0000-4000-8000-00000000000e', 'e2000000-0000-4000-8000-000000000001', 'owner');
insert into public.platform_admins (user_id) values ('f2000000-0000-4000-8000-000000000001');

-- ===== B crée le chantier avec un point GPS ==========================
select pg_temp.login('b2000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.fails($q$select public.create_site('0b200000-0000-4000-8000-00000000000b', 'X', 'Y', p_latitude => 48.85)$q$,
  'GPS_INCOMPLETE', 'un point GPS sans longitude est refusé');
insert into ids select 'site', public.create_site('0b200000-0000-4000-8000-00000000000b', 'ZAC Nord lot 4', 'Ascensoriste',
  p_latitude => 48.912345, p_longitude => 2.401234)::text;
select pg_temp.ok((select latitude = 48.912345 and longitude = 2.401234 from public.sites where id = pg_temp.id('site')),
  'le chantier neuf est enregistré avec son point GPS, sans adresse');
select public.update_site(pg_temp.id('site'), '{"latitude":"48.9","longitude":"2.4"}');
select pg_temp.ok((select latitude = 48.9 from public.sites where id = pg_temp.id('site')), 'le point GPS se modifie');
select public.set_site_secret(pg_temp.id('site'), 'Portail : 1234');
insert into ids select 'tokA', public.create_site_invitation(pg_temp.id('site'), 'Métallier');
insert into ids select 'tokK', public.create_site_invitation(pg_temp.id('site'), 'Maître d''ouvrage', 'client');
insert into ids select 'tokF', public.create_site_invitation(pg_temp.id('site'), null, 'fournisseur');
reset role;

select pg_temp.login('a2000000-0000-4000-8000-000000000001');
set local role authenticated;
select public.accept_site_invitation(pg_temp.txt('tokA'), '0a200000-0000-4000-8000-00000000000a');
insert into ids select 'int', public.create_intervention('0a200000-0000-4000-8000-00000000000a', pg_temp.id('site'),
  'Pose garde-corps', 'pose', (now() at time zone 'Europe/Paris')::date, p_go_required => false)::text;
select public.assign_technician(pg_temp.id('int'), 'aa200000-0000-4000-8000-000000000002');
select public.post_message(pg_temp.id('site'), '0a200000-0000-4000-8000-00000000000a', 'internal', 'Interne A : marge serrée');
select public.post_message(pg_temp.id('site'), '0a200000-0000-4000-8000-00000000000a', 'shared', 'Partagé : pose lundi');
reset role;

select pg_temp.login('d2000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select kind from public.peek_site_invitation(pg_temp.txt('tokK'))) = 'client', 'K voit qu''il est invité comme client');
select public.accept_site_invitation(pg_temp.txt('tokK'), '0d200000-0000-4000-8000-00000000000d');
reset role;
select pg_temp.login('e2000000-0000-4000-8000-000000000001');
set local role authenticated;
select public.accept_site_invitation(pg_temp.txt('tokF'), '0e200000-0000-4000-8000-00000000000e');
reset role;
select pg_temp.ok((select role_label from public.site_participants where organization_id = '0e200000-0000-4000-8000-00000000000e') = 'Fournisseur',
  'le fournisseur reçoit le libellé par défaut « Fournisseur »');

-- ===== Technicien : termine avec une photo → le client est prévenu =====
select pg_temp.login('a2000000-0000-4000-8000-000000000002');
set local role authenticated;
select pg_temp.ok(public.my_site_profile(pg_temp.id('site')) = 'technicien', 'profil « technicien » reconnu');
select public.set_intervention_status(pg_temp.id('int'), 'en_cours');
insert into storage.objects (bucket_id, name, owner_id) values ('site-media', pg_temp.id('site') || '/apres1.jpg', auth.uid()::text);
select public.register_media(pg_temp.id('site'), '0a200000-0000-4000-8000-00000000000a', pg_temp.id('site') || '/apres1.jpg',
  'apres', 'Garde-corps posé', pg_temp.id('int'));
select public.set_intervention_status(pg_temp.id('int'), 'a_verifier', 'Travaux finis');
reset role;
select pg_temp.ok((select count(*) from public.notifications
                   where user_id in ('d2000000-0000-4000-8000-000000000001','d2000000-0000-4000-8000-000000000002')
                     and title = 'Travaux terminés' and body like '%1 photo%') = 2,
  'à la fin des travaux, CHAQUE membre du client est notifié, avec le nombre de photos');
select pg_temp.ok((select count(*) from public.notifications
                   where user_id = 'e2000000-0000-4000-8000-000000000001' and title = 'Travaux terminés') = 0,
  'le fournisseur n''est pas notifié de la fin des travaux');

-- ===== Client ==========================================================
select pg_temp.login('d2000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok(public.my_site_profile(pg_temp.id('site')) = 'client', 'profil « client » reconnu');
select pg_temp.ok((select count(*) from public.sites) = 1, 'le client voit le chantier');
select pg_temp.ok((select count(*) from public.interventions) = 1, 'le client voit l''avancement des interventions');
select pg_temp.ok((select count(*) from public.media) = 1, 'le client voit la photo partagée de fin de travaux');
select pg_temp.ok((select count(*) from storage.objects where bucket_id = 'site-media') = 1, 'le client peut ouvrir le fichier photo');
select pg_temp.ok((select count(*) from public.messages where channel = 'internal') = 0, 'le client ne lit PAS les messages internes de A');
select pg_temp.ok((select count(*) from public.messages where channel = 'shared') = 1, 'le client lit les messages partagés');
select pg_temp.fails(format('select public.get_site_secret(%L)', pg_temp.id('site')), 'NOT_ALLOWED', 'le client n''obtient jamais les codes d''accès');
select pg_temp.fails(format($q$select public.create_intervention('0d200000-0000-4000-8000-00000000000d', %L, 'Intrus', 'pose')$q$, pg_temp.id('site')),
  'FORBIDDEN', 'le client ne peut pas planifier d''intervention');
select pg_temp.fails(format($q$select public.set_intervention_status(%L, 'termine')$q$, pg_temp.id('int')),
  'FORBIDDEN', 'le client ne peut pas changer le statut d''une intervention');
select pg_temp.fails(format($q$select public.create_site_invitation(%L, 'x')$q$, pg_temp.id('site')),
  'FORBIDDEN', 'le client ne peut pas inviter sur le chantier');
select pg_temp.fails(format($q$select public.create_broadcast(%L, '0d200000-0000-4000-8000-00000000000d', 'info', 't', 'b', array['0a200000-0000-4000-8000-00000000000a']::uuid[])$q$, pg_temp.id('site')),
  'FORBIDDEN', 'le client ne peut pas diffuser au nom du chantier');
select pg_temp.fails(format($q$select public.update_site(%L, '{"name":"pirate"}')$q$, pg_temp.id('site')),
  'FORBIDDEN', 'le client ne peut pas modifier la fiche chantier');
insert into ids select 'rep', public.create_report(pg_temp.id('site'), '0d200000-0000-4000-8000-00000000000d', 'zone_occupee',
  'Réserve : rayure sur la lisse', 'normale', pg_temp.id('int'))::text;
select pg_temp.ok(true, 'le client peut émettre une réserve sur une intervention');
reset role;
select pg_temp.ok((select status from public.interventions where id = pg_temp.id('int')) = 'a_verifier',
  'une réserve du client ne bloque pas automatiquement l''intervention');

-- ===== Fournisseur ======================================================
select pg_temp.login('e2000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok(public.my_site_profile(pg_temp.id('site')) = 'fournisseur', 'profil « fournisseur » reconnu');
select pg_temp.ok((select count(*) from public.sites where latitude is not null) = 1, 'le fournisseur voit la fiche logistique et le point GPS');
select pg_temp.ok((select count(*) from public.interventions) = 0, 'le fournisseur ne voit PAS les interventions');
select pg_temp.ok((select count(*) from public.media) = 0, 'le fournisseur ne voit PAS les photos des entreprises');
select pg_temp.ok((select count(*) from public.reports) = 0, 'le fournisseur ne voit PAS les réserves du client');
select pg_temp.ok((select count(*) from public.messages where channel = 'internal') = 0, 'le fournisseur ne lit pas les messages internes');
select pg_temp.fails(format('select public.get_site_secret(%L)', pg_temp.id('site')), 'NOT_ALLOWED', 'le fournisseur n''obtient pas les codes');
select pg_temp.fails(format($q$select public.create_report(%L, '0e200000-0000-4000-8000-00000000000e', 'autre', 'x', 'normale', %L)$q$, pg_temp.id('site'), pg_temp.id('int')),
  'INVALID_INTERVENTION', 'le fournisseur ne peut pas viser une intervention qu''il ne voit pas');
select public.post_message(pg_temp.id('site'), '0e200000-0000-4000-8000-00000000000e', 'shared', 'Livraison des lisses demain 8 h');
select pg_temp.ok(true, 'le fournisseur peut annoncer une livraison dans les messages partagés');
reset role;

-- ===== Diffusion d'une entreprise vers client et fournisseur ============
select pg_temp.login('b2000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok(public.my_site_profile(pg_temp.id('site')) = 'chef', 'profil « chef d''entreprise » reconnu');
select public.create_broadcast(pg_temp.id('site'), '0b200000-0000-4000-8000-00000000000b', 'consigne', 'Visite de chantier',
  'Visite jeudi 10 h', array['0d200000-0000-4000-8000-00000000000d','0e200000-0000-4000-8000-00000000000e']::uuid[]);
reset role;
select pg_temp.ok((select count(*) from public.notifications where title = 'Visite de chantier') = 3,
  'la diffusion atteint tous les membres du client (2) et du fournisseur (1)');

-- ===== Administrateur WESHA =============================================
select pg_temp.login('f2000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok(public.my_site_profile(pg_temp.id('site')) = 'admin', 'profil « administrateur » reconnu');
select pg_temp.ok((select count(*) from public.sites) >= 1, 'l''administrateur voit les chantiers');
select pg_temp.ok((select count(*) from public.interventions where id = pg_temp.id('int')) = 1, 'l''administrateur voit les interventions');
select pg_temp.ok((select count(*) from public.messages where channel = 'internal') = 0, 'l''administrateur ne lit PAS les messages internes des entreprises');
select pg_temp.fails(format('select public.get_site_secret(%L)', pg_temp.id('site')), 'NOT_ALLOWED', 'l''administrateur n''obtient pas les codes d''accès');
reset role;

-- ===== Entreprise A : toujours isolée du client et du fournisseur ======
select pg_temp.login('a2000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select count(*) from public.messages where channel = 'internal') = 1, 'A lit toujours ses propres messages internes');
reset role;

rollback;
\echo '>>> TOUS LES TESTS PROFILS SONT PASSÉS'
