-- =====================================================================
-- WESHA CONNECT — WESHA SMART PROFILE (§122) : tests V1
-- Le chargé d'affaires ne voit que les chantiers attribués, la secrétaire
-- lit sans écrire, les alertes vont aux seuls responsables du chantier,
-- la fonction ne donne aucun droit, personne ne s'attribue de droits.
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
create function pg_temp.leaks(p_marker text) returns text language plpgsql as $$
declare r record; n bigint; v_out text := '';
begin
  for r in select table_schema s, table_name t from information_schema.tables
           where table_schema in ('public', 'storage') and table_type = 'BASE TABLE' loop
    begin
      execute format('select count(*) from %I.%I x where row_to_json(x)::text ilike %L', r.s, r.t, '%' || p_marker || '%') into n;
    exception when insufficient_privilege then n := 0;
    end;
    if n > 0 then v_out := v_out || r.s || '.' || r.t || '=' || n || ' '; end if;
  end loop;
  return v_out;
end $$;
create temp table ids (k text primary key, v text);
grant all on ids to public;
create function pg_temp.id(p_k text) returns uuid language sql as $$ select v::uuid from ids where k = p_k $$;
grant execute on all functions in schema pg_temp to public;

insert into auth.users (id, email) values
  ('a6000000-0000-4000-8000-000000000001', 'dirigeant@a.test'),
  ('a6000000-0000-4000-8000-000000000002', 'ca1@a.test'),
  ('a6000000-0000-4000-8000-000000000003', 'ca2@a.test'),
  ('a6000000-0000-4000-8000-000000000004', 'secretaire@a.test'),
  ('a6000000-0000-4000-8000-000000000005', 'tech@a.test');
insert into public.organizations (id, siren, legal_name, verification, verified_at, created_by) values
  ('0a600000-0000-4000-8000-00000000000a', '766666666', 'Entreprise A', 'verified', now(), 'a6000000-0000-4000-8000-000000000001');
insert into public.memberships (id, organization_id, user_id, role) values
  ('aa600000-0000-4000-8000-000000000001', '0a600000-0000-4000-8000-00000000000a', 'a6000000-0000-4000-8000-000000000001', 'owner'),
  ('aa600000-0000-4000-8000-000000000002', '0a600000-0000-4000-8000-00000000000a', 'a6000000-0000-4000-8000-000000000002', 'manager'),
  ('aa600000-0000-4000-8000-000000000003', '0a600000-0000-4000-8000-00000000000a', 'a6000000-0000-4000-8000-000000000003', 'manager'),
  ('aa600000-0000-4000-8000-000000000004', '0a600000-0000-4000-8000-00000000000a', 'a6000000-0000-4000-8000-000000000004', 'guest'),
  ('aa600000-0000-4000-8000-000000000005', '0a600000-0000-4000-8000-00000000000a', 'a6000000-0000-4000-8000-000000000005', 'technician');

-- ===== Le dirigeant crée deux chantiers et attribue S1 à CA1 =============
select pg_temp.login('a6000000-0000-4000-8000-000000000001');
set local role authenticated;
insert into ids select 'S1', public.create_site('0a600000-0000-4000-8000-00000000000a', 'Chantier S1', 'Entreprise générale')::text;
insert into ids select 'S2', public.create_site('0a600000-0000-4000-8000-00000000000a', 'SECRET-S2 Banque', 'Entreprise générale')::text;
insert into ids select 'i1', public.create_intervention('0a600000-0000-4000-8000-00000000000a', pg_temp.id('S1'), 'Pose S1', 'pose',
  current_date, p_go_required => false)::text;
insert into ids select 'i2', public.create_intervention('0a600000-0000-4000-8000-00000000000a', pg_temp.id('S2'), 'SECRET-S2 coffre', 'pose',
  current_date, p_go_required => false, p_notes => 'SECRET-S2')::text;
insert into ids select 'j2', public.create_job('0a600000-0000-4000-8000-00000000000a', pg_temp.id('S2'), 'A-2', 'SECRET-S2 affaire')::text;
insert into ids select 'd1', public.create_site_document(pg_temp.id('S1'), '0a600000-0000-4000-8000-00000000000a', 'Plan S1', 'plan', p_shared => false)::text;
select public.assign_technician(pg_temp.id('i2'), 'aa600000-0000-4000-8000-000000000005');
select public.assign_site_staff(pg_temp.id('S1'), 'aa600000-0000-4000-8000-000000000002');
select public.assign_site_staff(pg_temp.id('S1'), 'aa600000-0000-4000-8000-000000000004');
select pg_temp.fails(format($q$select public.assign_site_staff(%L, 'aa600000-0000-4000-8000-000000000001')$q$, pg_temp.id('S2')),
  'SELF_ASSIGN_FORBIDDEN', 'le dirigeant ne s''attribue rien à lui-même');
select pg_temp.fails(format($q$select public.assign_site_staff(%L, 'aa600000-0000-4000-8000-000000000005')$q$, pg_temp.id('S2')),
  'ROLE_NOT_ALLOWED', 'un technicien n''est pas « rattaché » à un chantier entier (il est affecté à ses interventions)');
reset role;
select pg_temp.ok((select count(*) from public.audit_log where action = 'site_staff.granted'
  and organization_id = '0a600000-0000-4000-8000-00000000000a') = 2, 'chaque attribution est journalisée');
select pg_temp.ok((select count(*) from public.notifications where user_id = 'a6000000-0000-4000-8000-000000000002'
  and title = 'Nouveau chantier attribué') = 1, 'le chargé d''affaires est prévenu de son nouveau chantier');

select pg_temp.login('a6000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok(pg_temp.leaks('SECRET-S2') like '%public.sites%' and pg_temp.leaks('SECRET-S2') like '%public.interventions%'
  and pg_temp.leaks('SECRET-S2') like '%public.jobs%', 'témoin : le dirigeant voit bien S2 (le balayage détecte les données)');
reset role;

-- ===== Chargé d'affaires CA1 : S1 seulement ==============================
select pg_temp.login('a6000000-0000-4000-8000-000000000002');
set local role authenticated;
select pg_temp.ok((select count(*) from public.sites where id = pg_temp.id('S1')) = 1, 'CA1 voit le chantier attribué');
select pg_temp.ok(pg_temp.leaks('SECRET-S2') = '', 'CA1 ne voit rien du chantier S2 non attribué (aucune table) ' || pg_temp.leaks('SECRET-S2'));
select pg_temp.ok(public.my_site_profile(pg_temp.id('S1')) = 'chef', 'sur S1, CA1 a l''interface de responsable');
insert into ids select 'i1b', public.create_intervention('0a600000-0000-4000-8000-00000000000a', pg_temp.id('S1'), 'Reprise S1', 'pose',
  p_go_required => false)::text;
select pg_temp.ok(true, 'CA1 planifie sur son chantier');
select pg_temp.fails(format($q$select public.create_intervention('0a600000-0000-4000-8000-00000000000a', %L, 'X', 'pose')$q$, pg_temp.id('S2')),
  'FORBIDDEN', 'CA1 ne crée rien sur S2 (identifiant de chantier saisi à la main)');
select pg_temp.fails(format($q$select public.update_intervention(%L, '{"title":"x"}')$q$, pg_temp.id('i2')), 'FORBIDDEN',
  'CA1 ne modifie pas une intervention de S2');
select pg_temp.fails(format($q$select public.set_intervention_status(%L, 'bloque')$q$, pg_temp.id('i2')), 'FORBIDDEN',
  'CA1 ne change pas le statut d''une intervention de S2');
select pg_temp.fails(format($q$select public.create_job('0a600000-0000-4000-8000-00000000000a', %L, 'X', 'X')$q$, pg_temp.id('S2')),
  'FORBIDDEN', 'CA1 ne crée pas d''affaire sur S2');
select pg_temp.fails(format($q$select public.get_site_secret(%L)$q$, pg_temp.id('S2')), 'NOT_ALLOWED', 'CA1 n''obtient pas les codes d''accès de S2');
select pg_temp.fails(format($q$select public.assign_site_staff(%L, 'aa600000-0000-4000-8000-000000000002')$q$, pg_temp.id('S2')),
  'FORBIDDEN', 'CA1 ne s''attribue pas un chantier');
select pg_temp.fails($q$select public.set_member_function('aa600000-0000-4000-8000-000000000002', 'dirigeant')$q$,
  'SELF_ASSIGN_FORBIDDEN', 'CA1 ne se donne pas une autre fonction');
select pg_temp.fails($q$select public.set_member_function('aa600000-0000-4000-8000-000000000004', 'charge_affaires')$q$,
  'FORBIDDEN', 'CA1 ne change pas la fonction d''un collègue');
select pg_temp.fails($q$insert into public.site_staff (site_id, membership_id, organization_id) values ((select v::uuid from ids where k='S2'), 'aa600000-0000-4000-8000-000000000002', '0a600000-0000-4000-8000-00000000000a')$q$,
  'permission denied', 'aucune écriture directe dans les attributions');
-- CA1 crée son propre chantier : il en devient responsable, CA2 non
insert into ids select 'S3', public.create_site('0a600000-0000-4000-8000-00000000000a', 'SECRET-CA1 S3', 'Entreprise générale')::text;
select pg_temp.ok((select count(*) from public.sites where id = pg_temp.id('S3')) = 1, 'CA1 voit le chantier qu''il a créé');
reset role;

-- ===== Chargé d'affaires CA2 : rien d'attribué ===========================
select pg_temp.login('a6000000-0000-4000-8000-000000000003');
set local role authenticated;
select pg_temp.ok((select count(*) from public.sites) = 0, 'CA2 ne voit aucun chantier sans attribution');
select pg_temp.ok((select count(*) from public.interventions) = 0 and (select count(*) from public.jobs) = 0,
  'CA2 ne voit aucune intervention ni aucune affaire');
select pg_temp.ok(pg_temp.leaks('SECRET-') = '', 'CA2 : aucune donnée des chantiers des autres ' || pg_temp.leaks('SECRET-'));
reset role;

-- ===== Secrétaire : lecture seule de S1 ==================================
select pg_temp.login('a6000000-0000-4000-8000-000000000004');
set local role authenticated;
select pg_temp.ok((select count(*) from public.sites) = 1, 'la secrétaire voit uniquement le chantier attribué');
select pg_temp.ok((select count(*) from public.interventions where site_id = pg_temp.id('S1')) = 2, 'elle voit les interventions de S1');
select pg_temp.ok((select count(*) from public.site_documents where id = pg_temp.id('d1')) = 1, 'elle voit les plans de S1');
select pg_temp.ok(public.my_site_profile(pg_temp.id('S1')) = 'secretaire', 'interface « secrétaire » sur S1');
select pg_temp.ok(pg_temp.leaks('SECRET-') = '', 'rien des autres chantiers ' || pg_temp.leaks('SECRET-'));
select pg_temp.fails(format($q$select public.create_intervention('0a600000-0000-4000-8000-00000000000a', %L, 'X', 'pose')$q$, pg_temp.id('S1')),
  'FORBIDDEN', 'elle ne planifie pas');
select pg_temp.fails(format($q$select public.set_intervention_status(%L, 'termine')$q$, pg_temp.id('i1')), 'FORBIDDEN', 'elle ne change pas un statut');
select pg_temp.fails(format($q$select public.create_material_request('0a600000-0000-4000-8000-00000000000a', 'x', '[{"designation":"x"}]', %L)$q$, pg_temp.id('S1')),
  'FORBIDDEN', 'elle ne commande pas de matériel');
select pg_temp.fails(format($q$select public.get_site_secret(%L)$q$, pg_temp.id('S1')), 'NOT_ALLOWED', 'elle n''obtient pas les codes d''accès');
reset role;

-- ===== Alertes : seulement aux responsables du chantier ==================
select pg_temp.login('a6000000-0000-4000-8000-000000000005');
set local role authenticated;
select public.set_intervention_status(pg_temp.id('i2'), 'bloque', 'SECRET-S2 porte bloquée');
select public.create_material_request('0a600000-0000-4000-8000-00000000000a', 'SECRET-S2 serrure', '[{"designation":"cylindre"}]',
  p_int => pg_temp.id('i2'));
reset role;
select pg_temp.ok((select count(*) from public.notifications where user_id = 'a6000000-0000-4000-8000-000000000001'
  and (title || coalesce(body,'')) like '%SECRET-S2%') = 2, 'le dirigeant reçoit le blocage et la demande de matériel de S2');
select pg_temp.ok((select count(*) from public.notifications where user_id in ('a6000000-0000-4000-8000-000000000002',
  'a6000000-0000-4000-8000-000000000003', 'a6000000-0000-4000-8000-000000000004')
  and (title || coalesce(body,'')) like '%SECRET-S2%') = 0, 'les chargés d''affaires non attribués et la secrétaire ne reçoivent rien de S2');
select pg_temp.login('a6000000-0000-4000-8000-000000000002');
set local role authenticated;
select pg_temp.ok((select count(*) from public.material_requests) = 0, 'CA1 ne voit pas les demandes de matériel de S2');
reset role;

-- ===== Fonction et métier : interface seulement ==========================
select pg_temp.login('a6000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.fails($q$select public.set_member_function('aa600000-0000-4000-8000-000000000004', 'directrice')$q$,
  'INVALID_FUNCTION', 'fonction inconnue refusée');
select public.set_member_function('aa600000-0000-4000-8000-000000000004', 'secretaire', null, 'Assistante administrative');
select public.set_member_function('aa600000-0000-4000-8000-000000000005', 'dirigeant', 'metallier');
reset role;
select pg_temp.ok((select count(*) from public.audit_log where action = 'membership.function_changed') = 2,
  'chaque changement de fonction est historisé (avant / après)');
select pg_temp.login('a6000000-0000-4000-8000-000000000005');
set local role authenticated;
select pg_temp.fails($q$select public.create_site('0a600000-0000-4000-8000-00000000000a', 'X', 'X')$q$, 'FORBIDDEN',
  'la fonction « dirigeant » affichée ne donne aucun droit à un technicien');
reset role;

-- ===== Invitation préparée (fonction, métier, nom) =======================
select pg_temp.login('a6000000-0000-4000-8000-000000000001');
set local role authenticated;
insert into ids select 'tok', public.invite_member('0a600000-0000-4000-8000-00000000000a', 'nouvelle.ca@a.test', 'manager',
  'Chargée d''affaires serrurerie', 'Anne', 'Durand', 'charge_affaires', 'metallier');
reset role;
select pg_temp.ok((select count(*) from public.invitations where email = 'nouvelle.ca@a.test' and token_hash <> (select v from ids where k='tok')) = 1,
  'seul le hachage du jeton est stocké : le lien ne contient aucune donnée de l''entreprise');
insert into auth.users (id, email) values ('a6000000-0000-4000-8000-000000000006', 'nouvelle.ca@a.test');
select pg_temp.login('a6000000-0000-4000-8000-000000000006');
set local role authenticated;
select public.accept_invitation((select v from ids where k = 'tok'));
select pg_temp.ok((select function_code = 'charge_affaires' and trade_code = 'metallier' from public.memberships
  where user_id = auth.uid()), 'fonction et métier préparés avant activation');
select pg_temp.ok((select count(*) from public.sites) = 0, 'une nouvelle chargée d''affaires ne voit aucune affaire tant qu''on ne lui en attribue pas');
reset role;

-- ===== Retrait d'une attribution =========================================
select pg_temp.login('a6000000-0000-4000-8000-000000000001');
set local role authenticated;
select public.remove_site_staff(pg_temp.id('S1'), 'aa600000-0000-4000-8000-000000000002');
reset role;
select pg_temp.login('a6000000-0000-4000-8000-000000000002');
set local role authenticated;
select pg_temp.ok((select count(*) from public.sites where id = pg_temp.id('S1')) = 0
  and (select count(*) from public.interventions where site_id = pg_temp.id('S1')) = 0, 'attribution retirée : CA1 ne voit plus S1');
reset role;
select pg_temp.ok((select count(*) from public.site_staff where site_id = pg_temp.id('S1')
  and membership_id = 'aa600000-0000-4000-8000-000000000002' and revoked_at is not null) = 1, 'l''historique de l''attribution est conservé');

rollback;
\echo '>>> TOUS LES TESTS SMART PROFILE SONT PASSÉS'
