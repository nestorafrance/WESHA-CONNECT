-- =====================================================================
-- WESHA CONNECT — Tests d'isolation et de droits (A/B)
-- S'exécute dans UNE transaction annulée à la fin : rien n'est conservé.
-- À lancer uniquement sur une base locale ou de test, JAMAIS en production.
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/rls_isolation.sql
-- Le script s'arrête à la première règle violée.
-- =====================================================================
\set ON_ERROR_STOP on
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;

-- Utilitaires ----------------------------------------------------------
create function pg_temp.login(p_uid uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
$$;
create function pg_temp.ok(p_cond boolean, p_msg text) returns void language plpgsql as $$
begin
  if p_cond is distinct from true then raise exception 'ÉCHEC : %', p_msg; end if;
  raise notice 'OK  %', p_msg;
end $$;
-- exécute p_sql et exige une erreur contenant p_expected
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
grant execute on all functions in schema pg_temp to public;

create temp table ids (k text primary key, v text);
grant all on ids to public;
create function pg_temp.id(p_k text) returns uuid language sql as $$ select v::uuid from ids where k = p_k $$;
create function pg_temp.txt(p_k text) returns text language sql as $$ select v from ids where k = p_k $$;
grant execute on all functions in schema pg_temp to public;

-- Comptes de test -------------------------------------------------------
insert into auth.users (id, email) values
  ('a0000000-0000-4000-8000-000000000001', 'gerant.a@test.wesha'),
  ('a0000000-0000-4000-8000-000000000002', 'tech.a@test.wesha'),
  ('b0000000-0000-4000-8000-000000000001', 'gerant.b@test.wesha'),
  ('c0000000-0000-4000-8000-000000000001', 'inconnu@test.wesha'),
  ('d0000000-0000-4000-8000-000000000001', 'admin@test.wesha');
insert into public.platform_admins (user_id) values ('d0000000-0000-4000-8000-000000000001');

select pg_temp.ok((select count(*) from public.profiles where id::text like 'a0000000%') = 2,
                  'le profil est créé automatiquement à l''inscription');

-- ===== Visiteur non connecté ==========================================
set local role anon;
select pg_temp.fails('select * from public.organizations', 'permission denied',
                     'un visiteur anonyme ne lit aucune table');
select pg_temp.ok(public.ping() = 'ok', 'un visiteur anonyme peut seulement tester la connexion');
reset role;

-- ===== Le gérant A crée son entreprise =================================
select pg_temp.login('a0000000-0000-4000-8000-000000000001');
set local role authenticated;
insert into ids select 'orgA', public.create_organization(
  '111111111', 'Métallerie A', 'SAS', '43.32B', 'A', '11111111100011',
  '1 rue A', '75001', 'Paris', array['serrurier','metallier'], 'metallier')::text;
select pg_temp.ok(public.my_role(pg_temp.id('orgA')) = 'owner', 'le déclarant devient propriétaire');
select pg_temp.ok((select verification from public.organizations where id = pg_temp.id('orgA')) = 'pending',
                  'l''entreprise reste en attente de vérification');
select pg_temp.fails(format($q$select public.invite_member(%L, 'x@test.wesha', 'technician')$q$, pg_temp.id('orgA')),
                     'FORBIDDEN', 'pas d''invitation avant vérification du gérant');
select pg_temp.fails(format($q$select public.create_organization('111111111','Copie','SAS','43.32B','A',null,null,null,null,null,null)$q$),
                     'ORG_EXISTS', 'pas de doublon sur un même SIREN');
insert into storage.objects (bucket_id, name, owner)
  values ('verification-docs', pg_temp.txt('orgA') || '/kbis.pdf', auth.uid());
insert into ids select 'reqA', public.submit_verification(pg_temp.id('orgA'), pg_temp.txt('orgA') || '/kbis.pdf', p_document_date => current_date - 10, p_representative_name => 'Gérant déclaré', p_representative_quality => 'dirigeant')::text;
select pg_temp.fails(format($q$select public.decide_verification(%L, true)$q$, pg_temp.id('reqA')),
                     'FORBIDDEN', 'un gérant ne peut pas valider sa propre entreprise');
select pg_temp.fails(format($q$update public.organizations set verification = 'verified' where id = %L$q$, pg_temp.id('orgA')),
                     'permission denied', 'aucune modification directe du statut de vérification');
reset role;

-- ===== Le gérant B crée la sienne et tente d'accéder à A ===============
select pg_temp.login('b0000000-0000-4000-8000-000000000001');
set local role authenticated;
insert into ids select 'orgB', public.create_organization(
  '222222222', 'Ascenseurs B', 'SA', '43.29B', 'A', '22222222200022',
  '2 rue B', '69001', 'Lyon', array['ascensoriste'], 'ascensoriste')::text;
select pg_temp.ok((select count(*) from public.organizations where id = pg_temp.id('orgA')) = 0,
                  'B ne voit pas la fiche de A');
select pg_temp.ok((select count(*) from public.establishments where organization_id = pg_temp.id('orgA')) = 0,
                  'B ne voit pas les établissements de A');
select pg_temp.ok((select count(*) from public.memberships where organization_id = pg_temp.id('orgA')) = 0,
                  'B ne voit pas les membres de A');
select pg_temp.ok((select count(*) from public.join_requests where organization_id = pg_temp.id('orgA')) = 0,
                  'B ne voit pas les demandes de vérification de A');
select pg_temp.ok((select count(*) from public.audit_log where organization_id = pg_temp.id('orgA')) = 0,
                  'B ne voit pas le journal de A');
select pg_temp.ok((select count(*) from public.find_organization_by_siren('111111111')) = 1,
                  'B peut savoir que A existe (anti-doublon), sans autre donnée');
select pg_temp.ok((select count(*) from storage.objects where name like pg_temp.txt('orgA') || '/%') = 0,
                  'B ne voit pas le Kbis de A');
select pg_temp.fails(format($q$insert into storage.objects (bucket_id, name) values ('verification-docs', %L)$q$,
                            pg_temp.txt('orgA') || '/faux.pdf'),
                     'row-level security', 'B ne peut pas déposer de document dans le dossier de A');
select pg_temp.fails(format($q$select public.submit_verification(%L, %L)$q$, pg_temp.id('orgA'), pg_temp.txt('orgA') || '/kbis.pdf'),
                     'FORBIDDEN', 'B ne peut pas demander la vérification de A');
select pg_temp.fails(format($q$insert into public.memberships (organization_id, user_id, role) values (%L, auth.uid(), 'owner')$q$, pg_temp.id('orgA')),
                     'permission denied', 'B ne peut pas s''ajouter lui-même dans A');
insert into storage.objects (bucket_id, name) values ('verification-docs', pg_temp.txt('orgB') || '/kbis.pdf');
insert into ids select 'reqB', public.submit_verification(pg_temp.id('orgB'), pg_temp.txt('orgB') || '/kbis.pdf', p_document_date => current_date - 10, p_representative_name => 'Gérant déclaré', p_representative_quality => 'dirigeant')::text;
reset role;

-- ===== L'administrateur WESHA valide A et B ============================
select pg_temp.login('d0000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select count(*) from public.join_requests where kind = 'verification' and status = 'pending') = 2,
                  'l''administrateur WESHA voit les demandes en attente');
select pg_temp.ok((select count(*) from storage.objects where bucket_id = 'verification-docs') = 2,
                  'l''administrateur WESHA peut lire les Kbis');
select public.decide_verification(pg_temp.id('reqA'), true, 'Kbis conforme', '{"identity_matches_registry":true,"document_recent":true,"representative_has_power":true,"company_active":true}'::jsonb);
select public.decide_verification(pg_temp.id('reqB'), true, 'Kbis conforme', '{"identity_matches_registry":true,"document_recent":true,"representative_has_power":true,"company_active":true}'::jsonb);
select pg_temp.ok(public.org_is_verified(pg_temp.id('orgA')) and public.org_is_verified(pg_temp.id('orgB')),
                  'A et B sont vérifiées');
reset role;

-- ===== A invite son technicien =========================================
select pg_temp.login('a0000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.fails(format($q$select public.invite_member(%L, 'x@test.wesha', 'owner')$q$, pg_temp.id('orgA')),
                     'FORBIDDEN', 'on ne peut pas inviter quelqu''un comme propriétaire');
insert into ids select 'tokTech', public.invite_member(pg_temp.id('orgA'), 'Tech.A@test.wesha', 'technician', 'Poseur');
select pg_temp.ok((select count(*) from public.invitations where token_hash = pg_temp.txt('tokTech')) = 0,
                  'le jeton d''invitation n''est pas stocké en clair');
reset role;

select pg_temp.login('c0000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.fails(format($q$select public.accept_invitation(%L)$q$, pg_temp.txt('tokTech')),
                     'EMAIL_MISMATCH', 'une invitation interceptée ne sert pas à un autre compte');
reset role;

select pg_temp.login('a0000000-0000-4000-8000-000000000002');
set local role authenticated;
select pg_temp.fails($q$select public.accept_invitation('jeton-invente')$q$, 'INVALID_INVITATION', 'un faux jeton est refusé');
select public.accept_invitation(pg_temp.txt('tokTech'));
select pg_temp.ok(public.my_role(pg_temp.id('orgA')) = 'technician', 'le technicien rejoint A avec le bon rôle');
select pg_temp.fails(format($q$select public.accept_invitation(%L)$q$, pg_temp.txt('tokTech')),
                     'INVALID_INVITATION', 'une invitation ne sert qu''une fois');
select pg_temp.ok((select count(*) from public.organizations) = 1, 'le technicien voit uniquement son entreprise');
select pg_temp.ok((select count(*) from public.profiles) = 2, 'le technicien voit son profil et celui de son gérant, rien d''autre');
select pg_temp.ok((select count(*) from public.invitations) = 0, 'le technicien ne voit pas les invitations');
select pg_temp.ok((select count(*) from public.audit_log) = 0, 'le technicien ne voit pas le journal d''audit');
select pg_temp.ok((select count(*) from storage.objects) = 0, 'le technicien ne voit pas le Kbis');
select pg_temp.fails(format($q$select public.invite_member(%L, 'y@test.wesha', 'technician')$q$, pg_temp.id('orgA')),
                     'FORBIDDEN', 'le technicien ne peut pas inviter sans délégation');
select pg_temp.fails(format($q$select public.update_membership(m.id, 'admin') from public.memberships m where m.user_id = auth.uid()$q$),
                     'CANNOT_CHANGE_OWN_ROLE', 'le technicien ne peut pas s''attribuer des droits');
select pg_temp.fails($q$update public.memberships set role = 'owner' where user_id = auth.uid()$q$,
                     'permission denied', 'aucune modification directe des rôles');
update public.profiles set first_name = 'Karim' where id = auth.uid();
select pg_temp.ok((select first_name from public.profiles where id = auth.uid()) = 'Karim', 'chacun modifie son propre profil');
update public.profiles set first_name = 'Pirate' where id = 'a0000000-0000-4000-8000-000000000001';
reset role;
select pg_temp.ok((select first_name from public.profiles where id = 'a0000000-0000-4000-8000-000000000001') = '',
                  'personne ne modifie le profil d''un autre');

-- ===== B tente d'agir sur le technicien de A ===========================
select pg_temp.login('b0000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select count(*) from public.profiles where id = 'a0000000-0000-4000-8000-000000000002') = 0,
                  'B ne voit pas le profil du technicien de A');
select pg_temp.fails(format($q$select public.revoke_membership(%L)$q$,
                            (select id from public.memberships where user_id = 'a0000000-0000-4000-8000-000000000002')),
                     'INVALID_MEMBERSHIP', 'B ne peut pas révoquer un salarié de A (il ne le voit même pas)');
reset role;
-- même tentative avec l'identifiant exact, obtenu hors de l'application
insert into ids select 'memTech', id::text from public.memberships where user_id = 'a0000000-0000-4000-8000-000000000002';
select pg_temp.login('b0000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.fails(format($q$select public.revoke_membership(%L)$q$, pg_temp.id('memTech')),
                     'FORBIDDEN', 'B ne peut pas révoquer un salarié de A même en connaissant son identifiant');
select pg_temp.fails(format($q$select public.grant_delegation(%L, 'invite_members', now() + interval '10 days')$q$, pg_temp.id('memTech')),
                     'FORBIDDEN', 'B ne peut pas déléguer de droits chez A');
reset role;

-- ===== Délégations =====================================================
select pg_temp.login('a0000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.fails(format($q$select public.grant_delegation(%L, 'invite_members', now() + interval '91 days')$q$, pg_temp.id('memTech')),
                     'MAX_90_DAYS', 'une délégation ne dépasse pas 90 jours');
insert into ids select 'delTech', public.grant_delegation(pg_temp.id('memTech'), 'invite_members', now() + interval '30 days')::text;
reset role;

select pg_temp.login('a0000000-0000-4000-8000-000000000002');
set local role authenticated;
select pg_temp.ok(public.has_permission(pg_temp.id('orgA'), 'invite_members'), 'la délégation donne le droit prévu');
select pg_temp.ok(length(public.invite_member(pg_temp.id('orgA'), 'apprenti@test.wesha', 'technician')) = 64,
                  'le délégataire peut inviter un technicien');
select pg_temp.fails(format($q$select public.invite_member(%L, 'chef@test.wesha', 'admin')$q$, pg_temp.id('orgA')),
                     'FORBIDDEN', 'le délégataire ne peut pas créer d''administrateur');
select pg_temp.ok(not public.has_permission(pg_temp.id('orgB'), 'invite_members'), 'la délégation ne vaut que pour A');
reset role;

-- ===== Révocation immédiate ============================================
select pg_temp.login('a0000000-0000-4000-8000-000000000001');
set local role authenticated;
select public.revoke_membership(pg_temp.id('memTech'));
select pg_temp.fails('select public.leave_organization(' || quote_literal(pg_temp.txt('orgA')) || ')',
                     'LAST_OWNER', 'le dernier propriétaire ne peut pas quitter l''entreprise');
select pg_temp.ok((select count(*) from public.audit_log where organization_id = pg_temp.id('orgA')) >= 7,
                  'chaque action sensible est journalisée');
reset role;

select pg_temp.login('a0000000-0000-4000-8000-000000000002');
set local role authenticated;
select pg_temp.ok((select count(*) from public.organizations) = 0, 'révoqué, le technicien ne voit plus A');
select pg_temp.ok(not public.has_permission(pg_temp.id('orgA'), 'invite_members'), 'révoqué, sa délégation tombe');
select pg_temp.fails(format($q$select public.invite_member(%L, 'z@test.wesha', 'technician')$q$, pg_temp.id('orgA')),
                     'FORBIDDEN', 'révoqué, il ne peut plus inviter');
select pg_temp.ok((select count(*) from public.memberships where user_id = auth.uid()) = 1,
                  'il garde la trace de son ancien rattachement (son propre historique)');
reset role;

-- ===== Contraintes de la base ==========================================
select pg_temp.fails(format($q$insert into public.delegations (organization_id, grantee_membership_id, permission, granted_by, expires_at)
                               values (%L, %L, 'broadcast', 'a0000000-0000-4000-8000-000000000001', now() + interval '91 days')$q$,
                            pg_temp.id('orgA'), pg_temp.id('memTech')),
                     'check constraint', 'même un accès technique ne peut pas créer une délégation de plus de 90 jours');

\echo
\echo '>>> TOUS LES TESTS SONT PASSÉS'
rollback;
