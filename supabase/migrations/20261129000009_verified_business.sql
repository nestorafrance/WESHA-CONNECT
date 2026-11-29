-- =====================================================================
-- WESHA CONNECT — Migration 9 : WESHA VERIFIED BUSINESS (§121, lot V1)
--
-- Ce qui existait : SIRET + données SIRENE, dépôt du Kbis en espace privé,
-- décision manuelle par l'administrateur WESHA, refus des doublons SIREN,
-- invitations, aucune action tant que l'entreprise n'est pas vérifiée.
--
-- Ajouts V1 :
--  * 8 statuts lisibles : incomplete, submitted, in_review, info_requested,
--    verified, renewal_due, rejected, suspended (calculés, aucune donnée
--    existante n'est modifiée) ;
--  * vérification du représentant : nom, qualité (dirigeant inscrit au
--    registre / délégation), mandat obligatoire en cas de délégation ;
--  * justificatif de moins de 3 mois (date déclarée, contrôlée par l'admin) ;
--  * prise en charge, demande de complément, réponse de l'entreprise ;
--  * validation uniquement avec la liste de contrôle complète, motif
--    obligatoire en cas de refus ;
--  * séparation des responsabilités : un administrateur WESHA ne peut pas
--    vérifier, suspendre ni rétablir une entreprise dont il est membre ;
--  * validité d'un an, statut « à renouveler » 30 jours avant l'échéance,
--    accès coupé à l'échéance ;
--  * suspension / rétablissement motivés, journalisés, notifiés ;
--  * une entreprise suspendue ou échue perd aussi l'accès aux chantiers
--    des autres (y compris ses techniciens affectés).
-- Rien n'est supprimé. Les entreprises déjà vérifiées n'ont pas de date
-- d'échéance (null) et restent vérifiées.
-- =====================================================================

alter table public.organizations
  add column if not exists verification_expires_at timestamptz,
  add column if not exists suspended_reason text;

alter table public.join_requests
  add column if not exists document_date            date,
  add column if not exists representative_name      text,
  add column if not exists representative_quality   text,
  add column if not exists delegation_document_path text,
  add column if not exists review_started_at        timestamptz,
  add column if not exists reviewer                 uuid references auth.users (id),
  add column if not exists info_requested_at        timestamptz,
  add column if not exists info_request_note        text,
  add column if not exists checklist                jsonb;
alter table public.join_requests drop constraint if exists join_requests_rep_quality;
alter table public.join_requests add constraint join_requests_rep_quality
  check (representative_quality is null or representative_quality in ('dirigeant', 'delegation'));

-- ---------------------------------------------------------------------
-- Vérification effective : vérifiée, non archivée, non échue
-- ---------------------------------------------------------------------
create or replace function public.org_is_verified(p_org uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.organizations
                 where id = p_org and verification = 'verified' and archived_at is null
                   and (verification_expires_at is null or verification_expires_at > now()));
$$;

-- Constat du test : un chef d'une entreprise suspendue pouvait encore
-- modifier ses interventions (is_manager_of ne regardait que le rôle).
-- Désormais, être « chef » pour les affaires suppose une entreprise
-- vérifiée, non suspendue et non échue. La gestion du compte lui-même
-- (vérification, membres) reste sur has_role.
create or replace function public.is_manager_of(p_org uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.has_role(p_org, array['owner','admin','manager']::public.member_role[])
     and public.org_is_verified(p_org);
$$;

-- Les contrôles de chantier passent désormais tous par org_is_verified
create or replace function public.can_manage_site(p_site uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.site_participants sp
    join public.memberships m on m.organization_id = sp.organization_id
    where sp.site_id = p_site and sp.kind = 'entreprise' and m.user_id = auth.uid() and m.status = 'active'
      and m.role in ('owner','admin','manager') and public.org_is_verified(sp.organization_id));
$$;

create or replace function public.is_site_party(p_site uuid, p_kind public.participant_kind)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.site_participants sp
    join public.memberships m on m.organization_id = sp.organization_id
    where sp.site_id = p_site and sp.kind = p_kind and m.user_id = auth.uid() and m.status = 'active'
      and public.org_is_verified(sp.organization_id));
$$;

create or replace function public.is_assigned(p_int uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.assignments a
                 join public.memberships m on m.id = a.membership_id
                 where a.intervention_id = p_int and m.user_id = auth.uid() and m.status = 'active'
                   and public.org_is_verified(m.organization_id));
$$;

create or replace function public.can_see_site(p_site uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.can_manage_site(p_site)
      or public.is_site_client(p_site)
      or public.is_site_supplier(p_site)
      or public.is_platform_admin()
      or exists (
        select 1 from public.assignments a
        join public.interventions i on i.id = a.intervention_id
        join public.memberships m on m.id = a.membership_id
        where i.site_id = p_site and m.user_id = auth.uid() and m.status = 'active'
          and m.organization_id = i.organization_id and public.org_is_verified(m.organization_id));
$$;

-- ---------------------------------------------------------------------
-- Statut lisible (8 états). Visible des membres et de l'admin WESHA
-- uniquement ; renvoie null à toute autre personne.
-- ---------------------------------------------------------------------
create or replace function public.org_verification_step(p_org uuid)
returns text language plpgsql stable security definer set search_path = '' as $$
declare o public.organizations; r public.join_requests;
begin
  if not (public.is_member(p_org) or public.is_platform_admin()) then return null; end if;
  select * into o from public.organizations where id = p_org;
  if o.id is null then return null; end if;
  select * into r from public.join_requests
   where organization_id = p_org and kind = 'verification' and status = 'pending'
   order by created_at desc limit 1;
  if o.verification = 'suspended' then return 'suspended'; end if;
  if o.verification = 'verified' then
    if r.id is not null and r.info_requested_at is not null then return 'info_requested'; end if;
    if o.verification_expires_at is not null and o.verification_expires_at < now() + interval '30 days' then
      return 'renewal_due';
    end if;
    return 'verified';
  end if;
  if r.id is not null then
    if r.info_requested_at is not null then return 'info_requested'; end if;
    if r.review_started_at is not null then return 'in_review'; end if;
    return 'submitted';
  end if;
  if o.verification = 'rejected' then return 'rejected'; end if;
  return 'incomplete';
end $$;

-- ---------------------------------------------------------------------
-- Contrôle commun des pièces (interne)
-- ---------------------------------------------------------------------
create or replace function public.check_verification_fields(p_org uuid, p_document_path text, p_document_date date,
  p_representative_name text, p_representative_quality text, p_delegation_path text)
returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if p_document_path is null or split_part(p_document_path, '/', 1) <> p_org::text then
    raise exception 'INVALID_DOCUMENT_PATH';
  end if;
  if p_document_date is null then raise exception 'DOCUMENT_DATE_REQUIRED'; end if;
  if p_document_date > current_date then raise exception 'INVALID_DATE'; end if;
  if p_document_date < (current_date - interval '3 months')::date then raise exception 'DOCUMENT_TOO_OLD'; end if;
  if coalesce(char_length(trim(p_representative_name)), 0) < 3 then raise exception 'REPRESENTATIVE_REQUIRED'; end if;
  if p_representative_quality is null or p_representative_quality not in ('dirigeant', 'delegation') then
    raise exception 'REPRESENTATIVE_REQUIRED';
  end if;
  if p_representative_quality = 'delegation'
     and (p_delegation_path is null or split_part(p_delegation_path, '/', 1) <> p_org::text) then
    raise exception 'DELEGATION_REQUIRED';
  end if;
end $$;

-- Renouvellement possible dans les 30 jours avant l'échéance ou après
create or replace function public.org_can_renew(p_org uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.organizations where id = p_org and verification = 'verified'
                 and verification_expires_at is not null and verification_expires_at < now() + interval '30 days');
$$;

-- ---------------------------------------------------------------------
-- 1. Dépôt par le dirigeant déclarant
-- ---------------------------------------------------------------------
drop function if exists public.submit_verification(uuid, text, text);
create or replace function public.submit_verification(p_org uuid, p_document_path text, p_message text default null,
  p_document_date date default null, p_representative_name text default null,
  p_representative_quality text default null, p_delegation_path text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_state public.org_verification;
begin
  if not public.has_role(p_org, array['owner']::public.member_role[]) then raise exception 'FORBIDDEN'; end if;
  select verification into v_state from public.organizations where id = p_org;
  if v_state = 'suspended' then raise exception 'ORG_SUSPENDED'; end if;
  if public.org_is_verified(p_org) and not public.org_can_renew(p_org) then raise exception 'ALREADY_VERIFIED'; end if;
  if exists (select 1 from public.join_requests where organization_id = p_org and kind = 'verification' and status = 'pending') then
    raise exception 'ALREADY_PENDING';
  end if;
  perform public.check_verification_fields(p_org, p_document_path, p_document_date,
    p_representative_name, p_representative_quality, p_delegation_path);
  insert into public.join_requests (organization_id, user_id, kind, document_path, message,
    document_date, representative_name, representative_quality, delegation_document_path)
  values (p_org, auth.uid(), 'verification', p_document_path, p_message,
    p_document_date, trim(p_representative_name), p_representative_quality, p_delegation_path)
  returning id into v_id;
  perform public.write_audit(p_org, 'verification.submitted', 'join_requests', v_id,
    jsonb_build_object('quality', p_representative_quality, 'renewal', v_state = 'verified'));
  return v_id;
end $$;

-- ---------------------------------------------------------------------
-- 2. Actions de l'administrateur WESHA (jamais sur sa propre entreprise)
-- ---------------------------------------------------------------------
create or replace function public.assert_neutral_admin(p_org uuid)
returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_platform_admin() then raise exception 'FORBIDDEN'; end if;
  if exists (select 1 from public.memberships where organization_id = p_org and user_id = auth.uid()) then
    raise exception 'CONFLICT_OF_INTEREST';
  end if;
end $$;

create or replace function public.start_verification_review(p_request uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.join_requests;
begin
  select * into r from public.join_requests where id = p_request for update;
  if r.id is null or r.kind <> 'verification' or r.status <> 'pending' then raise exception 'INVALID_REQUEST'; end if;
  perform public.assert_neutral_admin(r.organization_id);
  update public.join_requests set review_started_at = coalesce(review_started_at, now()), reviewer = auth.uid()
   where id = p_request;
  perform public.write_audit(r.organization_id, 'verification.review_started', 'join_requests', p_request);
end $$;

create or replace function public.request_verification_info(p_request uuid, p_note text)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.join_requests;
begin
  select * into r from public.join_requests where id = p_request for update;
  if r.id is null or r.kind <> 'verification' or r.status <> 'pending' then raise exception 'INVALID_REQUEST'; end if;
  perform public.assert_neutral_admin(r.organization_id);
  if coalesce(char_length(trim(p_note)), 0) < 5 then raise exception 'REASON_REQUIRED'; end if;
  update public.join_requests
     set info_requested_at = now(), info_request_note = trim(p_note),
         review_started_at = coalesce(review_started_at, now()), reviewer = auth.uid()
   where id = p_request;
  perform public.write_audit(r.organization_id, 'verification.info_requested', 'join_requests', p_request,
    jsonb_build_object('note', trim(p_note)));
  perform public.notify(array(select user_id from public.memberships where organization_id = r.organization_id
                               and status = 'active' and role = 'owner'),
    'yellow', 'Vérification : complément demandé', trim(p_note), '#/entreprise/verification');
end $$;

create or replace function public.answer_verification_request(p_request uuid, p_document_path text default null,
  p_message text default null, p_document_date date default null, p_representative_name text default null,
  p_representative_quality text default null, p_delegation_path text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.join_requests;
begin
  select * into r from public.join_requests where id = p_request for update;
  if r.id is null or r.kind <> 'verification' or r.status <> 'pending' or r.info_requested_at is null then
    raise exception 'INVALID_REQUEST';
  end if;
  if not public.has_role(r.organization_id, array['owner']::public.member_role[]) then raise exception 'FORBIDDEN'; end if;
  r.document_path            := coalesce(p_document_path, r.document_path);
  r.document_date            := coalesce(p_document_date, r.document_date);
  r.representative_name      := coalesce(nullif(trim(p_representative_name), ''), r.representative_name);
  r.representative_quality   := coalesce(p_representative_quality, r.representative_quality);
  r.delegation_document_path := coalesce(p_delegation_path, r.delegation_document_path);
  perform public.check_verification_fields(r.organization_id, r.document_path, r.document_date,
    r.representative_name, r.representative_quality, r.delegation_document_path);
  update public.join_requests
     set document_path = r.document_path, document_date = r.document_date,
         representative_name = r.representative_name, representative_quality = r.representative_quality,
         delegation_document_path = r.delegation_document_path,
         message = coalesce(p_message, message), info_requested_at = null
   where id = p_request;
  perform public.write_audit(r.organization_id, 'verification.info_provided', 'join_requests', p_request);
  if r.reviewer is not null then
    perform public.notify(array[r.reviewer], 'grey', 'Complément reçu',
      (select legal_name from public.organizations where id = r.organization_id), '#/admin');
  end if;
end $$;

drop function if exists public.decide_verification(uuid, boolean, text);
create or replace function public.decide_verification(p_request uuid, p_approve boolean, p_note text default null,
  p_checklist jsonb default null)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.join_requests;
begin
  select * into r from public.join_requests where id = p_request for update;
  if r.id is null or r.kind <> 'verification' or r.status <> 'pending' then raise exception 'INVALID_REQUEST'; end if;
  perform public.assert_neutral_admin(r.organization_id);
  if p_approve then
    if r.document_date is null or r.representative_name is null or r.representative_quality is null then
      raise exception 'INFO_MISSING';   -- ancienne demande : demander un complément
    end if;
    if r.info_requested_at is not null then raise exception 'INFO_PENDING'; end if;
    if coalesce((p_checklist ->> 'identity_matches_registry')::boolean, false) is not true
       or coalesce((p_checklist ->> 'document_recent')::boolean, false) is not true
       or coalesce((p_checklist ->> 'representative_has_power')::boolean, false) is not true
       or coalesce((p_checklist ->> 'company_active')::boolean, false) is not true then
      raise exception 'CHECKLIST_INCOMPLETE';
    end if;
  elsif coalesce(char_length(trim(p_note)), 0) < 5 then
    raise exception 'REASON_REQUIRED';
  end if;
  update public.join_requests
     set status = case when p_approve then 'approved'::public.request_status else 'rejected'::public.request_status end,
         decided_by = auth.uid(), decided_at = now(), decision_note = p_note, checklist = p_checklist,
         reviewer = coalesce(reviewer, auth.uid()), review_started_at = coalesce(review_started_at, now())
   where id = p_request;
  if p_approve then
    update public.organizations
       set verification = 'verified', verified_at = now(),
           verification_expires_at = now() + interval '1 year', suspended_reason = null
     where id = r.organization_id;
  else
    -- un refus de renouvellement ne retire pas la vérification en cours :
    -- elle tombera seule à l'échéance
    update public.organizations set verification = 'rejected', verified_at = null
     where id = r.organization_id and verification <> 'verified';
  end if;
  perform public.write_audit(r.organization_id,
    case when p_approve then 'verification.approved' else 'verification.rejected' end,
    'organizations', r.organization_id, jsonb_build_object('note', p_note, 'checklist', p_checklist));
  perform public.notify(array(select user_id from public.memberships where organization_id = r.organization_id
                               and status = 'active' and role = 'owner'),
    case when p_approve then 'green' else 'red' end::public.notif_level,
    case when p_approve then 'Entreprise vérifiée' else 'Vérification refusée' end,
    p_note, '#/entreprise/verification');
end $$;

create or replace function public.suspend_organization(p_org uuid, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform public.assert_neutral_admin(p_org);
  if coalesce(char_length(trim(p_reason)), 0) < 5 then raise exception 'REASON_REQUIRED'; end if;
  if not exists (select 1 from public.organizations where id = p_org and verification <> 'suspended') then
    raise exception 'INVALID_STATUS';
  end if;
  update public.organizations set verification = 'suspended', suspended_reason = trim(p_reason) where id = p_org;
  perform public.write_audit(p_org, 'organization.suspended', 'organizations', p_org, jsonb_build_object('reason', trim(p_reason)));
  perform public.notify(array(select user_id from public.memberships where organization_id = p_org
                               and status = 'active' and role in ('owner','admin')),
    'red', 'Compte entreprise suspendu', trim(p_reason), '#/entreprise/verification');
end $$;

create or replace function public.reinstate_organization(p_org uuid, p_note text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform public.assert_neutral_admin(p_org);
  if coalesce(char_length(trim(p_note)), 0) < 5 then raise exception 'REASON_REQUIRED'; end if;
  if not exists (select 1 from public.organizations where id = p_org and verification = 'suspended') then
    raise exception 'INVALID_STATUS';
  end if;
  update public.organizations
     set verification = case when verified_at is not null then 'verified'::public.org_verification
                             else 'pending'::public.org_verification end,
         suspended_reason = null
   where id = p_org;
  perform public.write_audit(p_org, 'organization.reinstated', 'organizations', p_org, jsonb_build_object('note', trim(p_note)));
  perform public.notify(array(select user_id from public.memberships where organization_id = p_org
                               and status = 'active' and role in ('owner','admin')),
    'green', 'Compte entreprise rétabli', trim(p_note), '#/entreprise/verification');
end $$;

-- Dépôt des pièces : aussi pendant un renouvellement ou un complément
drop policy if exists verification_docs_insert on storage.objects;
create policy verification_docs_insert on storage.objects for insert to authenticated
  with check (
    bucket_id = 'verification-docs'
    and public.has_role(public.storage_org_of(name), array['owner']::public.member_role[])
    and (not public.org_is_verified(public.storage_org_of(name))
         or public.org_can_renew(public.storage_org_of(name))
         or exists (select 1 from public.join_requests j where j.organization_id = public.storage_org_of(name)
                    and j.kind = 'verification' and j.status = 'pending' and j.info_requested_at is not null)));

-- ---------------------------------------------------------------------
-- Droits : même convention que les migrations précédentes
-- ---------------------------------------------------------------------
revoke execute on all functions in schema public from public, anon;
grant  execute on all functions in schema public to authenticated;
grant  execute on function public.ping() to anon;
revoke execute on function public.write_audit(uuid, text, text, uuid, jsonb) from authenticated;
revoke execute on function public.handle_new_user() from authenticated;
revoke execute on function public.touch_updated_at() from authenticated;
revoke execute on function public.notify(uuid[], public.notif_level, text, text, text) from authenticated;
revoke execute on function public.log_event(uuid, text, text, jsonb) from authenticated;
revoke execute on function public.org_manager_ids(uuid) from authenticated;
revoke execute on function public.assigned_user_ids(uuid) from authenticated;
revoke execute on function public.site_client_user_ids(uuid) from authenticated;
revoke execute on function public.log_material_event(uuid, text, text) from authenticated;
revoke execute on function public.doc_technician_ids(uuid) from authenticated;
revoke execute on function public.hide_notifications_on_exit() from authenticated;
revoke execute on function public.check_verification_fields(uuid, text, date, text, text, text) from authenticated;
revoke execute on function public.assert_neutral_admin(uuid) from authenticated;
