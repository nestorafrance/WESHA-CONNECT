-- =====================================================================
-- WESHA CONNECT — Migration 11 : WESHA ID, photographie de profil (§127)
--
--  * photographie FACULTATIVE ; sans photo, l'application affiche les
--    initiales ;
--  * affichée seulement après un accord explicite, daté et révocable ;
--  * visibilité choisie par la personne : « moi », « mon entreprise »
--    (par défaut), « mon entreprise et les entreprises de mes chantiers » ;
--    jamais publique ; un responsable ne peut pas la contourner (aucune
--    exception pour le dirigeant ni pour l'administrateur WESHA) ;
--  * usage extérieur (badges, documents diffusés) : accord distinct,
--    refusé par défaut ;
--  * espace de stockage privé, une photo par personne dans son dossier ;
--  * les métadonnées (dont GPS) sont retirées par l'application, qui
--    réencode l'image avant envoi ; le serveur limite format et taille ;
--  * pas de reconnaissance faciale, aucune donnée biométrique ; la photo
--    n'est pas une vérification d'identité.
-- Aucune donnée existante n'est modifiée.
-- =====================================================================

alter table public.profiles
  add column if not exists photo_path              text,
  add column if not exists photo_consent_at        timestamptz,
  add column if not exists photo_visibility        text not null default 'entreprise',
  add column if not exists photo_external_consent  boolean not null default false;
alter table public.profiles drop constraint if exists profiles_photo_visibility;
alter table public.profiles add constraint profiles_photo_visibility
  check (photo_visibility in ('moi', 'entreprise', 'chantiers'));
-- Ces colonnes ne sont PAS dans les droits de modification directe :
-- seules les fonctions ci-dessous peuvent les changer.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('profile-photos', 'profile-photos', false, 2097152, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;

-- La personne (p_owner) a-t-elle au moins un chantier en commun avec moi ?
create or replace function public.shares_site_with(p_owner uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1
    from public.memberships mine
    join public.site_participants sp1 on sp1.organization_id = mine.organization_id
    join public.site_participants sp2 on sp2.site_id = sp1.site_id
    join public.memberships theirs on theirs.organization_id = sp2.organization_id
    where mine.user_id = auth.uid() and mine.status = 'active'
      and theirs.user_id = p_owner and theirs.status = 'active'
      and public.org_is_verified(mine.organization_id) and public.org_is_verified(theirs.organization_id));
$$;

-- Règle unique de visibilité de la photo d'une personne
create or replace function public.can_see_profile_photo(p_owner uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.profiles p where p.id = p_owner
    and p.photo_path is not null and p.photo_consent_at is not null
    and (p.id = auth.uid()
         or (p.photo_visibility in ('entreprise', 'chantiers') and public.shares_org_with(p.id))
         or (p.photo_visibility = 'chantiers' and public.shares_site_with(p.id))));
$$;

-- Chemins des photos visibles pour une liste de personnes (pour l'affichage)
create or replace function public.visible_profile_photos(p_users uuid[])
returns table (user_id uuid, photo_path text) language sql stable security definer set search_path = '' as $$
  select p.id, p.photo_path from public.profiles p
  where p.id = any (p_users) and public.can_see_profile_photo(p.id);
$$;

-- Dépôt : uniquement dans son propre dossier, une image
drop policy if exists profile_photos_insert on storage.objects;
create policy profile_photos_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'profile-photos' and split_part(name, '/', 1) = auth.uid()::text);
drop policy if exists profile_photos_delete on storage.objects;
create policy profile_photos_delete on storage.objects for delete to authenticated
  using (bucket_id = 'profile-photos' and split_part(name, '/', 1) = auth.uid()::text);
-- Le fichier demandé est-il la photo ACTUELLE d'une personne que j'ai le
-- droit de voir ? (fonction serveur : le lecteur n'a pas forcément le
-- droit de lire le profil lui-même)
create or replace function public.can_open_profile_photo(p_name text)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.profiles p
                 where p.photo_path = p_name and public.can_see_profile_photo(p.id));
$$;

drop policy if exists profile_photos_read on storage.objects;
create policy profile_photos_read on storage.objects for select to authenticated
  using (bucket_id = 'profile-photos' and (
    split_part(name, '/', 1) = auth.uid()::text
    or public.can_open_profile_photo(name)));

-- Mise en place / remplacement, avec accord explicite
create or replace function public.set_profile_photo(p_path text, p_consent boolean, p_visibility text default 'entreprise',
  p_external boolean default false)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'NOT_AUTHENTICATED'; end if;
  if p_consent is not true then raise exception 'CONSENT_REQUIRED'; end if;
  if p_visibility not in ('moi', 'entreprise', 'chantiers') then raise exception 'INVALID_VISIBILITY'; end if;
  if p_path is null or split_part(p_path, '/', 1) <> auth.uid()::text then raise exception 'INVALID_DOCUMENT_PATH'; end if;
  if not exists (select 1 from storage.objects where bucket_id = 'profile-photos' and name = p_path
                 and owner_id = auth.uid()::text) then
    raise exception 'FILE_NOT_FOUND';
  end if;
  update public.profiles set photo_path = p_path, photo_consent_at = now(), photo_visibility = p_visibility,
    photo_external_consent = coalesce(p_external, false), updated_at = now()
   where id = auth.uid();
end $$;

-- Changer la visibilité ou l'accord pour l'usage extérieur
create or replace function public.set_photo_privacy(p_visibility text, p_external boolean)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'NOT_AUTHENTICATED'; end if;
  if p_visibility not in ('moi', 'entreprise', 'chantiers') then raise exception 'INVALID_VISIBILITY'; end if;
  update public.profiles set photo_visibility = p_visibility, photo_external_consent = coalesce(p_external, false),
    updated_at = now() where id = auth.uid();
end $$;

-- Retrait de l'accord : la photo n'est plus visible de personne d'autre
-- immédiatement ; l'application supprime aussi le fichier.
create or replace function public.remove_profile_photo()
returns void language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'NOT_AUTHENTICATED'; end if;
  update public.profiles set photo_path = null, photo_consent_at = null, photo_external_consent = false,
    updated_at = now() where id = auth.uid();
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
