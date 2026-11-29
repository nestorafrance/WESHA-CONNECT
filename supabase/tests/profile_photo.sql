-- =====================================================================
-- WESHA CONNECT — WESHA ID, photographie de profil (§127) : tests
-- Accord obligatoire, visibilité choisie par la personne, aucun
-- contournement par un responsable, retrait immédiat, révocation.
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
    if sqlerrm ilike '%' || p_expected || '%' then raise notice 'OK  % (%)', p_msg, sqlerrm; return; end if;
    raise exception 'ÉCHEC : % — attendu %, obtenu : %', p_msg, p_expected, sqlerrm;
  end;
  raise exception 'ÉCHEC : % — l''action a été ACCEPTÉE', p_msg;
end $$;
-- nombre de photos de profil que l'utilisateur connecté peut ouvrir
create function pg_temp.sees(p_owner uuid) returns boolean language sql as $$
  select exists (select 1 from storage.objects where bucket_id = 'profile-photos' and name like p_owner::text || '/%')
     and exists (select 1 from public.visible_profile_photos(array[p_owner]));
$$;
grant execute on all functions in schema pg_temp to public;

insert into auth.users (id, email) values
  ('a7000000-0000-4000-8000-000000000001', 'tech@a.test'),        -- la personne qui met sa photo
  ('a7000000-0000-4000-8000-000000000002', 'collegue@a.test'),
  ('a7000000-0000-4000-8000-000000000003', 'dirigeant@a.test'),
  ('b7000000-0000-4000-8000-000000000001', 'partenaire@b.test'),  -- même chantier, autre entreprise
  ('c7000000-0000-4000-8000-000000000001', 'inconnu@c.test'),     -- aucun lien
  ('d7000000-0000-4000-8000-000000000001', 'admin@wesha.test');
insert into public.platform_admins (user_id) values ('d7000000-0000-4000-8000-000000000001');
insert into public.organizations (id, siren, legal_name, verification, verified_at, created_by) values
  ('0a700000-0000-4000-8000-00000000000a', '777777771', 'A', 'verified', now(), 'a7000000-0000-4000-8000-000000000003'),
  ('0b700000-0000-4000-8000-00000000000b', '777777772', 'B', 'verified', now(), 'b7000000-0000-4000-8000-000000000001'),
  ('0c700000-0000-4000-8000-00000000000c', '777777773', 'C', 'verified', now(), 'c7000000-0000-4000-8000-000000000001');
insert into public.memberships (id, organization_id, user_id, role) values
  ('aa700000-0000-4000-8000-000000000001', '0a700000-0000-4000-8000-00000000000a', 'a7000000-0000-4000-8000-000000000001', 'technician'),
  ('aa700000-0000-4000-8000-000000000002', '0a700000-0000-4000-8000-00000000000a', 'a7000000-0000-4000-8000-000000000002', 'technician'),
  ('aa700000-0000-4000-8000-000000000003', '0a700000-0000-4000-8000-00000000000a', 'a7000000-0000-4000-8000-000000000003', 'owner'),
  ('bb700000-0000-4000-8000-000000000001', '0b700000-0000-4000-8000-00000000000b', 'b7000000-0000-4000-8000-000000000001', 'owner'),
  ('cc700000-0000-4000-8000-000000000001', '0c700000-0000-4000-8000-00000000000c', 'c7000000-0000-4000-8000-000000000001', 'owner');
-- un chantier commun à A et B
insert into public.sites (id, owner_org_id, name, created_by) values
  ('5a700000-0000-4000-8000-000000000001', '0b700000-0000-4000-8000-00000000000b', 'Chantier commun', 'b7000000-0000-4000-8000-000000000001');
insert into public.site_participants (site_id, organization_id, role_label, kind) values
  ('5a700000-0000-4000-8000-000000000001', '0b700000-0000-4000-8000-00000000000b', 'EG', 'entreprise'),
  ('5a700000-0000-4000-8000-000000000001', '0a700000-0000-4000-8000-00000000000a', 'Serrurier', 'entreprise');

-- ===== Sans accord, rien ==================================================
select pg_temp.login('a7000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select photo_path is null and photo_visibility = 'entreprise' and not photo_external_consent
  from public.profiles where id = auth.uid()), 'par défaut : pas de photo, visibilité limitée à l''entreprise, aucun usage extérieur');
insert into storage.objects (bucket_id, name, owner_id) values ('profile-photos', 'a7000000-0000-4000-8000-000000000001/p1.jpg', auth.uid()::text);
select pg_temp.fails($q$select public.set_profile_photo('a7000000-0000-4000-8000-000000000001/p1.jpg', false)$q$, 'CONSENT_REQUIRED',
  'pas d''affichage sans accord explicite');
select pg_temp.fails($q$update public.profiles set photo_path = 'a7000000-0000-4000-8000-000000000001/p1.jpg', photo_consent_at = now() where id = auth.uid()$q$,
  'permission denied', 'impossible de contourner l''accord en écrivant directement dans le profil');
select pg_temp.fails($q$select public.set_profile_photo('b7000000-0000-4000-8000-000000000001/x.jpg', true)$q$, 'INVALID_DOCUMENT_PATH',
  'impossible d''utiliser la photo d''une autre personne');
select pg_temp.fails($q$select public.set_profile_photo('a7000000-0000-4000-8000-000000000001/absente.jpg', true)$q$, 'FILE_NOT_FOUND',
  'fichier inexistant refusé');
select pg_temp.fails($q$insert into storage.objects (bucket_id, name, owner_id) values ('profile-photos', 'a7000000-0000-4000-8000-000000000002/pirate.jpg', auth.uid()::text)$q$,
  'row-level security', 'impossible de déposer une photo dans le dossier d''un collègue');
reset role;
select pg_temp.login('a7000000-0000-4000-8000-000000000002');
set local role authenticated;
select pg_temp.ok(not pg_temp.sees('a7000000-0000-4000-8000-000000000001'), 'fichier déposé mais sans accord : le collègue ne le voit pas');
reset role;

-- ===== Accord donné, visibilité « mon entreprise » =======================
select pg_temp.login('a7000000-0000-4000-8000-000000000001');
set local role authenticated;
select public.set_profile_photo('a7000000-0000-4000-8000-000000000001/p1.jpg', true, 'entreprise');
select pg_temp.ok(pg_temp.sees('a7000000-0000-4000-8000-000000000001'), 'la personne voit sa photo');
reset role;
select pg_temp.ok((select photo_consent_at is not null from public.profiles where id = 'a7000000-0000-4000-8000-000000000001'), 'l''accord est daté');
select pg_temp.login('a7000000-0000-4000-8000-000000000002');
set local role authenticated;
select pg_temp.ok(pg_temp.sees('a7000000-0000-4000-8000-000000000001'), '« mon entreprise » : le collègue la voit');
reset role;
select pg_temp.login('b7000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok(not pg_temp.sees('a7000000-0000-4000-8000-000000000001'), '« mon entreprise » : le partenaire du chantier ne la voit pas');
reset role;
select pg_temp.login('d7000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok(not pg_temp.sees('a7000000-0000-4000-8000-000000000001'), 'l''administrateur WESHA ne la voit pas non plus (pas d''exception)');
reset role;

-- ===== « Mes chantiers » ==================================================
select pg_temp.login('a7000000-0000-4000-8000-000000000001');
set local role authenticated;
select public.set_photo_privacy('chantiers', false);
reset role;
select pg_temp.login('b7000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok(pg_temp.sees('a7000000-0000-4000-8000-000000000001'), '« mes chantiers » : le partenaire du chantier commun la voit');
reset role;
select pg_temp.login('c7000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok(not pg_temp.sees('a7000000-0000-4000-8000-000000000001'), 'une entreprise sans chantier commun ne la voit jamais');
reset role;

-- ===== « Moi seul » : le dirigeant ne contourne pas =======================
select pg_temp.login('a7000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.fails($q$select public.set_photo_privacy('public', false)$q$, 'INVALID_VISIBILITY', 'aucune visibilité publique possible');
select public.set_photo_privacy('moi', false);
reset role;
select pg_temp.login('a7000000-0000-4000-8000-000000000003');
set local role authenticated;
select pg_temp.ok(not pg_temp.sees('a7000000-0000-4000-8000-000000000001'), '« moi seul » : le dirigeant ne la voit pas');
select public.set_photo_privacy('entreprise', true);
reset role;
select pg_temp.ok((select photo_visibility = 'moi' and not photo_external_consent from public.profiles
  where id = 'a7000000-0000-4000-8000-000000000001'), 'les préférences du technicien restent inchangées par le dirigeant');

-- ===== Retrait de l'accord : effet immédiat ===============================
select pg_temp.login('a7000000-0000-4000-8000-000000000001');
set local role authenticated;
select public.set_photo_privacy('entreprise', false);
reset role;
select pg_temp.login('a7000000-0000-4000-8000-000000000002');
set local role authenticated;
select pg_temp.ok(pg_temp.sees('a7000000-0000-4000-8000-000000000001'), 'avant retrait : visible du collègue');
reset role;
select pg_temp.login('a7000000-0000-4000-8000-000000000001');
set local role authenticated;
select public.remove_profile_photo();
reset role;
select pg_temp.login('a7000000-0000-4000-8000-000000000002');
set local role authenticated;
select pg_temp.ok(not pg_temp.sees('a7000000-0000-4000-8000-000000000001'),
  'accord retiré : plus visible, même si le fichier n''est pas encore effacé');
reset role;

-- ===== Départ d'un collègue ==============================================
select pg_temp.login('a7000000-0000-4000-8000-000000000001');
set local role authenticated;
select public.set_profile_photo('a7000000-0000-4000-8000-000000000001/p1.jpg', true, 'entreprise');
reset role;
update public.memberships set status = 'revoked', revoked_at = now() where id = 'aa700000-0000-4000-8000-000000000002';
select pg_temp.login('a7000000-0000-4000-8000-000000000002');
set local role authenticated;
select pg_temp.ok(not pg_temp.sees('a7000000-0000-4000-8000-000000000001'), 'un ancien collègue ne voit plus la photo');
reset role;

-- ===== Suppression du fichier par la personne ============================
select pg_temp.login('a7000000-0000-4000-8000-000000000001');
set local role authenticated;
delete from storage.objects where bucket_id = 'profile-photos' and name = 'a7000000-0000-4000-8000-000000000001/p1.jpg';
select pg_temp.ok((select count(*) from storage.objects where bucket_id = 'profile-photos') = 0, 'la personne peut effacer sa photo');
reset role;

rollback;
\echo '>>> TOUS LES TESTS PHOTO DE PROFIL SONT PASSÉS'
