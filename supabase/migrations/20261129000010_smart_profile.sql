-- =====================================================================
-- WESHA CONNECT — Migration 10 : WESHA SMART PROFILE (§122, lot V1)
--
-- Constat de l'audit : le rôle « manager » (chargé d'affaires) donnait
-- accès à TOUTES les affaires de l'entreprise, comme le dirigeant, et
-- recevait les alertes de tous les chantiers. Contraire au §122.9.
--
-- Nouvelle règle :
--  * dirigeant / administrateur (owner, admin) : toute l'entreprise ;
--  * chargé d'affaires (manager) : uniquement les chantiers qui lui sont
--    attribués par le dirigeant (table site_staff), ou qu'il a créés ;
--  * secrétaire (guest + attribution) : lecture seule des chantiers
--    attribués (pas de matériel, pas de validation, pas d'écriture) ;
--  * technicien : inchangé (ses interventions affectées).
--  * fonction (dirigeant, chargé d'affaires, secrétaire, technicien) et
--    métier (serrurerie, ascenseurs…) servent à adapter l'interface ;
--    ils ne donnent AUCUN droit. Les droits restent le rôle, les
--    attributions de chantiers et les délégations, contrôlés ici.
--  * personne ne s'attribue lui-même une fonction ou un chantier.
-- Données existantes : aucune n'est modifiée. Pour ne pas couper la démo,
-- les chargés d'affaires existants sont rattachés aux chantiers existants
-- de leur entreprise (lignes ajoutées dans la nouvelle table, révocables).
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Fonction et métier (interface uniquement)
-- ---------------------------------------------------------------------
alter table public.memberships
  add column if not exists function_code text,
  add column if not exists trade_code    text references public.trades (code);
alter table public.memberships drop constraint if exists memberships_function_code;
alter table public.memberships add constraint memberships_function_code
  check (function_code is null or function_code in ('dirigeant', 'charge_affaires', 'secretaire', 'technicien'));

alter table public.invitations
  add column if not exists first_name    text,
  add column if not exists last_name     text,
  add column if not exists function_code text,
  add column if not exists trade_code    text references public.trades (code);
alter table public.invitations drop constraint if exists invitations_function_code;
alter table public.invitations add constraint invitations_function_code
  check (function_code is null or function_code in ('dirigeant', 'charge_affaires', 'secretaire', 'technicien'));

-- ---------------------------------------------------------------------
-- 2. Attribution des chantiers (et donc de leurs affaires)
-- ---------------------------------------------------------------------
create table if not exists public.site_staff (
  id              uuid primary key default gen_random_uuid(),
  site_id         uuid not null references public.sites (id),
  membership_id   uuid not null references public.memberships (id),
  organization_id uuid not null references public.organizations (id),
  granted_by      uuid references auth.users (id),
  granted_at      timestamptz not null default now(),
  revoked_by      uuid references auth.users (id),
  revoked_at      timestamptz
);
create unique index if not exists site_staff_one_active on public.site_staff (site_id, membership_id) where revoked_at is null;
create index if not exists site_staff_membership on public.site_staff (membership_id) where revoked_at is null;
alter table public.site_staff enable row level security;
revoke all on public.site_staff from anon, authenticated;
grant select on public.site_staff to authenticated;

-- Dirigeant / administrateur de l'entreprise (toute l'entreprise)
create or replace function public.is_org_manager(p_org uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.has_role(p_org, array['owner','admin']::public.member_role[]) and public.org_is_verified(p_org);
$$;

-- L'utilisateur est rattaché, pour l'entreprise p_org, au chantier p_site
create or replace function public.is_staff_on_site(p_org uuid, p_site uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_site is not null and public.org_is_verified(p_org) and exists (
    select 1 from public.site_staff st
    join public.memberships m on m.id = st.membership_id
    where st.site_id = p_site and st.organization_id = p_org and st.revoked_at is null
      and m.user_id = auth.uid() and m.status = 'active' and m.organization_id = p_org);
$$;

-- Rattaché à ce chantier pour n'importe laquelle de ses entreprises
create or replace function public.is_site_staff(p_site uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.site_staff st
    join public.memberships m on m.id = st.membership_id
    join public.site_participants sp on sp.site_id = st.site_id and sp.organization_id = st.organization_id
    where st.site_id = p_site and st.revoked_at is null and sp.kind = 'entreprise'
      and m.user_id = auth.uid() and m.status = 'active' and public.org_is_verified(st.organization_id));
$$;

-- « Chef » pour un chantier : dirigeant/admin, ou chargé d'affaires attribué.
-- p_site null : seuls le dirigeant et l'administrateur passent.
create or replace function public.is_manager_of_site(p_org uuid, p_site uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.is_org_manager(p_org)
      or (public.has_role(p_org, array['manager']::public.member_role[]) and public.is_staff_on_site(p_org, p_site));
$$;

-- is_manager_of(org) garde son nom mais ne vaut plus que pour le
-- dirigeant et l'administrateur (toute l'entreprise).
create or replace function public.is_manager_of(p_org uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.is_org_manager(p_org);
$$;

-- Destinataires des alertes : dirigeant/admin, plus les chargés
-- d'affaires attribués au chantier concerné (et seulement eux).
create or replace function public.org_manager_ids(p_org uuid)
returns uuid[] language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(user_id), '{}') from public.memberships
  where organization_id = p_org and status = 'active' and role in ('owner','admin');
$$;
create or replace function public.site_manager_ids(p_org uuid, p_site uuid)
returns uuid[] language sql stable security definer set search_path = '' as $$
  select public.org_manager_ids(p_org) || coalesce((select array_agg(m.user_id)
    from public.site_staff st join public.memberships m on m.id = st.membership_id
    where st.site_id = p_site and st.organization_id = p_org and st.revoked_at is null
      and m.status = 'active' and m.role = 'manager'), '{}');
$$;

create policy site_staff_read on public.site_staff for select to authenticated
  using (public.is_org_manager(organization_id)
         or exists (select 1 from public.memberships m where m.id = membership_id and m.user_id = auth.uid()));

-- ---------------------------------------------------------------------
-- 3. Visibilité des chantiers
-- ---------------------------------------------------------------------
create or replace function public.can_manage_site(p_site uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.site_participants sp
    where sp.site_id = p_site and sp.kind = 'entreprise'
      and public.is_manager_of_site(sp.organization_id, p_site));
$$;

create or replace function public.can_see_site(p_site uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.can_manage_site(p_site)
      or public.is_site_staff(p_site)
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

create or replace function public.is_site_owner_manager(p_site uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.sites s where s.id = p_site
                 and public.is_manager_of_site(s.owner_org_id, s.id));
$$;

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
    when public.is_site_staff(p_site) then 'secretaire'
    when public.is_platform_admin() then 'admin'
    else null end;
$$;

create or replace function public.can_see_intervention(p_int uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.interventions i where i.id = p_int and (
    (public.is_manager_of_site(i.organization_id, i.site_id) and public.can_see_site(i.site_id))
    or public.is_staff_on_site(i.organization_id, i.site_id)
    or public.is_assigned(i.id)
    or (i.shared and public.is_site_owner_manager(i.site_id))
    or (i.shared and public.is_manager_of_site(i.go_decider_org_id, i.site_id) and public.org_is_verified(i.go_decider_org_id))
    or (i.shared and public.is_site_client(i.site_id))
    or public.is_platform_admin()));
$$;

create or replace function public.can_decide_go(p_int uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.interventions i where i.id = p_int
                 and public.is_manager_of_site(i.go_decider_org_id, i.site_id) and public.org_is_verified(i.go_decider_org_id));
$$;

create or replace function public.can_see_document(p_doc uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.site_documents d where d.id = p_doc and (
       (public.is_member(d.organization_id) and (public.is_manager_of_site(d.organization_id, d.site_id)
          or public.is_staff_on_site(d.organization_id, d.site_id)
          or exists (select 1 from public.assignments a
                     join public.interventions i on i.id = a.intervention_id
                     join public.memberships m on m.id = a.membership_id
                     where i.site_id = d.site_id and m.user_id = auth.uid() and m.status = 'active'
                       and m.organization_id = d.organization_id)))
    or (d.shared and (public.is_site_owner_manager(d.site_id) or public.is_site_client(d.site_id)
          or exists (select 1 from public.assignments a
                     join public.interventions i on i.id = a.intervention_id
                     join public.memberships m on m.id = a.membership_id
                     join public.sites s on s.id = d.site_id
                     where i.site_id = d.site_id and m.user_id = auth.uid() and m.status = 'active'
                       and m.organization_id = s.owner_org_id)))));
$$;

-- Matériel : le demandeur, le dirigeant, le chargé d'affaires du chantier
create or replace function public.can_see_material_request(p_req uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.material_requests r where r.id = p_req
    and public.is_member(r.organization_id)
    and (r.requested_by = auth.uid() or public.is_manager_of_site(r.organization_id, r.site_id)));
$$;

create or replace function public.is_broadcast_sender(p_broadcast uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.broadcasts b where b.id = p_broadcast
                 and public.is_manager_of_site(b.organization_id, b.site_id));
$$;

-- Règles de lecture
drop policy if exists jobs_read on public.jobs;
create policy jobs_read on public.jobs for select to authenticated
  using (public.is_manager_of_site(organization_id, site_id) or public.is_staff_on_site(organization_id, site_id));

drop policy if exists mr_read on public.material_requests;
create policy mr_read on public.material_requests for select to authenticated
  using (public.is_member(organization_id)
         and (requested_by = auth.uid() or public.is_manager_of_site(organization_id, site_id)));

drop policy if exists reports_read on public.reports;
create policy reports_read on public.reports for select to authenticated
  using (author = auth.uid()
         or ((public.is_manager_of_site(organization_id, site_id) or public.is_staff_on_site(organization_id, site_id))
             and public.can_see_site(site_id))
         or (shared and public.is_site_owner_manager(site_id))
         or (shared and public.is_site_client(site_id))
         or (intervention_id is not null and public.can_see_intervention(intervention_id))
         or public.is_platform_admin());

drop policy if exists media_read on public.media;
create policy media_read on public.media for select to authenticated
  using (author = auth.uid()
         or ((public.is_manager_of_site(organization_id, site_id) or public.is_staff_on_site(organization_id, site_id))
             and public.can_see_site(site_id))
         or (shared and public.is_site_owner_manager(site_id))
         or (shared and public.is_site_client(site_id))
         or (intervention_id is not null and public.can_see_intervention(intervention_id))
         or public.is_platform_admin());

drop policy if exists site_media_read on storage.objects;
create policy site_media_read on storage.objects for select to authenticated
  using (bucket_id = 'site-media' and (
    owner_id = auth.uid()::text
    or exists (select 1 from public.media m where m.storage_path = objects.name
               and (m.author = auth.uid()
                    or ((public.is_manager_of_site(m.organization_id, m.site_id) or public.is_staff_on_site(m.organization_id, m.site_id))
                        and public.can_see_site(m.site_id))
                    or (m.shared and public.is_site_owner_manager(m.site_id))
                    or (m.shared and public.is_site_client(m.site_id))
                    or (m.intervention_id is not null and public.can_see_intervention(m.intervention_id))
                    or public.is_platform_admin()))));

drop policy if exists site_docs_insert on storage.objects;
create policy site_docs_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'site-docs' and exists (
    select 1 from public.site_documents d
    where d.id = public.storage_doc_of(objects.name) and d.site_id = public.storage_org_of(objects.name)
      and public.is_manager_of_site(d.organization_id, d.site_id)));

drop policy if exists broadcasts_read on public.broadcasts;
create policy broadcasts_read on public.broadcasts for select to authenticated
  using (public.is_manager_of_site(organization_id, site_id)
         or (public.is_broadcast_recipient(id) and public.can_see_site(site_id)));

-- ---------------------------------------------------------------------
-- 4. Actions : contrôle « chef » au niveau du chantier
-- ---------------------------------------------------------------------
create or replace function public.accept_site_invitation(p_token text, p_org uuid)
returns uuid language plpgsql security definer set search_path = '' as $$
declare i public.site_invitations; v_owner uuid; v_mem uuid;
begin
  if not public.org_is_verified(p_org)
     or not (public.is_org_manager(p_org) or public.has_role(p_org, array['manager']::public.member_role[])) then
    raise exception 'FORBIDDEN';
  end if;
  select * into i from public.site_invitations
   where token_hash = encode(sha256(convert_to(p_token, 'UTF8')), 'hex') for update;
  if i.id is null or i.accepted_at is not null or i.expires_at < now() then raise exception 'INVALID_INVITATION'; end if;
  insert into public.site_participants (site_id, organization_id, role_label, added_by, kind)
  values (i.site_id, p_org, i.role_label, auth.uid(), i.kind) on conflict do nothing;
  update public.site_invitations set accepted_at = now(), accepted_org = p_org where id = i.id;
  -- le chargé d'affaires qui accepte devient responsable de ce chantier
  if not public.is_org_manager(p_org) then
    select id into v_mem from public.memberships where organization_id = p_org and user_id = auth.uid() and status = 'active';
    insert into public.site_staff (site_id, membership_id, organization_id, granted_by)
    values (i.site_id, v_mem, p_org, auth.uid()) on conflict do nothing;
  end if;
  select owner_org_id into v_owner from public.sites where id = i.site_id;
  perform public.write_audit(v_owner, 'site.partner_joined', 'sites', i.site_id,
                             jsonb_build_object('org', p_org, 'kind', i.kind));
  perform public.notify(public.site_manager_ids(v_owner, i.site_id), 'green', 'Nouveau participant sur le chantier',
    (select legal_name from public.organizations where id = p_org) || ' a rejoint le chantier ('
      || i.role_label || ')', '#/chantier/' || i.site_id);
  return i.site_id;
end $$;

create or replace function public.create_site(p_org uuid, p_name text, p_role_label text, p_reference text default null,
  p_address text default null, p_postal_code text default null, p_city text default null, p_client_name text default null,
  p_access_notes text default null, p_parking_notes text default null, p_delivery_notes text default null,
  p_hours text default null, p_amenities text default null, p_safety_notes text default null, p_contacts text default null,
  p_latitude numeric default null, p_longitude numeric default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_mem uuid;
begin
  if not public.org_is_verified(p_org)
     or not (public.is_org_manager(p_org) or public.has_role(p_org, array['manager']::public.member_role[])
             or public.has_permission(p_org, 'manage_sites')) then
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
  -- le créateur qui n'est pas dirigeant devient responsable de ce chantier
  if not public.is_org_manager(p_org) then
    select id into v_mem from public.memberships where organization_id = p_org and user_id = auth.uid() and status = 'active';
    insert into public.site_staff (site_id, membership_id, organization_id, granted_by) values (v_id, v_mem, p_org, auth.uid());
  end if;
  perform public.write_audit(p_org, 'site.created', 'sites', v_id);
  return v_id;
end $$;

create or replace function public.add_document_version(p_doc uuid, p_path text, p_file_name text, p_index text default null,
  p_note text default null, p_mime text default null, p_size bigint default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare d public.site_documents; v_no int; v_id uuid; v_prev_bpe boolean;
begin
  select * into d from public.site_documents where id = p_doc for update;
  if d.id is null or not public.is_manager_of_site(d.organization_id, d.site_id) then raise exception 'FORBIDDEN'; end if;
  if d.archived_at is not null then raise exception 'INVALID_STATUS'; end if;
  if split_part(p_path, '/', 1) <> d.site_id::text or split_part(p_path, '/', 2) <> d.id::text then
    raise exception 'FORBIDDEN';
  end if;
  if not exists (select 1 from storage.objects where bucket_id = 'site-docs' and name = p_path
                 and owner_id = auth.uid()::text) then
    raise exception 'FILE_NOT_FOUND';
  end if;
  select coalesce(max(version_no), 0) + 1 into v_no from public.document_versions where document_id = p_doc;
  select exists (select 1 from public.document_versions where document_id = p_doc and status = 'bon_pour_execution')
    into v_prev_bpe;
  update public.document_versions set status = 'remplacee' where document_id = p_doc and status <> 'remplacee';
  insert into public.document_versions (document_id, version_no, index_label, storage_path, file_name, mime_type,
    size_bytes, note, uploaded_by, uploaded_label)
  values (p_doc, v_no, nullif(trim(p_index), ''), p_path, p_file_name, p_mime, p_size, p_note, auth.uid(),
    public.user_label(d.organization_id))
  returning id into v_id;
  perform public.write_audit(d.organization_id, 'document.version_added', 'document_versions', v_id,
    jsonb_build_object('document', p_doc, 'version', v_no));
  if v_prev_bpe then
    perform public.notify(public.doc_technician_ids(p_doc) || public.site_manager_ids(d.organization_id, d.site_id), 'yellow',
      'Plan modifié : attendre le bon pour exécution',
      d.title || ' — nouvelle version ' || coalesce(nullif(trim(p_index), ''), v_no::text) || ' publiée',
      '#/chantier/' || d.site_id || '?t=documents');
  end if;
  return v_id;
end $$;

create or replace function public.archive_site_document(p_doc uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare d public.site_documents;
begin
  select * into d from public.site_documents where id = p_doc for update;
  if d.id is null or not public.is_manager_of_site(d.organization_id, d.site_id) then raise exception 'FORBIDDEN'; end if;
  update public.site_documents set archived_at = now() where id = p_doc and archived_at is null;
  perform public.write_audit(d.organization_id, 'document.archived', 'site_documents', p_doc);
end $$;

create or replace function public.create_site_document(p_site uuid, p_org uuid, p_title text, p_kind text default 'plan',
  p_zone text default null, p_equipment text default null, p_shared boolean default true)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  if not public.org_is_verified(p_org) or not public.is_manager_of_site(p_org, p_site)
     or public.site_kind_of(p_site, p_org) is distinct from 'entreprise' then
    raise exception 'FORBIDDEN';
  end if;
  insert into public.site_documents (site_id, organization_id, title, kind, zone, equipment, shared, created_by)
  values (p_site, p_org, trim(p_title), coalesce(p_kind, 'plan'), p_zone, p_equipment, coalesce(p_shared, true), auth.uid())
  returning id into v_id;
  perform public.write_audit(p_org, 'document.created', 'site_documents', v_id);
  return v_id;
end $$;

create or replace function public.mark_document_bpe(p_version uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare v public.document_versions; d public.site_documents; v_last int; v_users uuid[]; v_owner uuid;
begin
  select * into v from public.document_versions where id = p_version for update;
  if v.id is null then raise exception 'NOT_FOUND'; end if;
  select * into d from public.site_documents where id = v.document_id;
  if not public.is_manager_of_site(d.organization_id, d.site_id) then raise exception 'FORBIDDEN'; end if;
  select max(version_no) into v_last from public.document_versions where document_id = v.document_id;
  if v.version_no <> v_last or v.status <> 'publiee' then raise exception 'INVALID_STATUS'; end if;
  update public.document_versions set status = 'bon_pour_execution', bpe_by = auth.uid(), bpe_at = now(),
    bpe_label = public.user_label(d.organization_id)
  where id = p_version;
  perform public.write_audit(d.organization_id, 'document.bpe', 'document_versions', p_version);
  v_users := public.doc_technician_ids(d.id) || public.site_manager_ids(d.organization_id, d.site_id);
  if d.shared then
    select owner_org_id into v_owner from public.sites where id = d.site_id;
    if v_owner <> d.organization_id then v_users := v_users || public.site_manager_ids(v_owner, d.site_id); end if;
  end if;
  perform public.notify(array(select distinct u from unnest(v_users) u where u <> auth.uid()), 'green',
    'Plan bon pour exécution',
    d.title || ' — version ' || coalesce(v.index_label, v.version_no::text), '#/chantier/' || d.site_id || '?t=documents');
end $$;

create or replace function public.assign_technician(p_int uuid, p_membership uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare i public.interventions;
begin
  select * into i from public.interventions where id = p_int;
  if i.id is null or not (public.is_manager_of_site(i.organization_id, i.site_id)
                          or public.has_permission(i.organization_id, 'assign_technicians')) then
    raise exception 'FORBIDDEN';
  end if;
  if not exists (select 1 from public.memberships where id = p_membership
                 and organization_id = i.organization_id and status = 'active') then
    raise exception 'INVALID_MEMBERSHIP';
  end if;
  insert into public.assignments (intervention_id, membership_id, assigned_by)
  values (p_int, p_membership, auth.uid()) on conflict do nothing;
  perform public.log_event(p_int, 'assigned', null, jsonb_build_object('membership', p_membership));
  perform public.notify(array[(select user_id from public.memberships where id = p_membership)], 'yellow',
    'Nouvelle intervention', i.title || coalesce(' — ' || to_char(i.date_planned, 'DD/MM/YYYY'), ''),
    '#/intervention/' || p_int);
end $$;

create or replace function public.unassign_technician(p_int uuid, p_membership uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare i public.interventions;
begin
  select * into i from public.interventions where id = p_int;
  if i.id is null or not (public.is_manager_of_site(i.organization_id, i.site_id)
                          or public.has_permission(i.organization_id, 'assign_technicians')) then
    raise exception 'FORBIDDEN';
  end if;
  delete from public.assignments where intervention_id = p_int and membership_id = p_membership;
  perform public.log_event(p_int, 'unassigned', null, jsonb_build_object('membership', p_membership));
end $$;

create or replace function public.create_broadcast(p_site uuid, p_org uuid, p_kind text, p_title text, p_body text,
  p_target_orgs uuid[], p_requires_ack boolean default true, p_int uuid default null, p_include_technicians boolean default false)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_users uuid[];
begin
  if not public.org_is_verified(p_org)
     or not (public.is_manager_of_site(p_org, p_site) or public.has_permission(p_org, 'broadcast'))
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
    and (m.role in ('owner','admin')
         or (m.role = 'manager' and exists (select 1 from public.site_staff st where st.site_id = p_site
               and st.membership_id = m.id and st.revoked_at is null))
         or public.site_kind_of(p_site, m.organization_id) in ('client','fournisseur')
         or (p_include_technicians and m.organization_id = p_org)
         or (p_int is not null and exists (select 1 from public.assignments a
               where a.intervention_id = p_int and a.membership_id = m.id)));
  select coalesce(array_agg(user_id), '{}') into v_users from public.broadcast_recipients where broadcast_id = v_id;
  perform public.notify(v_users, case when p_kind = 'alerte' then 'red' else 'yellow' end::public.notif_level,
    p_title, left(coalesce(p_body, ''), 140), '#/diffusion/' || v_id);
  return v_id;
end $$;

create or replace function public.create_intervention(p_org uuid, p_site uuid, p_title text, p_kind text,
  p_date_planned date default null, p_start_time time default null, p_zone text default null, p_equipment text default null,
  p_job uuid default null, p_go_required boolean default true, p_go_decider_org uuid default null,
  p_shared boolean default true, p_notes text default null, p_date_requested date default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_decider uuid;
begin
  if not public.org_is_verified(p_org) or not public.is_manager_of_site(p_org, p_site)
     or public.site_kind_of(p_site, p_org) is distinct from 'entreprise' then
    raise exception 'FORBIDDEN';
  end if;
  v_decider := coalesce(p_go_decider_org, (select owner_org_id from public.sites where id = p_site));
  if public.site_kind_of(p_site, v_decider) is distinct from 'entreprise' then
    raise exception 'INVALID_GO_DECIDER';
  end if;
  if p_job is not null and not exists (select 1 from public.jobs where id = p_job and organization_id = p_org
                                       and site_id = p_site) then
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

create or replace function public.create_job(p_org uuid, p_site uuid, p_reference text, p_title text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  if not (public.is_manager_of_site(p_org, p_site) or public.has_permission(p_org, 'manage_jobs'))
     or public.site_kind_of(p_site, p_org) is distinct from 'entreprise' then
    raise exception 'FORBIDDEN';
  end if;
  insert into public.jobs (organization_id, site_id, reference, title, created_by)
  values (p_org, p_site, p_reference, p_title, auth.uid()) returning id into v_id;
  perform public.write_audit(p_org, 'job.created', 'jobs', v_id);
  return v_id;
end $$;

create or replace function public.create_material_request(p_org uuid, p_title text, p_items jsonb, p_site uuid default null,
  p_int uuid default null, p_need_kind text default 'stock', p_urgency text default 'normale', p_date_needed date default null,
  p_delivery_mode text default null, p_blocks boolean default false, p_notes text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid; i public.interventions; v_site uuid := p_site; v_item jsonb; v_pos int := 0; v_manager boolean;
begin
  if not public.org_is_verified(p_org) or not public.is_member(p_org) then raise exception 'FORBIDDEN'; end if;
  -- une secrétaire (invitée) ne demande pas de matériel
  if public.has_role(p_org, array['guest']::public.member_role[]) then raise exception 'FORBIDDEN'; end if;
  if p_int is not null then
    select * into i from public.interventions where id = p_int;
    if i.id is null or i.organization_id <> p_org then raise exception 'INVALID_INTERVENTION'; end if;
    v_site := i.site_id;
    v_manager := public.is_manager_of_site(p_org, v_site);
    if not (v_manager or public.is_assigned(p_int)) then raise exception 'FORBIDDEN'; end if;
  elsif v_site is not null then
    if public.site_kind_of(v_site, p_org) is distinct from 'entreprise' or not public.can_see_site(v_site) then
      raise exception 'FORBIDDEN';
    end if;
    v_manager := public.is_manager_of_site(p_org, v_site);
  else
    v_manager := public.is_org_manager(p_org);
  end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'NO_ITEM';
  end if;
  insert into public.material_requests (organization_id, site_id, intervention_id, requested_by, requested_label,
    title, need_kind, urgency, date_needed, delivery_mode, blocks_intervention, notes)
  values (p_org, v_site, p_int, auth.uid(), public.user_label(p_org), trim(p_title),
    coalesce(p_need_kind, 'stock'), coalesce(p_urgency, 'normale'), p_date_needed, p_delivery_mode,
    coalesce(p_blocks, false) and p_int is not null, p_notes)
  returning id into v_id;
  for v_item in select * from jsonb_array_elements(p_items) loop
    v_pos := v_pos + 1;
    insert into public.material_request_items (request_id, position, designation, reference, quantity, unit,
      material, dimensions, finish, notes)
    values (v_id, v_pos, v_item->>'designation', nullif(v_item->>'reference', ''),
      coalesce(nullif(v_item->>'quantity', '')::numeric, 1), coalesce(nullif(v_item->>'unit', ''), 'u'),
      nullif(v_item->>'material', ''), nullif(v_item->>'dimensions', ''), nullif(v_item->>'finish', ''),
      nullif(v_item->>'notes', ''));
  end loop;
  perform public.log_material_event(v_id, 'soumise', p_notes);
  perform public.write_audit(p_org, 'material_request.created', 'material_requests', v_id);
  if not v_manager then
    perform public.notify(public.site_manager_ids(p_org, v_site),
      case when p_urgency = 'critique' then 'red' else 'yellow' end::public.notif_level,
      'Demande de matériel à valider', trim(p_title) || ' — ' || coalesce(public.user_label(p_org), ''),
      '#/materiel/' || v_id);
  end if;
  if p_int is not null then
    perform public.log_event(p_int, 'material', trim(p_title), jsonb_build_object('request', v_id));
  end if;
  return v_id;
end $$;

create or replace function public.decide_material_request(p_req uuid, p_approve boolean, p_note text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.material_requests;
begin
  select * into r from public.material_requests where id = p_req for update;
  if r.id is null or not public.is_manager_of_site(r.organization_id, r.site_id) then raise exception 'FORBIDDEN'; end if;
  if r.requested_by = auth.uid() and not public.is_org_manager(r.organization_id) then
    raise exception 'FORBIDDEN';   -- un chargé d'affaires ne valide pas sa propre demande
  end if;
  if r.status <> 'soumise' then raise exception 'INVALID_STATUS'; end if;
  if not p_approve and coalesce(trim(p_note), '') = '' then raise exception 'REASON_REQUIRED'; end if;
  update public.material_requests set status = case when p_approve then 'validee' else 'refusee' end::public.material_request_status,
    decided_by = auth.uid(), decided_at = now(), decision_note = p_note, updated_at = now()
  where id = p_req;
  perform public.log_material_event(p_req, case when p_approve then 'validee' else 'refusee' end, p_note);
  perform public.write_audit(r.organization_id, 'material_request.decided', 'material_requests', p_req,
    jsonb_build_object('approve', p_approve));
  perform public.notify(array[r.requested_by],
    case when p_approve then 'green' else 'red' end::public.notif_level,
    case when p_approve then 'Matériel validé' else 'Matériel refusé' end,
    r.title || coalesce(' — ' || p_note, ''), '#/materiel/' || p_req);
end $$;

create or replace function public.set_material_request_status(p_req uuid, p_status public.material_request_status, p_note text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.material_requests; v_mgr boolean;
begin
  select * into r from public.material_requests where id = p_req for update;
  if r.id is null then raise exception 'NOT_FOUND'; end if;
  v_mgr := public.is_manager_of_site(r.organization_id, r.site_id);
  if p_status = 'annulee' then
    if not (r.requested_by = auth.uid() or v_mgr) then raise exception 'FORBIDDEN'; end if;
    if r.status in ('recue', 'annulee', 'refusee') then raise exception 'INVALID_STATUS'; end if;
  elsif p_status = 'commandee' then
    if not v_mgr then raise exception 'FORBIDDEN'; end if;
    if r.status <> 'validee' then raise exception 'INVALID_STATUS'; end if;
  elsif p_status = 'recue' then
    if not (v_mgr or (r.intervention_id is not null and public.is_assigned(r.intervention_id))) then
      raise exception 'FORBIDDEN';
    end if;
    if r.status not in ('validee', 'commandee') then raise exception 'INVALID_STATUS'; end if;
  else
    raise exception 'INVALID_STATUS';
  end if;
  update public.material_requests set status = p_status, updated_at = now() where id = p_req;
  perform public.log_material_event(p_req, p_status::text, p_note);
  if p_status = 'recue' then
    perform public.notify(public.site_manager_ids(r.organization_id, r.site_id) || array[r.requested_by], 'green',
      'Matériel reçu', r.title
        || case when r.blocks_intervention then ' — vérifiez avant de reprendre l''intervention' else '' end,
      '#/materiel/' || p_req);
  end if;
end $$;

create or replace function public.request_go(p_int uuid, p_note text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare i public.interventions;
begin
  select * into i from public.interventions where id = p_int for update;
  if i.id is null or not (public.is_manager_of_site(i.organization_id, i.site_id) or public.is_assigned(p_int)) then
    raise exception 'FORBIDDEN';
  end if;
  if not i.go_required then raise exception 'GO_NOT_REQUIRED'; end if;
  if i.go_status in ('requested','granted') then raise exception 'GO_ALREADY_%', upper(i.go_status::text); end if;
  update public.interventions set go_status = 'requested',
    status = case when status in ('a_preparer','planifie') then 'en_attente'::public.intervention_status else status end,
    updated_at = now()
  where id = p_int;
  perform public.log_event(p_int, 'go_requested', p_note);
  perform public.notify(public.site_manager_ids(i.go_decider_org_id, i.site_id), 'yellow', 'Demande de GO',
    i.title || ' — ' || (select legal_name from public.organizations where id = i.organization_id),
    '#/intervention/' || p_int);
end $$;

create or replace function public.decide_go(p_int uuid, p_grant boolean, p_note text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare i public.interventions;
begin
  select * into i from public.interventions where id = p_int for update;
  if i.id is null or not public.can_decide_go(p_int) then raise exception 'FORBIDDEN'; end if;
  if i.go_status <> 'requested' then raise exception 'NO_PENDING_GO'; end if;
  if not p_grant and coalesce(trim(p_note), '') = '' then raise exception 'REASON_REQUIRED'; end if;
  update public.interventions set
    go_status = case when p_grant then 'granted' else 'refused' end::public.go_status,
    status = case when p_grant and status in ('a_preparer','planifie','en_attente') then 'autorise'::public.intervention_status
                  else status end,
    updated_at = now()
  where id = p_int;
  perform public.log_event(p_int, case when p_grant then 'go_granted' else 'go_refused' end, p_note);
  perform public.notify(public.site_manager_ids(i.organization_id, i.site_id) || public.assigned_user_ids(p_int),
    case when p_grant then 'green' else 'yellow' end::public.notif_level,
    case when p_grant then 'GO accordé' else 'GO refusé' end,
    i.title || coalesce(' — ' || p_note, ''), '#/intervention/' || p_int);
end $$;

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
  perform public.notify(public.site_manager_ids(p_org, p_site)
      || case when coalesce(p_shared, true) then public.site_manager_ids(v_owner, p_site) else '{}'::uuid[] end
      || case when p_int is not null and coalesce(p_shared, true)
              then public.site_manager_ids(i.go_decider_org_id, p_site) || public.site_manager_ids(i.organization_id, p_site)
              else '{}'::uuid[] end,
    v_level, 'Signalement : ' || replace(p_category, '_', ' '), left(p_description, 140), '#/chantier/' || p_site);
  return v_id;
end $$;

create or replace function public.resolve_report(p_report uuid, p_status text, p_note text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.reports;
begin
  select * into r from public.reports where id = p_report for update;
  if r.id is null or not (public.is_manager_of_site(r.organization_id, r.site_id) or public.is_site_owner_manager(r.site_id)) then
    raise exception 'FORBIDDEN';
  end if;
  if p_status not in ('pris_en_compte','leve') then raise exception 'INVALID_STATUS'; end if;
  update public.reports set status = p_status,
    resolved_by = case when p_status = 'leve' then auth.uid() else resolved_by end,
    resolved_at = case when p_status = 'leve' then now() else resolved_at end,
    resolution_note = coalesce(p_note, resolution_note)
  where id = p_report;
  perform public.notify(array[r.author], 'green',
    case when p_status = 'leve' then 'Signalement levé' else 'Signalement pris en compte' end,
    coalesce(p_note, left(r.description, 140)), '#/chantier/' || r.site_id);
end $$;

create or replace function public.set_intervention_progress(p_int uuid, p_progress integer, p_note text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare i public.interventions;
begin
  select * into i from public.interventions where id = p_int for update;
  if i.id is null or not (public.is_manager_of_site(i.organization_id, i.site_id) or public.is_assigned(p_int)) then
    raise exception 'FORBIDDEN';
  end if;
  if p_progress < 0 or p_progress > 100 then raise exception 'INVALID_PROGRESS'; end if;
  update public.interventions set progress = p_progress, updated_at = now() where id = p_int;
  perform public.log_event(p_int, 'progress', p_note, jsonb_build_object('progress', p_progress));
end $$;

create or replace function public.set_intervention_status(p_int uuid, p_status public.intervention_status, p_note text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare i public.interventions; v_manager boolean; v_assigned boolean; v_photos int;
begin
  select * into i from public.interventions where id = p_int for update;
  if i.id is null then raise exception 'NOT_FOUND'; end if;
  v_manager := public.is_manager_of_site(i.organization_id, i.site_id);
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
    perform public.notify(public.site_manager_ids(i.organization_id, i.site_id), 'red', 'Intervention bloquée',
      i.title || coalesce(' — ' || p_note, ''), '#/intervention/' || p_int);
  elsif p_status = 'a_verifier' then
    perform public.notify(public.site_manager_ids(i.organization_id, i.site_id), 'yellow', 'Intervention à vérifier',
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

create or replace function public.update_intervention(p_int uuid, p_fields jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare i public.interventions;
begin
  select * into i from public.interventions where id = p_int for update;
  if i.id is null or not public.is_manager_of_site(i.organization_id, i.site_id) then raise exception 'FORBIDDEN'; end if;
  update public.interventions set
    title          = coalesce(nullif(p_fields->>'title', ''), title),
    zone           = case when p_fields ? 'zone'           then p_fields->>'zone' else zone end,
    equipment      = case when p_fields ? 'equipment'      then p_fields->>'equipment' else equipment end,
    notes          = case when p_fields ? 'notes'          then p_fields->>'notes' else notes end,
    date_requested = case when p_fields ? 'date_requested' then nullif(p_fields->>'date_requested','')::date else date_requested end,
    date_planned   = case when p_fields ? 'date_planned'   then nullif(p_fields->>'date_planned','')::date else date_planned end,
    date_confirmed = case when p_fields ? 'date_confirmed' then nullif(p_fields->>'date_confirmed','')::date else date_confirmed end,
    date_actual    = case when p_fields ? 'date_actual'    then nullif(p_fields->>'date_actual','')::date else date_actual end,
    start_time     = case when p_fields ? 'start_time'     then nullif(p_fields->>'start_time','')::time else start_time end,
    shared         = case when p_fields ? 'shared'         then (p_fields->>'shared')::boolean else shared end,
    status         = case when status = 'a_preparer' and nullif(p_fields->>'date_planned','') is not null
                          then 'planifie'::public.intervention_status else status end,
    updated_at     = now()
  where id = p_int;
  perform public.log_event(p_int, 'updated', null, p_fields);
end $$;

-- ---------------------------------------------------------------------
-- 5. Gestion par le dirigeant : attributions, fonction, métier
-- ---------------------------------------------------------------------
create or replace function public.assign_site_staff(p_site uuid, p_membership uuid)
returns uuid language plpgsql security definer set search_path = '' as $$
declare m public.memberships; v_id uuid;
begin
  select * into m from public.memberships where id = p_membership and status = 'active';
  if m.id is null then raise exception 'INVALID_MEMBERSHIP'; end if;
  if not public.is_org_manager(m.organization_id) then raise exception 'FORBIDDEN'; end if;
  if m.user_id = auth.uid() then raise exception 'SELF_ASSIGN_FORBIDDEN'; end if;
  if m.role not in ('manager','guest') then raise exception 'ROLE_NOT_ALLOWED'; end if;
  if public.site_kind_of(p_site, m.organization_id) is distinct from 'entreprise' then raise exception 'FORBIDDEN'; end if;
  insert into public.site_staff (site_id, membership_id, organization_id, granted_by)
  values (p_site, p_membership, m.organization_id, auth.uid())
  on conflict (site_id, membership_id) where revoked_at is null do nothing
  returning id into v_id;
  if v_id is not null then
    perform public.write_audit(m.organization_id, 'site_staff.granted', 'site_staff', v_id,
      jsonb_build_object('site', p_site, 'membership', p_membership));
    perform public.notify(array[m.user_id], 'green', 'Nouveau chantier attribué',
      (select name from public.sites where id = p_site), '#/chantier/' || p_site);
  end if;
  return v_id;
end $$;

create or replace function public.remove_site_staff(p_site uuid, p_membership uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare m public.memberships; v_id uuid;
begin
  select * into m from public.memberships where id = p_membership;
  if m.id is null then raise exception 'INVALID_MEMBERSHIP'; end if;
  if not public.is_org_manager(m.organization_id) then raise exception 'FORBIDDEN'; end if;
  update public.site_staff set revoked_at = now(), revoked_by = auth.uid()
   where site_id = p_site and membership_id = p_membership and revoked_at is null
  returning id into v_id;
  if v_id is not null then
    perform public.write_audit(m.organization_id, 'site_staff.revoked', 'site_staff', v_id,
      jsonb_build_object('site', p_site, 'membership', p_membership));
  end if;
end $$;

create or replace function public.set_member_function(p_membership uuid, p_function text, p_trade text default null,
  p_job_title text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare m public.memberships;
begin
  select * into m from public.memberships where id = p_membership and status = 'active' for update;
  if m.id is null then raise exception 'INVALID_MEMBERSHIP'; end if;
  if m.user_id = auth.uid() then raise exception 'SELF_ASSIGN_FORBIDDEN'; end if;
  if not public.is_org_manager(m.organization_id) then raise exception 'FORBIDDEN'; end if;
  if p_function is not null and p_function not in ('dirigeant','charge_affaires','secretaire','technicien') then
    raise exception 'INVALID_FUNCTION';
  end if;
  update public.memberships set function_code = p_function, trade_code = p_trade,
    job_title = coalesce(nullif(trim(p_job_title), ''), job_title)
   where id = p_membership;
  perform public.write_audit(m.organization_id, 'membership.function_changed', 'memberships', p_membership,
    jsonb_build_object('from', jsonb_build_object('function', m.function_code, 'trade', m.trade_code),
                       'to', jsonb_build_object('function', p_function, 'trade', p_trade)));
end $$;

-- Invitation : nom, fonction et métier préparés avant l'activation.
-- Le lien ne contient aucune donnée confidentielle (jeton aléatoire seul).
drop function if exists public.invite_member(uuid, text, public.member_role, text);
create or replace function public.invite_member(p_org uuid, p_email text, p_role public.member_role, p_job_title text default null,
  p_first_name text default null, p_last_name text default null, p_function text default null, p_trade text default null)
returns text language plpgsql security definer set search_path = '' as $$
declare v_token text; v_id uuid;
begin
  if not public.can_grant_role(p_org, p_role) then raise exception 'FORBIDDEN'; end if;
  if p_function is not null and p_function not in ('dirigeant','charge_affaires','secretaire','technicien') then
    raise exception 'INVALID_FUNCTION';
  end if;
  v_token := replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');
  insert into public.invitations (organization_id, email, role, job_title, token_hash, invited_by,
    first_name, last_name, function_code, trade_code)
  values (p_org, lower(trim(p_email)), p_role, p_job_title,
          encode(sha256(convert_to(v_token, 'UTF8')), 'hex'), auth.uid(),
          nullif(trim(p_first_name), ''), nullif(trim(p_last_name), ''), p_function, p_trade)
  returning id into v_id;
  perform public.write_audit(p_org, 'invitation.created', 'invitations', v_id,
                             jsonb_build_object('email', lower(trim(p_email)), 'role', p_role, 'function', p_function));
  return v_token;
end $$;

create or replace function public.accept_invitation(p_token text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare i public.invitations; v_email text;
begin
  if auth.uid() is null then raise exception 'NOT_AUTHENTICATED'; end if;
  select * into i from public.invitations
   where token_hash = encode(sha256(convert_to(p_token, 'UTF8')), 'hex') for update;
  if i.id is null or i.accepted_at is not null or i.revoked_at is not null or i.expires_at < now() then
    raise exception 'INVALID_INVITATION';
  end if;
  select lower(email) into v_email from auth.users where id = auth.uid();
  if v_email is distinct from i.email then raise exception 'EMAIL_MISMATCH'; end if;
  insert into public.memberships (organization_id, user_id, role, job_title, function_code, trade_code)
  values (i.organization_id, auth.uid(), i.role, i.job_title, i.function_code, i.trade_code)
  on conflict (organization_id, user_id) do update
    set role = excluded.role, job_title = excluded.job_title,
        function_code = excluded.function_code, trade_code = excluded.trade_code,
        status = 'active', revoked_at = null, revoked_by = null;
  -- prénom / nom préparés par l'employeur, seulement si le profil est vide
  update public.profiles set
    first_name = case when coalesce(first_name, '') = '' then coalesce(i.first_name, first_name) else first_name end,
    last_name  = case when coalesce(last_name, '')  = '' then coalesce(i.last_name, last_name)  else last_name end
   where id = auth.uid();
  update public.invitations set accepted_at = now(), accepted_by = auth.uid() where id = i.id;
  perform public.write_audit(i.organization_id, 'invitation.accepted', 'invitations', i.id);
  return i.organization_id;
end $$;

-- ---------------------------------------------------------------------
-- 6. Démo : les chargés d'affaires existants gardent les chantiers
--    existants de leur entreprise (lignes ajoutées, révocables).
-- ---------------------------------------------------------------------
insert into public.site_staff (site_id, membership_id, organization_id, granted_by)
select sp.site_id, m.id, m.organization_id, null
from public.memberships m
join public.site_participants sp on sp.organization_id = m.organization_id and sp.kind = 'entreprise'
where m.role = 'manager' and m.status = 'active'
on conflict do nothing;

-- ---------------------------------------------------------------------
-- Droits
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
revoke execute on function public.site_manager_ids(uuid, uuid) from authenticated;
revoke execute on function public.assigned_user_ids(uuid) from authenticated;
revoke execute on function public.site_client_user_ids(uuid) from authenticated;
revoke execute on function public.log_material_event(uuid, text, text) from authenticated;
revoke execute on function public.doc_technician_ids(uuid) from authenticated;
revoke execute on function public.hide_notifications_on_exit() from authenticated;
revoke execute on function public.check_verification_fields(uuid, text, date, text, text, text) from authenticated;
revoke execute on function public.assert_neutral_admin(uuid) from authenticated;
