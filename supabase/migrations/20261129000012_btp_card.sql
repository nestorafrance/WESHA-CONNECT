-- =====================================================================
-- WESHA CONNECT — Migration 12 : carte BTP (§128, lot V1)
--
--  * l'inscription ordinaire d'un salarié ne demande AUCUNE pièce
--    d'identité, aucun numéro de sécurité sociale, aucun justificatif de
--    domicile (inchangé) ;
--  * la carte BTP n'est demandée que si l'employeur indique que le salarié
--    y est soumis (selon l'activité réelle, pas l'intitulé du poste) ;
--  * enregistrée par l'employeur (dirigeant / administrateur), consultée
--    par le salarié ; « déposée » ≠ « vérifiée » ; remplacement historisé ;
--  * espace de stockage privé, distinct ; pas visible des autres
--    entreprises, ni des chargés d'affaires, ni des collègues ;
--  * chaque ouverture du fichier par l'employeur est journalisée : le
--    fichier n'est lisible que pendant 5 minutes après une demande
--    d'ouverture enregistrée (contrôle par la base, pas par l'écran) ;
--  * un salarié parti : son ancien employeur n'y a plus accès ;
--  * la photo de la carte n'alimente jamais la photo de profil ;
--  * la carte BTP n'est ni une pièce d'identité, ni une autorisation
--    d'accès à un chantier.
-- Aucune donnée existante n'est modifiée.
-- =====================================================================

alter table public.memberships
  add column if not exists btp_card_required boolean not null default false;

create table if not exists public.btp_cards (
  id              uuid primary key default gen_random_uuid(),
  membership_id   uuid not null references public.memberships (id),
  organization_id uuid not null references public.organizations (id),
  holder_id       uuid not null references auth.users (id),
  card_number     text not null check (char_length(card_number) between 4 and 40),
  expires_on      date,
  document_path   text,
  status          text not null default 'deposee' check (status in ('deposee', 'verifiee', 'remplacee')),
  verified_by     uuid references auth.users (id),
  verified_at     timestamptz,
  verification_note text,
  added_by        uuid not null references auth.users (id),
  created_at      timestamptz not null default now(),
  replaced_at     timestamptz
);
create index if not exists btp_cards_membership on public.btp_cards (membership_id) where status <> 'remplacee';
alter table public.btp_cards enable row level security;
revoke all on public.btp_cards from anon, authenticated;
grant select on public.btp_cards to authenticated;

-- Journal des ouvertures du fichier (sert aussi d'autorisation de 5 min)
create table if not exists public.btp_card_access (
  id         bigint generated always as identity primary key,
  card_id    uuid not null references public.btp_cards (id),
  user_id    uuid not null references auth.users (id),
  opened_at  timestamptz not null default now()
);
alter table public.btp_card_access enable row level security;
revoke all on public.btp_card_access from anon, authenticated;
grant select on public.btp_card_access to authenticated;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('pro-docs', 'pro-docs', false, 5242880, array['application/pdf', 'image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;

-- Lecture des cartes : le titulaire, et le dirigeant / administrateur de
-- l'entreprise tant que le salarié en fait partie.
create or replace function public.can_see_btp_card(p_card uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.btp_cards c join public.memberships m on m.id = c.membership_id
    where c.id = p_card and (c.holder_id = auth.uid()
      or (m.status = 'active' and public.is_org_manager(c.organization_id))));
$$;

create policy btp_cards_read on public.btp_cards for select to authenticated
  using (public.can_see_btp_card(id));
create policy btp_card_access_read on public.btp_card_access for select to authenticated
  using (exists (select 1 from public.btp_cards c where c.id = card_id
                 and (c.holder_id = auth.uid() or public.is_org_manager(c.organization_id))));

-- Fichier : dépôt par l'employeur dans {entreprise}/{rattachement}/... ;
-- lecture par le titulaire, ou par l'employeur juste après une ouverture
-- journalisée.
create or replace function public.can_open_btp_file(p_name text)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.btp_cards c where c.document_path = p_name and (
    c.holder_id = auth.uid()
    or (public.can_see_btp_card(c.id) and exists (select 1 from public.btp_card_access a
          where a.card_id = c.id and a.user_id = auth.uid() and a.opened_at > now() - interval '5 minutes'))));
$$;

drop policy if exists pro_docs_insert on storage.objects;
create policy pro_docs_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'pro-docs' and exists (
    select 1 from public.memberships m where m.id::text = split_part(name, '/', 2)
      and m.organization_id::text = split_part(name, '/', 1) and m.status = 'active'
      and public.is_org_manager(m.organization_id)));
drop policy if exists pro_docs_read on storage.objects;
create policy pro_docs_read on storage.objects for select to authenticated
  using (bucket_id = 'pro-docs' and public.can_open_btp_file(name));

-- Le dirigeant indique si le salarié est soumis à la carte BTP
create or replace function public.set_btp_card_required(p_membership uuid, p_required boolean)
returns void language plpgsql security definer set search_path = '' as $$
declare m public.memberships;
begin
  select * into m from public.memberships where id = p_membership and status = 'active';
  if m.id is null then raise exception 'INVALID_MEMBERSHIP'; end if;
  if not public.is_org_manager(m.organization_id) then raise exception 'FORBIDDEN'; end if;
  update public.memberships set btp_card_required = coalesce(p_required, false) where id = p_membership;
  perform public.write_audit(m.organization_id, 'btp_card.required_changed', 'memberships', p_membership,
    jsonb_build_object('required', coalesce(p_required, false)));
end $$;

-- Enregistrement (ou remplacement) par l'employeur
create or replace function public.add_btp_card(p_membership uuid, p_number text, p_expires_on date default null,
  p_document_path text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare m public.memberships; v_id uuid;
begin
  select * into m from public.memberships where id = p_membership and status = 'active';
  if m.id is null then raise exception 'INVALID_MEMBERSHIP'; end if;
  if not public.is_org_manager(m.organization_id) then raise exception 'FORBIDDEN'; end if;
  if coalesce(char_length(trim(p_number)), 0) < 4 then raise exception 'CARD_NUMBER_REQUIRED'; end if;
  if p_document_path is not null and (split_part(p_document_path, '/', 1) <> m.organization_id::text
       or split_part(p_document_path, '/', 2) <> m.id::text
       or not exists (select 1 from storage.objects where bucket_id = 'pro-docs' and name = p_document_path)) then
    raise exception 'INVALID_DOCUMENT_PATH';
  end if;
  update public.btp_cards set status = 'remplacee', replaced_at = now()
   where membership_id = p_membership and status <> 'remplacee';
  insert into public.btp_cards (membership_id, organization_id, holder_id, card_number, expires_on, document_path, added_by)
  values (p_membership, m.organization_id, m.user_id, upper(trim(p_number)), p_expires_on, p_document_path, auth.uid())
  returning id into v_id;
  perform public.write_audit(m.organization_id, 'btp_card.added', 'btp_cards', v_id);
  perform public.notify(array[m.user_id], 'grey', 'Carte BTP enregistrée par votre employeur',
    'Vous pouvez la consulter dans votre profil.', '#/profil');
  return v_id;
end $$;

-- Vérification : contrôle de validité fait par une personne de l'entreprise
-- (pas par le titulaire lui-même)
create or replace function public.verify_btp_card(p_card uuid, p_note text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare c public.btp_cards;
begin
  select * into c from public.btp_cards where id = p_card for update;
  if c.id is null or c.status <> 'deposee' then raise exception 'INVALID_STATUS'; end if;
  if not public.is_org_manager(c.organization_id) then raise exception 'FORBIDDEN'; end if;
  if c.holder_id = auth.uid() then raise exception 'SELF_ASSIGN_FORBIDDEN'; end if;
  if c.expires_on is not null and c.expires_on < current_date then raise exception 'CARD_EXPIRED'; end if;
  update public.btp_cards set status = 'verifiee', verified_by = auth.uid(), verified_at = now(),
    verification_note = nullif(trim(p_note), '') where id = p_card;
  perform public.write_audit(c.organization_id, 'btp_card.verified', 'btp_cards', p_card);
end $$;

-- Ouverture du fichier : journalisée, ouvre une fenêtre de 5 minutes
create or replace function public.open_btp_card(p_card uuid)
returns text language plpgsql security definer set search_path = '' as $$
declare c public.btp_cards;
begin
  select * into c from public.btp_cards where id = p_card;
  if c.id is null or not public.can_see_btp_card(p_card) then raise exception 'FORBIDDEN'; end if;
  if c.document_path is null then raise exception 'FILE_NOT_FOUND'; end if;
  insert into public.btp_card_access (card_id, user_id) values (p_card, auth.uid());
  if c.holder_id <> auth.uid() then
    perform public.write_audit(c.organization_id, 'btp_card.opened', 'btp_cards', p_card);
  end if;
  return c.document_path;
end $$;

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
