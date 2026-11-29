-- =====================================================================
-- WESHA CONNECT — Carte BTP (§128) : tests
-- Enregistrement par l'employeur, consultation par le salarié, aucun
-- accès des collègues / chargés d'affaires / autres entreprises,
-- ouverture du fichier journalisée, départ du salarié.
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
create temp table ids (k text primary key, v text);
grant all on ids to public;
create function pg_temp.id(p_k text) returns uuid language sql as $$ select v::uuid from ids where k = p_k $$;
grant execute on all functions in schema pg_temp to public;

insert into auth.users (id, email) values
  ('a8000000-0000-4000-8000-000000000001', 'dirigeant@a.test'),
  ('a8000000-0000-4000-8000-000000000002', 'tech@a.test'),        -- titulaire de la carte
  ('a8000000-0000-4000-8000-000000000003', 'collegue@a.test'),
  ('a8000000-0000-4000-8000-000000000004', 'ca@a.test'),          -- chargé d'affaires
  ('b8000000-0000-4000-8000-000000000001', 'chef@b.test');        -- autre entreprise, même chantier
insert into public.organizations (id, siren, legal_name, verification, verified_at, created_by) values
  ('0a800000-0000-4000-8000-00000000000a', '788888881', 'A', 'verified', now(), 'a8000000-0000-4000-8000-000000000001'),
  ('0b800000-0000-4000-8000-00000000000b', '788888882', 'B', 'verified', now(), 'b8000000-0000-4000-8000-000000000001');
insert into public.memberships (id, organization_id, user_id, role) values
  ('aa800000-0000-4000-8000-000000000001', '0a800000-0000-4000-8000-00000000000a', 'a8000000-0000-4000-8000-000000000001', 'owner'),
  ('aa800000-0000-4000-8000-000000000002', '0a800000-0000-4000-8000-00000000000a', 'a8000000-0000-4000-8000-000000000002', 'technician'),
  ('aa800000-0000-4000-8000-000000000003', '0a800000-0000-4000-8000-00000000000a', 'a8000000-0000-4000-8000-000000000003', 'technician'),
  ('aa800000-0000-4000-8000-000000000004', '0a800000-0000-4000-8000-00000000000a', 'a8000000-0000-4000-8000-000000000004', 'manager'),
  ('bb800000-0000-4000-8000-000000000001', '0b800000-0000-4000-8000-00000000000b', 'b8000000-0000-4000-8000-000000000001', 'owner');
insert into public.sites (id, owner_org_id, name, created_by) values
  ('5a800000-0000-4000-8000-000000000001', '0b800000-0000-4000-8000-00000000000b', 'Chantier commun', 'b8000000-0000-4000-8000-000000000001');
insert into public.site_participants (site_id, organization_id, role_label, kind) values
  ('5a800000-0000-4000-8000-000000000001', '0b800000-0000-4000-8000-00000000000b', 'EG', 'entreprise'),
  ('5a800000-0000-4000-8000-000000000001', '0a800000-0000-4000-8000-00000000000a', 'Serrurier', 'entreprise');
insert into public.site_staff (site_id, membership_id, organization_id) values
  ('5a800000-0000-4000-8000-000000000001', 'aa800000-0000-4000-8000-000000000004', '0a800000-0000-4000-8000-00000000000a');

-- ===== Inscription ordinaire : rien de plus ==============================
select pg_temp.ok((select count(*) from information_schema.columns where table_schema = 'public'
  and column_name ~* '(passport|passeport|nir|secu|securite_sociale|nationalit|titre_sejour|domicile|salaire|medical)') = 0,
  'aucune colonne pour pièce d''identité, sécurité sociale, nationalité, domicile, salaire ou santé');
select pg_temp.ok((select not btp_card_required from public.memberships where id = 'aa800000-0000-4000-8000-000000000002'),
  'la carte BTP n''est pas exigée par défaut');

-- ===== Le dirigeant enregistre la carte ==================================
select pg_temp.login('a8000000-0000-4000-8000-000000000004');
set local role authenticated;
select pg_temp.fails($q$select public.set_btp_card_required('aa800000-0000-4000-8000-000000000002', true)$q$, 'FORBIDDEN',
  'un chargé d''affaires ne gère pas les cartes BTP');
select pg_temp.fails($q$select public.add_btp_card('aa800000-0000-4000-8000-000000000002', 'ABC123456')$q$, 'FORBIDDEN',
  'un chargé d''affaires n''enregistre pas de carte');
reset role;
select pg_temp.login('a8000000-0000-4000-8000-000000000001');
set local role authenticated;
select public.set_btp_card_required('aa800000-0000-4000-8000-000000000002', true);
insert into storage.objects (bucket_id, name, owner_id) values
  ('pro-docs', '0a800000-0000-4000-8000-00000000000a/aa800000-0000-4000-8000-000000000002/carte.jpg', auth.uid()::text);
select pg_temp.fails($q$select public.add_btp_card('aa800000-0000-4000-8000-000000000002', '12')$q$, 'CARD_NUMBER_REQUIRED',
  'numéro de carte obligatoire');
select pg_temp.fails($q$select public.add_btp_card('aa800000-0000-4000-8000-000000000002', 'ABC123456', null, '0b800000-0000-4000-8000-00000000000b/x/carte.jpg')$q$,
  'INVALID_DOCUMENT_PATH', 'fichier hors du dossier du salarié refusé');
insert into ids select 'c1', public.add_btp_card('aa800000-0000-4000-8000-000000000002', 'abc123456', current_date + 365,
  '0a800000-0000-4000-8000-00000000000a/aa800000-0000-4000-8000-000000000002/carte.jpg')::text;
select pg_temp.ok((select status = 'deposee' from public.btp_cards where id = pg_temp.id('c1')), 'carte « déposée », pas encore « vérifiée »');
select pg_temp.ok((select count(*) from storage.objects where bucket_id = 'pro-docs') = 0,
  'même le dirigeant ne lit pas le fichier sans ouverture journalisée');
select pg_temp.ok(public.open_btp_card(pg_temp.id('c1')) like '%carte.jpg', 'ouverture demandée');
select pg_temp.ok((select count(*) from storage.objects where bucket_id = 'pro-docs') = 1, 'après ouverture journalisée : fichier lisible 5 minutes');
reset role;
select pg_temp.ok((select count(*) from public.audit_log where action = 'btp_card.opened') = 1, 'l''ouverture par l''employeur est journalisée');
update public.btp_card_access set opened_at = now() - interval '6 minutes';
select pg_temp.login('a8000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select count(*) from storage.objects where bucket_id = 'pro-docs') = 0, 'au-delà de 5 minutes : de nouveau fermé');
reset role;

-- ===== Le salarié consulte sa carte =====================================
select pg_temp.login('a8000000-0000-4000-8000-000000000002');
set local role authenticated;
select pg_temp.ok((select count(*) from public.btp_cards where holder_id = auth.uid()) = 1, 'le salarié voit sa carte');
select pg_temp.ok((select count(*) from storage.objects where bucket_id = 'pro-docs') = 1, 'il ouvre son fichier');
select pg_temp.fails(format($q$select public.verify_btp_card(%L)$q$, pg_temp.id('c1')), 'FORBIDDEN', 'il ne la déclare pas vérifiée lui-même');
select pg_temp.fails(format($q$update public.btp_cards set status = 'verifiee' where id = %L$q$, pg_temp.id('c1')), 'permission denied',
  'aucune écriture directe');
select pg_temp.ok((select count(*) from public.profiles where id = auth.uid() and photo_path is not null) = 0,
  'la photo de la carte n''alimente pas la photo de profil');
reset role;

-- ===== Personne d'autre =================================================
select pg_temp.login('a8000000-0000-4000-8000-000000000003');
set local role authenticated;
select pg_temp.ok((select count(*) from public.btp_cards) = 0 and (select count(*) from storage.objects where bucket_id = 'pro-docs') = 0,
  'un collègue ne voit ni la carte ni le fichier');
select pg_temp.fails(format($q$select public.open_btp_card(%L)$q$, pg_temp.id('c1')), 'FORBIDDEN', 'ni par ouverture directe');
reset role;
select pg_temp.login('a8000000-0000-4000-8000-000000000004');
set local role authenticated;
select pg_temp.ok((select count(*) from public.btp_cards) = 0, 'le chargé d''affaires du chantier non plus');
reset role;
select pg_temp.login('b8000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select count(*) from public.btp_cards) = 0 and (select count(*) from storage.objects where bucket_id = 'pro-docs') = 0,
  'l''autre entreprise du chantier non plus');
select pg_temp.fails(format($q$select public.open_btp_card(%L)$q$, pg_temp.id('c1')), 'FORBIDDEN', 'même avec l''identifiant');
reset role;

-- ===== Vérification, remplacement =======================================
select pg_temp.login('a8000000-0000-4000-8000-000000000001');
set local role authenticated;
select public.verify_btp_card(pg_temp.id('c1'), 'QR code contrôlé sur le site officiel');
select pg_temp.ok((select status = 'verifiee' and verified_by = auth.uid() from public.btp_cards where id = pg_temp.id('c1')),
  'carte « vérifiée » par le dirigeant, avec trace de qui l''a vérifiée');
insert into ids select 'c2', public.add_btp_card('aa800000-0000-4000-8000-000000000002', 'XYZ987654', current_date + 1000)::text;
select pg_temp.ok((select status = 'remplacee' from public.btp_cards where id = pg_temp.id('c1'))
  and (select status = 'deposee' from public.btp_cards where id = pg_temp.id('c2')), 'nouvelle carte : l''ancienne est « remplacée », la nouvelle à vérifier');
reset role;

-- ===== Départ du salarié ================================================
update public.memberships set status = 'revoked', revoked_at = now() where id = 'aa800000-0000-4000-8000-000000000002';
select pg_temp.login('a8000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select count(*) from public.btp_cards) = 0, 'salarié parti : l''ancien employeur n''accède plus à sa carte');
reset role;
select pg_temp.login('a8000000-0000-4000-8000-000000000002');
set local role authenticated;
select pg_temp.ok((select count(*) from public.btp_cards where holder_id = auth.uid()) = 2, 'le salarié garde la consultation de ses cartes');
reset role;

rollback;
\echo '>>> TOUS LES TESTS CARTE BTP SONT PASSÉS'
