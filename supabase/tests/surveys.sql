-- =====================================================================
-- WESHA CONNECT — Relevés d'ébrasements (Phase 1, §135) : tests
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
  ('a1400000-0000-4000-8000-000000000001', 'dirigeant@hcreation.test'),
  ('a1400000-0000-4000-8000-000000000002', 'tech@hcreation.test'),
  ('a1400000-0000-4000-8000-000000000003', 'ca-autre@hcreation.test'),     -- chargé d'affaires non attribué
  ('a1400000-0000-4000-8000-000000000004', 'tech-autre@hcreation.test'),   -- technicien non affecté
  ('b1400000-0000-4000-8000-000000000001', 'chef@ascensoriste.test'), -- donneur d'ordre
  ('c1400000-0000-4000-8000-000000000001', 'chef@concurrent.test');
insert into public.organizations (id, siren, legal_name, verification, verified_at, created_by) values
  ('0a140000-0000-4000-8000-00000000000a', '714111111', 'H-Creation', 'verified', now(), 'a1400000-0000-4000-8000-000000000001'),
  ('0b140000-0000-4000-8000-00000000000b', '714111112', 'Ascensoriste', 'verified', now(), 'b1400000-0000-4000-8000-000000000001'),
  ('0c140000-0000-4000-8000-00000000000c', '714111113', 'Concurrent', 'verified', now(), 'c1400000-0000-4000-8000-000000000001');
insert into public.memberships (id, organization_id, user_id, role) values
  ('aa140000-0000-4000-8000-000000000001', '0a140000-0000-4000-8000-00000000000a', 'a1400000-0000-4000-8000-000000000001', 'owner'),
  ('aa140000-0000-4000-8000-000000000002', '0a140000-0000-4000-8000-00000000000a', 'a1400000-0000-4000-8000-000000000002', 'technician'),
  ('aa140000-0000-4000-8000-000000000003', '0a140000-0000-4000-8000-00000000000a', 'a1400000-0000-4000-8000-000000000003', 'manager'),
  ('aa140000-0000-4000-8000-000000000004', '0a140000-0000-4000-8000-00000000000a', 'a1400000-0000-4000-8000-000000000004', 'technician'),
  ('bb140000-0000-4000-8000-000000000001', '0b140000-0000-4000-8000-00000000000b', 'b1400000-0000-4000-8000-000000000001', 'owner'),
  ('cc140000-0000-4000-8000-000000000001', '0c140000-0000-4000-8000-00000000000c', 'c1400000-0000-4000-8000-000000000001', 'owner');

select pg_temp.login('b1400000-0000-4000-8000-000000000001');
set local role authenticated;
insert into ids select 'S', public.create_site('0b140000-0000-4000-8000-00000000000b', 'Résidence Les Tilleuls', 'Ascensoriste')::text;
insert into ids select 'tA', public.create_site_invitation(pg_temp.id('S'), 'Serrurerie ascenseurs');
insert into ids select 'tC', public.create_site_invitation(pg_temp.id('S'), 'Autre lot');
reset role;
select pg_temp.login('c1400000-0000-4000-8000-000000000001');
set local role authenticated;
select public.accept_site_invitation((select v from ids where k = 'tC'), '0c140000-0000-4000-8000-00000000000c');
reset role;

-- ===== Préparation par le dirigeant ======================================
select pg_temp.login('a1400000-0000-4000-8000-000000000001');
set local role authenticated;
select public.accept_site_invitation((select v from ids where k = 'tA'), '0a140000-0000-4000-8000-00000000000a');
insert into ids select 'i', public.create_intervention('0a140000-0000-4000-8000-00000000000a', pg_temp.id('S'), 'Relevé ASC1', 'releve',
  current_date, p_go_required => false)::text;
select public.assign_technician(pg_temp.id('i'), 'aa140000-0000-4000-8000-000000000002');
insert into ids select 'st', public.create_survey_structure(pg_temp.id('S'), '0a140000-0000-4000-8000-00000000000a', 'asc1')::text;
select pg_temp.ok((select label = 'ASC1' from public.survey_structures where id = pg_temp.id('st')), 'ouvrage créé (REF en majuscules)');
insert into ids select 'lv', public.add_survey_level(pg_temp.id('st'), 'RDC')::text;
insert into ids select 'ac', public.add_survey_access(pg_temp.id('lv'), 'A', 'public')::text;
select pg_temp.fails(format($q$select public.add_survey_access(%L, 'A')$q$, pg_temp.id('lv')), 'duplicate', 'une seule face A par niveau');
reset role;

-- Le donneur d'ordre ne prépare pas les relevés de l'entreprise
select pg_temp.login('b1400000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.fails(format($q$select public.create_survey_structure(%L, '0a140000-0000-4000-8000-00000000000a', 'ASC9')$q$, pg_temp.id('S')),
  'FORBIDDEN', 'le donneur d''ordre ne crée pas d''ouvrage pour H-Creation');
reset role;

-- ===== Saisie terrain par le technicien affecté =========================
select pg_temp.login('a1400000-0000-4000-8000-000000000002');
set local role authenticated;
select pg_temp.ok((select count(*) from public.survey_accesses) = 1, 'le technicien affecté voit l''accès préparé');
insert into ids select 'e1', public.record_survey(pg_temp.id('ac'), 'brut', '{"A_HAUT":120,"A_BAS":118,"DECAISSE":-3}'::jsonb,
  'e1400000-0000-4000-8000-000000000001', 'cotes', pg_temp.id('i'), 'saillie')::text;
select pg_temp.ok((select version = 1 and position = 'saillie' and (vals->>'A_HAUT')::numeric = 120 from public.survey_entries where id = pg_temp.id('e1')),
  'cotes brutes enregistrées telles quelles (120, pas 145)');
select pg_temp.ok(public.record_survey(pg_temp.id('ac'), 'brut', '{"A_HAUT":120,"A_BAS":118,"DECAISSE":-3}'::jsonb,
  'e1400000-0000-4000-8000-000000000001', 'cotes', pg_temp.id('i'), 'saillie') = pg_temp.id('e1'),
  'rejeu après coupure réseau : même relevé, pas de doublon');
select pg_temp.ok((select count(*) from public.survey_entries) = 1, 'toujours un seul relevé');
insert into ids select 'e2', public.record_survey(pg_temp.id('ac'), 'brut', '{"A_BAS":119}'::jsonb,
  'e1400000-0000-4000-8000-000000000002', 'cotes', pg_temp.id('i'))::text;
select pg_temp.ok((select version = 2 from public.survey_entries where id = pg_temp.id('e2')), 'une correction = une nouvelle version');
select pg_temp.ok((select (vals->>'A_BAS')::numeric = 118 from public.survey_entries where id = pg_temp.id('e1')), 'la version 1 reste intacte');
select pg_temp.fails($q$update public.survey_entries set vals = '{}'::jsonb$q$, 'permission', 'aucune modification directe');
select pg_temp.fails($q$delete from public.survey_entries$q$, 'permission', 'aucune suppression');
select pg_temp.fails(format($q$select public.record_survey(%L, 'brut', '{"F":2300}'::jsonb, gen_random_uuid(), 'cotes', %L)$q$, pg_temp.id('ac'), pg_temp.id('i')),
  'INVALID_FIELD', 'le technicien ne saisit pas de valeur calculée');
select pg_temp.fails(format($q$select public.record_survey(%L, 'brut', '{"A_HAUT":"cent"}'::jsonb, gen_random_uuid(), 'cotes', %L)$q$, pg_temp.id('ac'), pg_temp.id('i')),
  'INVALID_VALUE', 'une cote est un nombre');
select pg_temp.fails(format($q$select public.record_survey(%L, 'brut', '{}'::jsonb, gen_random_uuid(), 'cotes', %L)$q$, pg_temp.id('ac'), pg_temp.id('i')),
  'EMPTY_SURVEY', 'un relevé vide est refusé');
select pg_temp.fails(format($q$select public.record_survey(%L, 'interne', '{"I":5}'::jsonb, gen_random_uuid())$q$, pg_temp.id('ac')),
  'FORBIDDEN', 'le technicien ne touche pas aux paramètres internes');
select pg_temp.fails(format($q$select public.record_survey(%L, 'valide', '{"A_HAUT":145}'::jsonb, gen_random_uuid())$q$, pg_temp.id('ac')),
  'FORBIDDEN', 'ni à la validation');
-- Photo du dessin : stockage privé, chemin contrôlé
insert into storage.objects (bucket_id, name, owner_id) values ('survey-media',
  '0a140000-0000-4000-8000-00000000000a/' || pg_temp.id('S') || '/' || pg_temp.id('ac') || '/croquis.jpg', auth.uid()::text);
insert into ids select 'e3', public.record_survey(pg_temp.id('ac'), 'brut', '{}'::jsonb, 'e1400000-0000-4000-8000-000000000003', 'photo', pg_temp.id('i'),
  p_photo => '0a140000-0000-4000-8000-00000000000a/' || pg_temp.id('S') || '/' || pg_temp.id('ac') || '/croquis.jpg')::text;
select pg_temp.ok((select method = 'photo' from public.survey_entries where id = pg_temp.id('e3')), 'photo du dessin rattachée, sans cote inventée');
-- Porte non prévue : le technicien l'ajoute, « à renseigner »
insert into ids select 'lv2', public.add_survey_level(pg_temp.id('st'), 'R+1')::text;
insert into ids select 'ac2', public.add_survey_access(pg_temp.id('lv2'), 'A', 'public')::text;
select pg_temp.ok((select access_type = 'a_renseigner' and added_on_site from public.survey_accesses where id = pg_temp.id('ac2')),
  'accès ajouté sur place : « à renseigner », signalé au bureau');
reset role;

-- ===== Bureau : client, interne, validation =============================
select pg_temp.login('a1400000-0000-4000-8000-000000000001');
set local role authenticated;
select public.record_survey(pg_temp.id('ac'), 'client', '{"C_HAUT":58,"G":200}'::jsonb, gen_random_uuid());
select public.record_survey(pg_temp.id('ac'), 'interne', '{"I":12,"POSU":1}'::jsonb, gen_random_uuid());
select public.record_survey(pg_temp.id('ac'), 'valide', '{"A_HAUT":145,"F":2300}'::jsonb, gen_random_uuid());
select pg_temp.fails(format($q$select public.record_survey(%L, 'client', '{"A_HAUT":1}'::jsonb, gen_random_uuid())$q$, pg_temp.id('ac')),
  'INVALID_FIELD', 'les champs restent dans leur catégorie');
select pg_temp.ok((select count(*) from public.survey_entries) = 6, 'le dirigeant voit tout, interne compris');
reset role;

-- ===== Qui voit quoi ======================================================
select pg_temp.login('a1400000-0000-4000-8000-000000000002');
set local role authenticated;
select pg_temp.ok((select count(*) from public.survey_entries where category = 'interne') = 0, 'le technicien ne voit pas les paramètres internes');
select pg_temp.ok((select count(*) from public.survey_entries) = 5, 'mais voit les relevés, choix client et validations');
reset role;
select pg_temp.login('a1400000-0000-4000-8000-000000000004');
set local role authenticated;
select pg_temp.ok((select count(*) from public.survey_entries) = 0 and (select count(*) from public.survey_accesses) = 0,
  'un technicien non affecté ne voit rien');
select pg_temp.fails(format($q$select public.record_survey(%L, 'brut', '{"A_HAUT":1}'::jsonb, gen_random_uuid(), 'cotes', %L)$q$, pg_temp.id('ac'), pg_temp.id('i')),
  'FORBIDDEN', 'ni ne saisit');
select pg_temp.fails(format($q$insert into storage.objects (bucket_id, name, owner_id) values ('survey-media', %L, auth.uid()::text)$q$,
  '0a140000-0000-4000-8000-00000000000a/' || pg_temp.id('S') || '/' || pg_temp.id('ac') || '/pirate.jpg'), 'row-level security', 'ni ne dépose de photo');
reset role;
select pg_temp.login('a1400000-0000-4000-8000-000000000003');
set local role authenticated;
select pg_temp.ok((select count(*) from public.survey_entries) = 0, 'le chargé d''affaires non attribué ne voit rien');
reset role;
select pg_temp.login('b1400000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select count(*) from public.survey_structures) = 0 and (select count(*) from public.survey_entries) = 0,
  'le donneur d''ordre ne voit pas les relevés internes de H-Creation');
select pg_temp.ok((select count(*) from storage.objects where bucket_id = 'survey-media') = 0, 'ni la photo du dessin');
reset role;
select pg_temp.login('c1400000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select count(*) from public.survey_entries) = 0 and (select count(*) from storage.objects where bucket_id = 'survey-media') = 0,
  'l''entreprise concurrente du chantier ne voit rien');
select pg_temp.fails(format($q$select public.record_survey(%L, 'brut', '{"A_HAUT":1}'::jsonb, gen_random_uuid())$q$, pg_temp.id('ac')),
  'FORBIDDEN', 'ni n''écrit');
reset role;
select pg_temp.ok((select count(*) from public.audit_log where action like 'survey.%'
  and organization_id = '0a140000-0000-4000-8000-00000000000a') = 7, 'chaque relevé est journalisé');

rollback;
\echo '>>> TOUS LES TESTS RELEVÉS SONT PASSÉS'
