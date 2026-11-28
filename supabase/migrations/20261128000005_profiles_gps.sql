-- =====================================================================
-- WESHA CONNECT — Migration 5 : les 5 profils + point GPS des chantiers
--
-- Profils (déterminés par chantier) :
--   1. Administrateur WESHA  : platform_admins. Lecture de tout, sauf
--      messages internes des entreprises et codes d'accès.
--   2. Chef d'entreprise     : owner / admin / manager d'une entreprise
--      participant au chantier en tant qu'« entreprise ».
--   3. Technicien            : membre « technician », ne voit que ses
--      interventions affectées (inchangé).
--   4. Client                : membre d'une organisation participant en
--      tant que « client ». Lecture de l'avancement, des photos partagées,
--      des réserves ; peut écrire des messages partagés et signaler une
--      réserve. Jamais de codes d'accès, jamais de planification.
--   5. Fournisseur           : membre d'une organisation participant en
--      tant que « fournisseur ». Voit la fiche logistique du chantier
--      (adresse, GPS, livraisons, horaires, sécurité), les messages
--      partagés, les diffusions qui lui sont adressées. Ne voit ni les
--      interventions, ni les photos des autres, ni les codes.
-- =====================================================================

create type public.participant_kind as enum ('entreprise', 'client', 'fournisseur');

alter table public.site_participants add column kind public.participant_kind not null default 'entreprise';
alter table public.site_invitations  add column kind public.participant_kind not null default 'entreprise';

-- Point GPS saisi à la main (chantiers neufs sans adresse) — localise un
-- LIEU, jamais une personne.
alter table public.sites
  add column latitude  numeric(9,6) check (latitude  between -90  and 90),
  add column longitude numeric(9,6) check (longitude between -180 and 180),
  add constraint sites_gps_pair check ((latitude is null) = (longitude is null));

-- ---------------------------------------------------------------------
-- Fonctions de contrôle
-- ---------------------------------------------------------------------
create or replace function public.site_kind_of(p_site uuid, p_org uuid)
returns public.participant_kind language sql stable security definer set search_path = '' as $$
  select kind from public.site_participants where site_id = p_site and organization_id = p_org;
$$;

-- Chef d'entreprise d'une ENTREPRISE du chantier (les clients et
-- fournisseurs n'administrent jamais un chantier).
create or replace function public.can_manage_site(p_site uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.site_participants sp
    join public.memberships m on m.organization_id = sp.organization_id
    join public.organizations o on o.id = sp.organization_id
    where sp.site_id = p_site and sp.kind = 'entreprise' and m.user_id = auth.uid() and m.status = 'active'
      and m.role in ('owner','admin','manager') and o.verification = 'verified');
$$;

create or replace function public.is_site_party(p_site uuid, p_kind public.participant_kind)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.site_participants sp
    join public.memberships m on m.organization_id = sp.organization_id
    join public.organizations o on o.id = sp.organization_id
    where sp.site_id = p_site and sp.kind = p_kind and m.user_id = auth.uid() and m.status = 'active'
      and o.verification = 'verified');
$$;

create or replace function public.is_site_client(p_site uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.is_site_party(p_site, 'client');
$$;

create or replace function public.is_site_supplier(p_site uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.is_site_party(p_site, 'fournisseur');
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
          and m.organization_id = i.organization_id);
$$;

create or replace function public.can_see_intervention(p_int uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.interventions i where i.id = p_int and (
    (public.is_manager_of(i.organization_id) and public.can_see_site(i.site_id))
    or public.is_assigned(i.id)
    or (i.shared and public.can_manage_site(i.site_id))
    or (i.shared and public.is_site_client(i.site_id))
    or public.is_platform_admin()));
$$;

-- Profil de l'utilisateur sur un chantier (pour l'interface)
create or replace function public.my_site_profile(p_site uuid)
returns text language sql stable security definer set search_path = '' as $$
  select case
    when public.can_manage_site(p_site) then 'chef'
    when public.is_site_client(p_site) then 'client'
    when public.is_site_supplier(p_site) then 'fournisseur'
    when exists (select 1 from public.assignments a
                 join public.interventions i on i.id = a.intervention_id
                 join public.memberships m on m.id = a.membership_id
                 where i.site_id = p_site and m.user_id = auth.uid() and m.status = 'active') then 'technicien'
    when public.is_platform_admin() then 'admin'
    else null end;
$$;

create or replace function public.site_client_user_ids(p_site uuid)
returns uuid[] language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(distinct m.user_id), '{}') from public.site_participants sp
  join public.memberships m on m.organization_id = sp.organization_id
  where sp.site_id = p_site and sp.kind = 'client' and m.status = 'active';
$$;

-- ---------------------------------------------------------------------
-- Lecture : clients et administrateur
-- ---------------------------------------------------------------------
drop policy reports_read on public.reports;
create policy reports_read on public.reports for select to authenticated
  using (author = auth.uid()
         or (public.is_manager_of(organization_id) and public.can_see_site(site_id))
         or (shared and public.can_manage_site(site_id))
         or (shared and public.is_site_client(site_id))
         or (intervention_id is not null and public.can_see_intervention(intervention_id))
         or public.is_platform_admin());

drop policy media_read on public.media;
create policy media_read on public.media for select to authenticated
  using (author = auth.uid()
         or (public.is_manager_of(organization_id) and public.can_see_site(site_id))
         or (shared and public.can_manage_site(site_id))
         or (shared and public.is_site_client(site_id))
         or (intervention_id is not null and public.can_see_intervention(intervention_id))
         or public.is_platform_admin());

drop policy site_media_read on storage.objects;
create policy site_media_read on storage.objects for select to authenticated
  using (bucket_id = 'site-media' and (
    owner_id = auth.uid()::text
    or exists (select 1 from public.media m where m.storage_path = objects.name
               and (m.author = auth.uid()
                    or (public.is_manager_of(m.organization_id) and public.can_see_site(m.site_id))
                    or (m.shared and public.can_manage_site(m.site_id))
                    or (m.shared and public.is_site_client(m.site_id))
                    or (m.intervention_id is not null and public.can_see_intervention(m.intervention_id))
                    or public.is_platform_admin()))));

-- Messages internes : jamais lisibles par l'administrateur WESHA
-- (inchangé : il faut être membre de l'entreprise).

-- ---------------------------------------------------------------------
-- Actions
-- ---------------------------------------------------------------------

-- Invitation avec un type de participant
drop function public.create_site_invitation(uuid, text);
create or replace function public.create_site_invitation(p_site uuid, p_role_label text,
  p_kind public.participant_kind default 'entreprise')
returns text language plpgsql security definer set search_path = '' as $$
declare v_token text; v_org uuid;
begin
  if not public.is_site_owner_manager(p_site) then raise exception 'FORBIDDEN'; end if;
  select owner_org_id into v_org from public.sites where id = p_site;
  v_token := replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');
  insert into public.site_invitations (site_id, role_label, token_hash, invited_by, kind)
  values (p_site, coalesce(nullif(trim(p_role_label), ''),
            case p_kind when 'client' then 'Client' when 'fournisseur' then 'Fournisseur' else 'Partenaire' end),
          encode(sha256(convert_to(v_token, 'UTF8')), 'hex'), auth.uid(), coalesce(p_kind, 'entreprise'));
  perform public.write_audit(v_org, 'site_invitation.created', 'sites', p_site,
                             jsonb_build_object('role_label', p_role_label, 'kind', p_kind));
  return v_token;
end $$;

drop function public.peek_site_invitation(text);
create or replace function public.peek_site_invitation(p_token text)
returns table (site_name text, inviter_org text, role_label text, valid boolean, kind public.participant_kind)
language sql stable security definer set search_path = '' as $$
  select s.name, o.legal_name, i.role_label,
         (i.accepted_at is null and i.expires_at > now()), i.kind
  from public.site_invitations i
  join public.sites s on s.id = i.site_id
  join public.organizations o on o.id = s.owner_org_id
  where i.token_hash = encode(sha256(convert_to(p_token, 'UTF8')), 'hex') and auth.uid() is not null;
$$;

create or replace function public.accept_site_invitation(p_token text, p_org uuid)
returns uuid language plpgsql security definer set search_path = '' as $$
declare i public.site_invitations; v_owner uuid;
begin
  if not public.org_is_verified(p_org) or not public.is_manager_of(p_org) then raise exception 'FORBIDDEN'; end if;
  select * into i from public.site_invitations
   where token_hash = encode(sha256(convert_to(p_token, 'UTF8')), 'hex') for update;
  if i.id is null or i.accepted_at is not null or i.expires_at < now() then raise exception 'INVALID_INVITATION'; end if;
  insert into public.site_participants (site_id, organization_id, role_label, added_by, kind)
  values (i.site_id, p_org, i.role_label, auth.uid(), i.kind) on conflict do nothing;
  update public.site_invitations set accepted_at = now(), accepted_org = p_org where id = i.id;
  select owner_org_id into v_owner from public.sites where id = i.site_id;
  perform public.write_audit(v_owner, 'site.partner_joined', 'sites', i.site_id,
                             jsonb_build_object('org', p_org, 'kind', i.kind));
  perform public.notify(public.org_manager_ids(v_owner), 'green', 'Nouveau participant sur le chantier',
    (select legal_name from public.organizations where id = p_org) || ' a rejoint le chantier ('
      || i.role_label || ')', '#/chantier/' || i.site_id);
  return i.site_id;
end $$;

-- Chantier : GPS à la création et à la modification
drop function public.create_site(uuid, text, text, text, text, text, text, text, text, text, text, text, text, text, text);
create or replace function public.create_site(p_org uuid, p_name text, p_role_label text,
  p_reference text default null, p_address text default null, p_postal_code text default null,
  p_city text default null, p_client_name text default null, p_access_notes text default null,
  p_parking_notes text default null, p_delivery_notes text default null, p_hours text default null,
  p_amenities text default null, p_safety_notes text default null, p_contacts text default null,
  p_latitude numeric default null, p_longitude numeric default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  if not public.org_is_verified(p_org)
     or not (public.is_manager_of(p_org) or public.has_permission(p_org, 'manage_sites')) then
    raise exception 'FORBIDDEN';
  end if;
  if (p_latitude is null) <> (p_longitude is null) then raise exception 'GPS_INCOMPLETE'; end if;
  insert into public.sites (owner_org_id, name, reference, address, postal_code, city, client_name,
    access_notes, parking_notes, delivery_notes, hours, amenities, safety_notes, contacts, created_by,
    latitude, longitude)
  values (p_org, p_name, p_reference, p_address, p_postal_code, p_city, p_client_name,
    p_access_notes, p_parking_notes, p_delivery_notes, p_hours, p_amenities, p_safety_notes, p_contacts, auth.uid(),
    p_latitude, p_longitude)
  returning id into v_id;
  insert into public.site_participants (site_id, organization_id, role_label, added_by, kind)
  values (v_id, p_org, coalesce(nullif(trim(p_role_label), ''), 'Maître d''ouvrage délégué'), auth.uid(), 'entreprise');
  insert into public.site_secrets (site_id) values (v_id);
  perform public.write_audit(p_org, 'site.created', 'sites', v_id);
  return v_id;
end $$;

create or replace function public.set_site_gps(p_site uuid, p_latitude numeric, p_longitude numeric)
returns void language plpgsql security definer set search_path = '' as $$
declare v_org uuid;
begin
  if not public.is_site_owner_manager(p_site) then raise exception 'FORBIDDEN'; end if;
  if (p_latitude is null) <> (p_longitude is null) then raise exception 'GPS_INCOMPLETE'; end if;
  update public.sites set latitude = p_latitude, longitude = p_longitude where id = p_site
  returning owner_org_id into v_org;
  perform public.write_audit(v_org, 'site.gps_updated', 'sites', p_site);
end $$;

-- Affaires et interventions : réservées aux ENTREPRISES du chantier
create or replace function public.create_job(p_org uuid, p_site uuid, p_reference text, p_title text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  if not (public.is_manager_of(p_org) or public.has_permission(p_org, 'manage_jobs'))
     or public.site_kind_of(p_site, p_org) is distinct from 'entreprise' then
    raise exception 'FORBIDDEN';
  end if;
  insert into public.jobs (organization_id, site_id, reference, title, created_by)
  values (p_org, p_site, p_reference, p_title, auth.uid()) returning id into v_id;
  perform public.write_audit(p_org, 'job.created', 'jobs', v_id);
  return v_id;
end $$;

create or replace function public.create_intervention(p_org uuid, p_site uuid, p_title text, p_kind text,
  p_date_planned date default null, p_start_time time default null, p_zone text default null,
  p_equipment text default null, p_job uuid default null, p_go_required boolean default true,
  p_go_decider_org uuid default null, p_shared boolean default true, p_notes text default null,
  p_date_requested date default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_decider uuid;
begin
  if not public.org_is_verified(p_org) or not public.is_manager_of(p_org)
     or public.site_kind_of(p_site, p_org) is distinct from 'entreprise' then
    raise exception 'FORBIDDEN';
  end if;
  v_decider := coalesce(p_go_decider_org, (select owner_org_id from public.sites where id = p_site));
  if public.site_kind_of(p_site, v_decider) is distinct from 'entreprise' then
    raise exception 'INVALID_GO_DECIDER';
  end if;
  if p_job is not null and not exists (select 1 from public.jobs where id = p_job and organization_id = p_org) then
    raise exception 'INVALID_JOB';
  end if;
  insert into public.interventions (organization_id, site_id, job_id, title, kind, zone, equipment,
    status, go_required, go_decider_org_id, date_requested, date_planned, start_time, shared, notes, created_by)
  values (p_org, p_site, p_job, p_title, coalesce(p_kind, 'autre'), p_zone, p_equipment,
    case when p_date_planned is null then 'a_preparer' else 'planifie' end::public.intervention_status,
    coalesce(p_go_required, true), v_decider, p_date_requested, p_date_planned, p_start_time,
    coalesce(p_shared, true), p_notes, auth.uid())
  returning id into v_id;
  perform public.log_event(v_id, 'created', p_title);
  perform public.write_audit(p_org, 'intervention.created', 'interventions', v_id);
  return v_id;
end $$;

-- Fin de travaux : le client du chantier est prévenu directement
create or replace function public.set_intervention_status(p_int uuid, p_status public.intervention_status, p_note text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare i public.interventions; v_manager boolean; v_assigned boolean; v_photos int;
begin
  select * into i from public.interventions where id = p_int for update;
  if i.id is null then raise exception 'NOT_FOUND'; end if;
  v_manager := public.is_manager_of(i.organization_id);
  v_assigned := public.is_assigned(p_int);
  if not (v_manager or v_assigned) then raise exception 'FORBIDDEN'; end if;
  if not v_manager and p_status not in ('en_cours','bloque','a_verifier') then raise exception 'FORBIDDEN'; end if;
  if not v_manager and i.status = 'bloque' then raise exception 'BLOCKED_NEEDS_MANAGER'; end if;
  if p_status in ('en_cours','autorise') and i.go_required and i.go_status <> 'granted' then
    raise exception 'GO_REQUIRED';
  end if;
  update public.interventions set status = p_status, updated_at = now(),
    date_actual = case when p_status = 'en_cours' and date_actual is null
                       then (now() at time zone 'Europe/Paris')::date else date_actual end,
    progress = case when p_status in ('termine','receptionne','a_verifier') then 100 else progress end
  where id = p_int;
  perform public.log_event(p_int, 'status', p_note, jsonb_build_object('from', i.status, 'to', p_status));
  if p_status = 'bloque' then
    perform public.notify(public.org_manager_ids(i.organization_id), 'red', 'Intervention bloquée',
      i.title || coalesce(' — ' || p_note, ''), '#/intervention/' || p_int);
  elsif p_status = 'a_verifier' then
    perform public.notify(public.org_manager_ids(i.organization_id), 'yellow', 'Intervention à vérifier',
      i.title, '#/intervention/' || p_int);
  end if;
  if p_status in ('a_verifier','termine') and i.status not in ('a_verifier','termine','receptionne') and i.shared then
    select count(*) into v_photos from public.media where intervention_id = p_int and shared;
    perform public.notify(public.site_client_user_ids(i.site_id), 'green', 'Travaux terminés',
      i.title || ' — ' || (select legal_name from public.organizations where id = i.organization_id)
        || case when v_photos > 0 then ' · ' || v_photos || ' photo(s)' else '' end,
      '#/intervention/' || p_int);
  end if;
end $$;

-- Signalement : un client ou un fournisseur peut signaler, mais ne
-- bloque jamais automatiquement l'intervention d'une entreprise.
create or replace function public.create_report(p_site uuid, p_org uuid, p_category text, p_description text,
  p_urgency text default 'normale', p_int uuid default null, p_zone text default null, p_shared boolean default true)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid; i public.interventions; v_owner uuid; v_level public.notif_level; v_kind public.participant_kind;
begin
  v_kind := public.site_kind_of(p_site, p_org);
  if not public.can_see_site(p_site) or not public.is_member(p_org) or v_kind is null then
    raise exception 'FORBIDDEN';
  end if;
  if p_int is not null then
    select * into i from public.interventions where id = p_int;
    if i.id is null or i.site_id <> p_site or not public.can_see_intervention(p_int) then raise exception 'INVALID_INTERVENTION'; end if;
  end if;
  insert into public.reports (site_id, intervention_id, organization_id, author, author_label, category,
    urgency, description, zone, shared)
  values (p_site, p_int, p_org, auth.uid(), public.user_label(p_org), p_category,
    coalesce(p_urgency, 'normale'), p_description, p_zone, coalesce(p_shared, true))
  returning id into v_id;
  if v_kind = 'entreprise' and p_int is not null and p_category in ('chantier_non_pret','acces_impossible','materiel_manquant',
       'defaut_technique','erreur_dimensions','danger','coactivite','zone_occupee','absence_autorisation')
     and i.status not in ('termine','receptionne') then
    update public.interventions set status = 'bloque', updated_at = now() where id = p_int;
    perform public.log_event(p_int, 'status', p_description,
      jsonb_build_object('from', i.status, 'to', 'bloque', 'report', v_id));
  end if;
  select owner_org_id into v_owner from public.sites where id = p_site;
  v_level := case when p_urgency = 'critique' or p_category = 'danger' then 'red' else 'yellow' end;
  perform public.notify(public.org_manager_ids(p_org)
      || case when coalesce(p_shared, true) then public.org_manager_ids(v_owner) else '{}'::uuid[] end
      || case when p_int is not null and coalesce(p_shared, true)
              then public.org_manager_ids(i.go_decider_org_id) || public.org_manager_ids(i.organization_id)
              else '{}'::uuid[] end,
    v_level, 'Signalement : ' || replace(p_category, '_', ' '), left(p_description, 140), '#/chantier/' || p_site);
  return v_id;
end $$;

-- Photos : un fournisseur ne rattache pas de photo à une intervention
create or replace function public.register_media(p_site uuid, p_org uuid, p_path text, p_category text,
  p_caption text default null, p_int uuid default null, p_report uuid default null, p_shared boolean default true)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  if not public.can_see_site(p_site) or not public.is_member(p_org)
     or public.site_kind_of(p_site, p_org) is null
     or split_part(p_path, '/', 1) <> p_site::text then
    raise exception 'FORBIDDEN';
  end if;
  if not exists (select 1 from storage.objects where bucket_id = 'site-media' and name = p_path
                 and owner_id = auth.uid()::text) then
    raise exception 'FILE_NOT_FOUND';
  end if;
  if p_int is not null and not (exists (select 1 from public.interventions where id = p_int and site_id = p_site)
                                and public.can_see_intervention(p_int)) then
    raise exception 'INVALID_INTERVENTION';
  end if;
  insert into public.media (site_id, intervention_id, report_id, organization_id, author, author_label,
    storage_path, category, caption, shared)
  values (p_site, p_int, p_report, p_org, auth.uid(), public.user_label(p_org), p_path,
    coalesce(p_category, 'pendant'), p_caption, coalesce(p_shared, true))
  returning id into v_id;
  if p_int is not null then perform public.log_event(p_int, 'photo', p_caption, jsonb_build_object('media', v_id)); end if;
  return v_id;
end $$;

-- Diffusion : envoyée par une entreprise ; clients et fournisseurs
-- destinataires reçoivent tous leurs membres.
create or replace function public.create_broadcast(p_site uuid, p_org uuid, p_kind text, p_title text,
  p_body text, p_target_orgs uuid[], p_requires_ack boolean default true, p_int uuid default null,
  p_include_technicians boolean default false)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_users uuid[];
begin
  if not public.org_is_verified(p_org)
     or not (public.is_manager_of(p_org) or public.has_permission(p_org, 'broadcast'))
     or public.site_kind_of(p_site, p_org) is distinct from 'entreprise' then
    raise exception 'FORBIDDEN';
  end if;
  if p_target_orgs is null or cardinality(p_target_orgs) = 0 then raise exception 'NO_RECIPIENT'; end if;
  if exists (select 1 from unnest(p_target_orgs) t where not exists (
       select 1 from public.site_participants where site_id = p_site and organization_id = t)) then
    raise exception 'RECIPIENT_NOT_ON_SITE';
  end if;
  insert into public.broadcasts (site_id, intervention_id, organization_id, author, author_label, kind, title, body, requires_ack)
  values (p_site, p_int, p_org, auth.uid(), public.user_label(p_org), p_kind, p_title, p_body, coalesce(p_requires_ack, true))
  returning id into v_id;

  insert into public.broadcast_recipients (broadcast_id, user_id, organization_id, recipient_label)
  select distinct on (m.user_id) v_id, m.user_id, m.organization_id,
         trim(coalesce(p.first_name,'') || ' ' || coalesce(p.last_name,'')) || ' · ' || o.legal_name
  from public.memberships m
  join public.organizations o on o.id = m.organization_id
  left join public.profiles p on p.id = m.user_id
  where m.organization_id = any (p_target_orgs) and m.status = 'active' and m.user_id <> auth.uid()
    and (m.role in ('owner','admin','manager')
         or public.site_kind_of(p_site, m.organization_id) in ('client','fournisseur')
         or (p_include_technicians and m.organization_id = p_org)
         or (p_int is not null and exists (select 1 from public.assignments a
               where a.intervention_id = p_int and a.membership_id = m.id)));

  select coalesce(array_agg(user_id), '{}') into v_users from public.broadcast_recipients where broadcast_id = v_id;
  perform public.notify(v_users, case when p_kind = 'alerte' then 'red' else 'yellow' end::public.notif_level,
    p_title, left(coalesce(p_body, ''), 140), '#/diffusion/' || v_id);
  return v_id;
end $$;

-- Mettre à jour un chantier : inclut le GPS par jsonb (lat/lng)
create or replace function public.update_site(p_site uuid, p_fields jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare s public.sites; v_lat numeric; v_lng numeric;
begin
  select * into s from public.sites where id = p_site;
  if s.id is null or not public.is_site_owner_manager(p_site) then raise exception 'FORBIDDEN'; end if;
  v_lat := case when p_fields ? 'latitude'  then nullif(p_fields->>'latitude', '')::numeric  else s.latitude end;
  v_lng := case when p_fields ? 'longitude' then nullif(p_fields->>'longitude', '')::numeric else s.longitude end;
  if (v_lat is null) <> (v_lng is null) then raise exception 'GPS_INCOMPLETE'; end if;
  update public.sites set
    name           = coalesce(nullif(p_fields->>'name', ''), name),
    reference      = case when p_fields ? 'reference'      then p_fields->>'reference'      else reference end,
    address        = case when p_fields ? 'address'        then p_fields->>'address'        else address end,
    postal_code    = case when p_fields ? 'postal_code'    then p_fields->>'postal_code'    else postal_code end,
    city           = case when p_fields ? 'city'           then p_fields->>'city'           else city end,
    client_name    = case when p_fields ? 'client_name'    then p_fields->>'client_name'    else client_name end,
    access_notes   = case when p_fields ? 'access_notes'   then p_fields->>'access_notes'   else access_notes end,
    parking_notes  = case when p_fields ? 'parking_notes'  then p_fields->>'parking_notes'  else parking_notes end,
    delivery_notes = case when p_fields ? 'delivery_notes' then p_fields->>'delivery_notes' else delivery_notes end,
    hours          = case when p_fields ? 'hours'          then p_fields->>'hours'          else hours end,
    amenities      = case when p_fields ? 'amenities'      then p_fields->>'amenities'      else amenities end,
    safety_notes   = case when p_fields ? 'safety_notes'   then p_fields->>'safety_notes'   else safety_notes end,
    contacts       = case when p_fields ? 'contacts'       then p_fields->>'contacts'       else contacts end,
    latitude       = v_lat,
    longitude      = v_lng
  where id = p_site;
  perform public.write_audit(s.owner_org_id, 'site.updated', 'sites', p_site);
end $$;

-- Droits : même convention que la migration 4 (fonctions recréées
-- => droits remis à plat).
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
