-- =====================================================================
-- WESHA CONNECT — Migration 6 : demandes de matériel (complément §49-56)
--
-- V1 = étapes 1 et 2 de la feuille de route : le technicien exprime un
-- besoin, le chef d'entreprise le valide ou le refuse. Aucune dépense,
-- aucun prix, aucun fournisseur contacté : la structure est seulement
-- prête à devenir demande de prix, commande, ordre de fabrication ou
-- mission de livraison (colonnes nullables réservées).
--
-- Règles :
--  * Données INTERNES à l'entreprise : jamais visibles des autres
--    entreprises, des clients, des fournisseurs ni de l'admin WESHA.
--  * Le technicien ne peut pas engager de dépense : il ne peut que
--    demander. Seul un chef d'entreprise (owner / admin / manager) valide.
--  * Refus => motif obligatoire.
--  * La réception du matériel ne débloque JAMAIS automatiquement une
--    intervention (§55).
-- =====================================================================

create type public.material_request_status as enum
  ('brouillon', 'soumise', 'validee', 'refusee', 'commandee', 'recue', 'annulee');

create table public.material_requests (
  id                 uuid primary key default gen_random_uuid(),
  organization_id    uuid not null references public.organizations (id),
  site_id            uuid references public.sites (id),
  intervention_id    uuid references public.interventions (id),
  requested_by       uuid not null references auth.users (id),
  requested_label    text,
  title              text not null check (length(trim(title)) > 0),
  need_kind          text not null default 'stock' check (need_kind in ('stock', 'sur_mesure')),
  urgency            text not null default 'normale' check (urgency in ('normale', 'haute', 'critique')),
  date_needed        date,
  delivery_mode      text check (delivery_mode in ('retrait', 'livraison_chantier', 'livraison_depot', 'a_definir')),
  blocks_intervention boolean not null default false,  -- dépendance déclarée (§55)
  notes              text,
  status             public.material_request_status not null default 'soumise',
  decided_by         uuid references auth.users (id),
  decided_at         timestamptz,
  decision_note      text,
  -- Réservé aux étapes suivantes (demandes de prix, commandes) : vide en V1
  supplier_hint      text,
  external_reference text,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  constraint mr_intervention_needs_site check (intervention_id is null or site_id is not null)
);
create index on public.material_requests (organization_id, status);
create index on public.material_requests (site_id);
create index on public.material_requests (intervention_id);

create table public.material_request_items (
  id            uuid primary key default gen_random_uuid(),
  request_id    uuid not null references public.material_requests (id) on delete cascade,
  position      int not null default 1,
  designation   text not null check (length(trim(designation)) > 0),
  reference     text,
  quantity      numeric(12,3) not null default 1 check (quantity > 0),
  unit          text not null default 'u',
  material      text,
  dimensions    text,
  finish        text,
  notes         text
);
create index on public.material_request_items (request_id);

create table public.material_request_events (
  id          bigint generated always as identity primary key,
  request_id  uuid not null references public.material_requests (id) on delete cascade,
  actor       uuid references auth.users (id),
  actor_label text,
  kind        text not null,
  note        text,
  at          timestamptz not null default now()
);
create index on public.material_request_events (request_id);

-- Photos / croquis rattachés à une demande
alter table public.media add column material_request_id uuid references public.material_requests (id);

alter table public.material_requests        enable row level security;
alter table public.material_request_items   enable row level security;
alter table public.material_request_events  enable row level security;
revoke all on public.material_requests, public.material_request_items, public.material_request_events from anon, authenticated;
grant select on public.material_requests, public.material_request_items, public.material_request_events to authenticated;

create or replace function public.can_see_material_request(p_req uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.material_requests r where r.id = p_req
    and public.is_member(r.organization_id)
    and (r.requested_by = auth.uid() or public.is_manager_of(r.organization_id)));
$$;

create policy mr_read on public.material_requests for select to authenticated
  using (public.is_member(organization_id) and (requested_by = auth.uid() or public.is_manager_of(organization_id)));
create policy mri_read on public.material_request_items for select to authenticated
  using (public.can_see_material_request(request_id));
create policy mre_read on public.material_request_events for select to authenticated
  using (public.can_see_material_request(request_id));

create or replace function public.log_material_event(p_req uuid, p_kind text, p_note text)
returns void language sql security definer set search_path = '' as $$
  insert into public.material_request_events (request_id, actor, actor_label, kind, note)
  select p_req, auth.uid(), public.user_label(r.organization_id), p_kind, p_note
  from public.material_requests r where r.id = p_req;
$$;

-- Création par un technicien affecté ou un chef d'entreprise.
-- p_items : [{"designation":"Cheville M8","reference":"...","quantity":50,"unit":"u",
--             "material":"acier","dimensions":"M8x80","finish":"zingué","notes":"..."}]
create or replace function public.create_material_request(p_org uuid, p_title text, p_items jsonb,
  p_site uuid default null, p_int uuid default null, p_need_kind text default 'stock',
  p_urgency text default 'normale', p_date_needed date default null, p_delivery_mode text default null,
  p_blocks boolean default false, p_notes text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid; i public.interventions; v_site uuid := p_site; v_item jsonb; v_pos int := 0; v_manager boolean;
begin
  if not public.org_is_verified(p_org) or not public.is_member(p_org) then raise exception 'FORBIDDEN'; end if;
  v_manager := public.is_manager_of(p_org);
  if p_int is not null then
    select * into i from public.interventions where id = p_int;
    if i.id is null or i.organization_id <> p_org then raise exception 'INVALID_INTERVENTION'; end if;
    if not (v_manager or public.is_assigned(p_int)) then raise exception 'FORBIDDEN'; end if;
    v_site := i.site_id;
  elsif v_site is not null then
    if public.site_kind_of(v_site, p_org) is distinct from 'entreprise' or not public.can_see_site(v_site) then
      raise exception 'FORBIDDEN';
    end if;
  elsif not v_manager and not exists (select 1 from public.memberships where organization_id = p_org
                                      and user_id = auth.uid() and status = 'active') then
    raise exception 'FORBIDDEN';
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
    perform public.notify(public.org_manager_ids(p_org),
      case when p_urgency = 'critique' then 'red' else 'yellow' end::public.notif_level,
      'Demande de matériel à valider', trim(p_title) || ' — ' || coalesce(public.user_label(p_org), ''),
      '#/materiel/' || v_id);
  end if;
  if p_int is not null then
    perform public.log_event(p_int, 'material', trim(p_title), jsonb_build_object('request', v_id));
  end if;
  return v_id;
end $$;

-- Validation / refus par un chef d'entreprise (motif obligatoire en cas de refus)
create or replace function public.decide_material_request(p_req uuid, p_approve boolean, p_note text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.material_requests;
begin
  select * into r from public.material_requests where id = p_req for update;
  if r.id is null or not public.is_manager_of(r.organization_id) then raise exception 'FORBIDDEN'; end if;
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

-- Suivi après validation (commandée hors WESHA, reçue) ou annulation.
-- La réception NE débloque PAS l'intervention : la personne responsable
-- le fait elle-même, après vérification des autres restrictions.
create or replace function public.set_material_request_status(p_req uuid,
  p_status public.material_request_status, p_note text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.material_requests;
begin
  select * into r from public.material_requests where id = p_req for update;
  if r.id is null then raise exception 'NOT_FOUND'; end if;
  if p_status = 'annulee' then
    if not (r.requested_by = auth.uid() or public.is_manager_of(r.organization_id)) then raise exception 'FORBIDDEN'; end if;
    if r.status in ('recue', 'annulee', 'refusee') then raise exception 'INVALID_STATUS'; end if;
  elsif p_status = 'commandee' then
    if not public.is_manager_of(r.organization_id) then raise exception 'FORBIDDEN'; end if;
    if r.status <> 'validee' then raise exception 'INVALID_STATUS'; end if;
  elsif p_status = 'recue' then
    if not (public.is_manager_of(r.organization_id)
            or (r.intervention_id is not null and public.is_assigned(r.intervention_id))) then
      raise exception 'FORBIDDEN';
    end if;
    if r.status not in ('validee', 'commandee') then raise exception 'INVALID_STATUS'; end if;
  else
    raise exception 'INVALID_STATUS';
  end if;
  update public.material_requests set status = p_status, updated_at = now() where id = p_req;
  perform public.log_material_event(p_req, p_status::text, p_note);
  if p_status = 'recue' then
    perform public.notify(public.org_manager_ids(r.organization_id) || array[r.requested_by], 'green',
      'Matériel reçu', r.title
        || case when r.blocks_intervention then ' — vérifiez avant de reprendre l''intervention' else '' end,
      '#/materiel/' || p_req);
  end if;
end $$;

-- Liens photo : un média peut viser une demande de matériel de l'entreprise
create or replace function public.attach_media_to_material_request(p_media uuid, p_req uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare m public.media; r public.material_requests;
begin
  select * into m from public.media where id = p_media;
  select * into r from public.material_requests where id = p_req;
  if m.id is null or r.id is null or m.author <> auth.uid() or m.organization_id <> r.organization_id
     or not public.can_see_material_request(p_req) then
    raise exception 'FORBIDDEN';
  end if;
  update public.media set material_request_id = p_req, shared = false where id = p_media;
end $$;

-- Droits : même convention que les migrations précédentes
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
