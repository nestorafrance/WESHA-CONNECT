-- =====================================================================
-- WESHA CONNECT — WESHA VERIFIED BUSINESS (§121) : tests V1
-- Statuts, pièces obligatoires, représentant, complément, liste de
-- contrôle, conflit d'intérêt de l'administrateur, doublons, usurpation,
-- invitations frauduleuses, élévation de privilèges, suspension, échéance.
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
  ('91000000-0000-4000-8000-000000000001', 'gerant@nouvelle.test'),     -- dirigeant déclarant de N
  ('91000000-0000-4000-8000-000000000002', 'tech@nouvelle.test'),       -- technicien de N
  ('91000000-0000-4000-8000-000000000003', 'usurpateur@autre.test'),    -- tente de reprendre le SIREN de N
  ('92000000-0000-4000-8000-000000000001', 'chef@promoteur.test'),      -- donneur d'ordre P (vérifié)
  ('93000000-0000-4000-8000-000000000001', 'chef@entreprise.test'),     -- entreprise E (vérifiée) sur le chantier de P
  ('93000000-0000-4000-8000-000000000002', 'adjoint@entreprise.test'),  -- administrateur de E (rôle admin)
  ('93000000-0000-4000-8000-000000000003', 'tech@entreprise.test'),
  ('94000000-0000-4000-8000-000000000001', 'admin@wesha.test'),         -- administrateur WESHA neutre
  ('94000000-0000-4000-8000-000000000002', 'admin2@wesha.test');        -- administrateur WESHA ET membre de N
insert into public.platform_admins (user_id) values
  ('94000000-0000-4000-8000-000000000001'), ('94000000-0000-4000-8000-000000000002');
insert into public.organizations (id, siren, legal_name, verification, verified_at, created_by) values
  ('0f200000-0000-4000-8000-00000000000b', '812345671', 'Promoteur', 'verified', now(), '92000000-0000-4000-8000-000000000001'),
  ('0f300000-0000-4000-8000-00000000000e', '812345672', 'Entreprise E', 'verified', now(), '93000000-0000-4000-8000-000000000001');
insert into public.memberships (id, organization_id, user_id, role) values
  ('f2000000-0000-4000-8000-000000000001', '0f200000-0000-4000-8000-00000000000b', '92000000-0000-4000-8000-000000000001', 'owner'),
  ('f3000000-0000-4000-8000-000000000001', '0f300000-0000-4000-8000-00000000000e', '93000000-0000-4000-8000-000000000001', 'owner'),
  ('f3000000-0000-4000-8000-000000000002', '0f300000-0000-4000-8000-00000000000e', '93000000-0000-4000-8000-000000000002', 'admin'),
  ('f3000000-0000-4000-8000-000000000003', '0f300000-0000-4000-8000-00000000000e', '93000000-0000-4000-8000-000000000003', 'technician');

-- ===== 1. Inscription : statut « incomplet » =============================
select pg_temp.login('91000000-0000-4000-8000-000000000001');
set local role authenticated;
insert into ids select 'N', public.create_organization('898765432', 'Nouvelle SARL', 'SARL', '43.32B', 'A',
  '89876543200015', '1 rue Test', '75001', 'Paris', array['metallier'], 'metallier')::text;
select pg_temp.ok(public.org_verification_step(pg_temp.id('N')) = 'incomplete', 'nouvelle entreprise : « inscription incomplète »');
select pg_temp.fails(format($q$select public.create_site(%L, 'X', 'X')$q$, pg_temp.id('N')), 'FORBIDDEN',
  'non vérifiée : aucun chantier réel');
select pg_temp.fails(format($q$select public.invite_member(%L, 'x@y.test', 'technician')$q$, pg_temp.id('N')), 'FORBIDDEN',
  'non vérifiée : aucune invitation de collaborateur');
reset role;
-- technicien de N et admin2 membres de N (ajout direct, pour les tests)
insert into public.memberships (organization_id, user_id, role) values
  (pg_temp.id('N'), '91000000-0000-4000-8000-000000000002', 'technician'),
  (pg_temp.id('N'), '94000000-0000-4000-8000-000000000002', 'guest');

-- ===== 2. Doublons et usurpation =========================================
select pg_temp.login('91000000-0000-4000-8000-000000000003');
set local role authenticated;
select pg_temp.fails($q$select public.create_organization('898765432', 'Fausse Nouvelle', 'SAS', null, 'A', null, null, null, null, null, null)$q$,
  'ORG_EXISTS', 'doublon : le même SIREN ne peut pas être réenregistré');
select pg_temp.ok((select count(*) from public.find_organization_by_siren('898765432')) = 1
  and (select legal_name from public.find_organization_by_siren('898765432')) = 'Nouvelle SARL',
  'doublon détecté : on propose le rattachement sans rien révéler (ni membres, ni clients, ni affaires)');
select pg_temp.ok(public.org_verification_step(pg_temp.id('N')) is null, 'un tiers ne voit pas le statut de vérification de N');
select pg_temp.ok((select count(*) from public.join_requests where organization_id = pg_temp.id('N')) = 0, 'un tiers ne voit pas les demandes de N');
select pg_temp.fails(format($q$insert into storage.objects (bucket_id, name, owner_id) values ('verification-docs', %L, auth.uid()::text)$q$,
  pg_temp.id('N') || '/faux-kbis.pdf'), 'row-level security', 'un tiers ne peut pas déposer de faux Kbis pour N');
select pg_temp.fails(format($q$select public.submit_verification(%L, %L, null, current_date, 'Moi', 'dirigeant')$q$,
  pg_temp.id('N'), pg_temp.id('N') || '/k.pdf'), 'FORBIDDEN', 'un tiers ne peut pas demander la vérification de N');
insert into ids select 'jr', public.request_join(pg_temp.id('N'), 'Je suis le vrai gérant')::text;
select pg_temp.ok((select count(*) from public.memberships where organization_id = pg_temp.id('N')) = 0,
  'une demande de rattachement ne donne aucun accès tant qu''elle n''est pas acceptée');
reset role;

-- ===== 3. Dépôt des pièces : contrôles serveur ===========================
select pg_temp.login('91000000-0000-4000-8000-000000000002');
set local role authenticated;
select pg_temp.fails(format($q$select public.submit_verification(%L, %L, null, current_date, 'Tech', 'dirigeant')$q$,
  pg_temp.id('N'), pg_temp.id('N') || '/k.pdf'), 'FORBIDDEN', 'un technicien ne peut pas engager l''entreprise');
reset role;
select pg_temp.login('91000000-0000-4000-8000-000000000001');
set local role authenticated;
insert into storage.objects (bucket_id, name, owner_id) values
  ('verification-docs', pg_temp.id('N') || '/kbis.pdf', auth.uid()::text),
  ('verification-docs', pg_temp.id('N') || '/mandat.pdf', auth.uid()::text);
select pg_temp.fails(format($q$select public.submit_verification(%L, %L)$q$, pg_temp.id('N'), pg_temp.id('N') || '/kbis.pdf'),
  'DOCUMENT_DATE_REQUIRED', 'date du justificatif obligatoire');
select pg_temp.fails(format($q$select public.submit_verification(%L, %L, null, current_date - 120, 'Jean Martin', 'dirigeant')$q$,
  pg_temp.id('N'), pg_temp.id('N') || '/kbis.pdf'), 'DOCUMENT_TOO_OLD', 'Kbis de plus de 3 mois refusé');
select pg_temp.fails(format($q$select public.submit_verification(%L, %L, null, current_date + 5, 'Jean Martin', 'dirigeant')$q$,
  pg_temp.id('N'), pg_temp.id('N') || '/kbis.pdf'), 'INVALID_DATE', 'date future refusée');
select pg_temp.fails(format($q$select public.submit_verification(%L, %L, null, current_date - 5, null, 'dirigeant')$q$,
  pg_temp.id('N'), pg_temp.id('N') || '/kbis.pdf'), 'REPRESENTATIVE_REQUIRED', 'représentant obligatoire');
select pg_temp.fails(format($q$select public.submit_verification(%L, %L, null, current_date - 5, 'Paul Salarié', 'delegation')$q$,
  pg_temp.id('N'), pg_temp.id('N') || '/kbis.pdf'), 'DELEGATION_REQUIRED', 'salarié délégué : mandat obligatoire');
select pg_temp.fails(format($q$select public.submit_verification(%L, %L, null, current_date - 5, 'Jean Martin', 'dirigeant')$q$,
  pg_temp.id('N'), '0f300000-0000-4000-8000-00000000000e/kbis.pdf'), 'INVALID_DOCUMENT_PATH', 'pièce prise dans le dossier d''une autre entreprise refusée');
insert into ids select 'req', public.submit_verification(pg_temp.id('N'), pg_temp.id('N') || '/kbis.pdf', 'Merci',
  current_date - 20, 'Paul Salarié', 'delegation', pg_temp.id('N') || '/mandat.pdf')::text;
select pg_temp.ok(public.org_verification_step(pg_temp.id('N')) = 'submitted', 'statut « demande déposée »');
select pg_temp.fails(format($q$select public.submit_verification(%L, %L, null, current_date - 5, 'Jean Martin', 'dirigeant')$q$,
  pg_temp.id('N'), pg_temp.id('N') || '/kbis.pdf'), 'ALREADY_PENDING', 'une seule demande en cours');
select pg_temp.ok(not public.org_is_verified(pg_temp.id('N')), 'le dépôt d''un document ne vaut pas validation');
-- tentatives de contournement direct
select pg_temp.fails(format($q$update public.organizations set verification = 'verified' where id = %L$q$, pg_temp.id('N')),
  'permission denied', 'le déclarant ne peut pas se déclarer vérifié');
select pg_temp.fails(format($q$update public.join_requests set status = 'approved' where id = %L$q$, pg_temp.id('req')),
  'permission denied', 'le déclarant ne peut pas approuver sa demande');
select pg_temp.fails(format($q$select public.decide_verification(%L, true, null, '{"identity_matches_registry":true,"document_recent":true,"representative_has_power":true,"company_active":true}')$q$,
  pg_temp.id('req')), 'FORBIDDEN', 'le déclarant ne peut pas se valider lui-même');
reset role;
select pg_temp.login('91000000-0000-4000-8000-000000000002');
set local role authenticated;
select pg_temp.ok((select count(*) from storage.objects where bucket_id = 'verification-docs') = 0, 'le technicien de N ne voit pas le Kbis ni le mandat');
select pg_temp.ok((select count(*) from public.join_requests where kind = 'verification') = 0, 'le technicien de N ne voit pas la demande');
reset role;
select pg_temp.login('93000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select count(*) from storage.objects where bucket_id = 'verification-docs') = 0, 'une autre entreprise ne voit aucun justificatif');
select pg_temp.fails(format($q$select public.start_verification_review(%L)$q$, pg_temp.id('req')), 'FORBIDDEN',
  'une entreprise ne peut pas instruire une vérification');
select pg_temp.fails(format($q$select public.suspend_organization(%L, 'concurrent gênant')$q$, pg_temp.id('N')), 'FORBIDDEN',
  'une entreprise ne peut pas en suspendre une autre');
reset role;

-- ===== 4. Instruction par l'administrateur WESHA =========================
select pg_temp.login('94000000-0000-4000-8000-000000000002');
set local role authenticated;
select pg_temp.fails(format($q$select public.start_verification_review(%L)$q$, pg_temp.id('req')), 'CONFLICT_OF_INTEREST',
  'un administrateur WESHA membre de l''entreprise ne peut pas l''instruire');
select pg_temp.fails(format($q$select public.decide_verification(%L, true, null, '{"identity_matches_registry":true,"document_recent":true,"representative_has_power":true,"company_active":true}')$q$,
  pg_temp.id('req')), 'CONFLICT_OF_INTEREST', 'ni la valider (séparation des responsabilités, fondateur compris)');
reset role;
select pg_temp.login('94000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select count(*) from storage.objects where bucket_id = 'verification-docs' and name like pg_temp.id('N') || '/%') = 2,
  'l''administrateur WESHA peut lire le Kbis et le mandat');
select public.start_verification_review(pg_temp.id('req'));
select pg_temp.ok(public.org_verification_step(pg_temp.id('N')) = 'in_review', 'statut « vérification en cours »');
select pg_temp.fails(format($q$select public.decide_verification(%L, true)$q$, pg_temp.id('req')), 'CHECKLIST_INCOMPLETE',
  'validation impossible sans liste de contrôle');
select pg_temp.fails(format($q$select public.decide_verification(%L, true, null, '{"identity_matches_registry":true,"document_recent":true}')$q$,
  pg_temp.id('req')), 'CHECKLIST_INCOMPLETE', 'validation impossible si un point n''est pas contrôlé (pouvoir du représentant)');
select pg_temp.fails(format($q$select public.decide_verification(%L, false)$q$, pg_temp.id('req')), 'REASON_REQUIRED',
  'refus impossible sans motif');
select pg_temp.fails(format($q$select public.request_verification_info(%L, 'ok')$q$, pg_temp.id('req')), 'REASON_REQUIRED',
  'demande de complément : motif précis obligatoire');
select public.request_verification_info(pg_temp.id('req'), 'Le mandat n''est pas signé par le gérant inscrit au Kbis.');
select pg_temp.ok(public.org_verification_step(pg_temp.id('N')) = 'info_requested', 'statut « justificatif complémentaire demandé »');
select pg_temp.fails(format($q$select public.decide_verification(%L, true, null, '{"identity_matches_registry":true,"document_recent":true,"representative_has_power":true,"company_active":true}')$q$,
  pg_temp.id('req')), 'INFO_PENDING', 'pas de validation tant que le complément n''est pas fourni');
reset role;
select pg_temp.ok((select count(*) from public.notifications where user_id = '91000000-0000-4000-8000-000000000001'
  and title like 'Vérification : complément%') = 1, 'le dirigeant déclarant est prévenu du complément demandé');

select pg_temp.login('93000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.fails(format($q$select public.answer_verification_request(%L, %L)$q$, pg_temp.id('req'), pg_temp.id('N') || '/kbis.pdf'),
  'FORBIDDEN', 'une autre entreprise ne peut pas répondre à la place de N');
reset role;
select pg_temp.login('91000000-0000-4000-8000-000000000001');
set local role authenticated;
insert into storage.objects (bucket_id, name, owner_id) values ('verification-docs', pg_temp.id('N') || '/mandat-signe.pdf', auth.uid()::text);
select pg_temp.ok(true, 'pendant un complément, le déclarant peut déposer une nouvelle pièce');
select public.answer_verification_request(pg_temp.id('req'), p_delegation_path => pg_temp.id('N') || '/mandat-signe.pdf',
  p_message => 'Mandat signé joint');
select pg_temp.ok(public.org_verification_step(pg_temp.id('N')) = 'in_review', 'complément fourni : retour en « vérification en cours »');
reset role;

select pg_temp.login('94000000-0000-4000-8000-000000000001');
set local role authenticated;
select public.decide_verification(pg_temp.id('req'), true, 'Kbis, SIRENE et mandat concordants',
  '{"identity_matches_registry":true,"document_recent":true,"representative_has_power":true,"company_active":true}');
reset role;
select pg_temp.ok(public.org_is_verified(pg_temp.id('N')), 'entreprise vérifiée après contrôle humain complet');
select pg_temp.ok((select verification_expires_at between now() + interval '364 days' and now() + interval '366 days'
  from public.organizations where id = pg_temp.id('N')), 'vérification valable un an');
select pg_temp.ok((select count(*) from public.audit_log where organization_id = pg_temp.id('N') and action like 'verification.%') = 5,
  'chaque étape est journalisée (dépôt, prise en charge, complément, réponse, décision)');
select pg_temp.login('91000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok(public.org_verification_step(pg_temp.id('N')) = 'verified', 'statut « entreprise vérifiée »');
-- élévation de privilèges à l'invitation
select pg_temp.fails(format($q$select public.invite_member(%L, 'second@nouvelle.test', 'owner')$q$, pg_temp.id('N')), 'FORBIDDEN',
  'personne ne peut inviter un second propriétaire');
insert into ids select 'tokAdm', public.invite_member(pg_temp.id('N'), 'adjoint@nouvelle.test', 'admin');
reset role;

-- ===== 5. Invitations frauduleuses =======================================
insert into auth.users (id, email) values ('91000000-0000-4000-8000-000000000004', 'adjoint@nouvelle.test');
select pg_temp.login('91000000-0000-4000-8000-000000000003');
set local role authenticated;
select pg_temp.fails(format($q$select public.accept_invitation(%L)$q$, (select v from ids where k = 'tokAdm')), 'EMAIL_MISMATCH',
  'une invitation interceptée ne peut pas être utilisée par une autre adresse');
reset role;
update public.invitations set expires_at = now() - interval '1 minute' where organization_id = pg_temp.id('N');
select pg_temp.login('91000000-0000-4000-8000-000000000004');
set local role authenticated;
select pg_temp.fails(format($q$select public.accept_invitation(%L)$q$, (select v from ids where k = 'tokAdm')), 'INVALID_INVITATION',
  'une invitation expirée est refusée');
reset role;
update public.invitations set expires_at = now() + interval '1 day' where organization_id = pg_temp.id('N');
select pg_temp.login('91000000-0000-4000-8000-000000000004');
set local role authenticated;
select public.accept_invitation((select v from ids where k = 'tokAdm'));
select pg_temp.fails(format($q$select public.invite_member(%L, 'autre@nouvelle.test', 'admin')$q$, pg_temp.id('N')), 'FORBIDDEN',
  'un administrateur ne peut pas créer un autre administrateur (pas d''auto-élévation)');
select pg_temp.fails(format($q$select public.submit_verification(%L, %L, null, current_date, 'Adjoint', 'dirigeant')$q$,
  pg_temp.id('N'), pg_temp.id('N') || '/kbis.pdf'), 'FORBIDDEN', 'seul le propriétaire engage la vérification');
reset role;

-- ===== 6. Suspension : plus aucun accès aux affaires réelles =============
select pg_temp.login('92000000-0000-4000-8000-000000000001');
set local role authenticated;
insert into ids select 'S', public.create_site('0f200000-0000-4000-8000-00000000000b', 'Chantier P', 'Promoteur')::text;
insert into ids select 'inv', public.create_site_invitation(pg_temp.id('S'), 'Métallier');
reset role;
select pg_temp.login('93000000-0000-4000-8000-000000000001');
set local role authenticated;
select public.accept_site_invitation((select v from ids where k = 'inv'), '0f300000-0000-4000-8000-00000000000e');
insert into ids select 'int', public.create_intervention('0f300000-0000-4000-8000-00000000000e', pg_temp.id('S'), 'Pose', 'pose',
  current_date, p_go_required => false)::text;
select public.assign_technician(pg_temp.id('int'), 'f3000000-0000-4000-8000-000000000003');
reset role;
select pg_temp.login('94000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.fails($q$select public.suspend_organization('0f300000-0000-4000-8000-00000000000e', '')$q$, 'REASON_REQUIRED',
  'suspension impossible sans motif');
select public.suspend_organization('0f300000-0000-4000-8000-00000000000e', 'Kbis signalé falsifié, en cours de contrôle');
reset role;
select pg_temp.login('93000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok(public.org_verification_step('0f300000-0000-4000-8000-00000000000e') = 'suspended', 'statut « compte suspendu » visible du chef');
select pg_temp.ok((select count(*) from public.sites where id = pg_temp.id('S')) = 0, 'suspendue : le chef ne voit plus le chantier du donneur d''ordre');
select pg_temp.fails($q$select public.create_site('0f300000-0000-4000-8000-00000000000e', 'X', 'X')$q$, 'FORBIDDEN', 'suspendue : aucune création');
select pg_temp.fails(format($q$select public.set_intervention_status(%L, 'en_cours')$q$, pg_temp.id('int')), '', 'suspendue : aucune action');
reset role;
select pg_temp.login('93000000-0000-4000-8000-000000000003');
set local role authenticated;
select pg_temp.ok((select count(*) from public.interventions where id = pg_temp.id('int')) = 0
  and (select count(*) from public.sites where id = pg_temp.id('S')) = 0, 'suspendue : le technicien affecté ne voit plus la mission');
reset role;
select pg_temp.login('92000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select count(*) from public.sites where id = pg_temp.id('S')) = 1, 'le donneur d''ordre garde son chantier');
reset role;
select pg_temp.login('94000000-0000-4000-8000-000000000001');
set local role authenticated;
select public.reinstate_organization('0f300000-0000-4000-8000-00000000000e', 'Contrôle effectué auprès du greffe : Kbis authentique');
reset role;
select pg_temp.login('93000000-0000-4000-8000-000000000003');
set local role authenticated;
select pg_temp.ok((select count(*) from public.interventions where id = pg_temp.id('int')) = 1, 'rétablie : le technicien retrouve sa mission');
reset role;

-- ===== 7. Échéance et renouvellement =====================================
update public.organizations set verification_expires_at = now() + interval '10 days' where id = '0f300000-0000-4000-8000-00000000000e';
select pg_temp.login('93000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok(public.org_verification_step('0f300000-0000-4000-8000-00000000000e') = 'renewal_due'
  and public.org_is_verified('0f300000-0000-4000-8000-00000000000e'), 'à 10 jours de l''échéance : « à renouveler », accès maintenu');
insert into storage.objects (bucket_id, name, owner_id) values ('verification-docs', '0f300000-0000-4000-8000-00000000000e/kbis-2027.pdf', auth.uid()::text);
insert into ids select 'ren', public.submit_verification('0f300000-0000-4000-8000-00000000000e', '0f300000-0000-4000-8000-00000000000e/kbis-2027.pdf',
  null, current_date - 2, 'Chef E', 'dirigeant')::text;
select pg_temp.ok(true, 'renouvellement déposé avant l''échéance');
reset role;
update public.organizations set verification_expires_at = now() - interval '1 minute' where id = '0f300000-0000-4000-8000-00000000000e';
select pg_temp.login('93000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok(not public.org_is_verified('0f300000-0000-4000-8000-00000000000e')
  and (select count(*) from public.sites where id = pg_temp.id('S')) = 0, 'échéance dépassée : accès coupé jusqu''au renouvellement');
reset role;
select pg_temp.login('94000000-0000-4000-8000-000000000001');
set local role authenticated;
select public.decide_verification(pg_temp.id('ren'), true, 'Renouvelé',
  '{"identity_matches_registry":true,"document_recent":true,"representative_has_power":true,"company_active":true}');
reset role;
select pg_temp.ok(public.org_is_verified('0f300000-0000-4000-8000-00000000000e'), 'renouvellement validé : accès rétabli');

rollback;
\echo '>>> TOUS LES TESTS VERIFIED BUSINESS SONT PASSÉS'
