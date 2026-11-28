-- =====================================================================
-- WESHA CONNECT — Migration 3 : stockage privé des justificatifs (Kbis)
-- Chemin imposé : <organization_id>/<nom_du_fichier>
-- Dépôt : propriétaire de l'entreprise, tant qu'elle n'est pas vérifiée.
-- Lecture : propriétaire/administrateur de l'entreprise + admin WESHA.
-- Aucune suppression ni modification (preuve conservée).
-- =====================================================================

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('verification-docs', 'verification-docs', false, 10485760,
        array['application/pdf','image/jpeg','image/png','image/heic'])
on conflict (id) do nothing;

create or replace function public.storage_org_of(p_name text)
returns uuid language plpgsql immutable set search_path = '' as $$
begin
  return split_part(p_name, '/', 1)::uuid;
exception when others then
  return null;
end $$;
revoke execute on function public.storage_org_of(text) from public, anon;
grant execute on function public.storage_org_of(text) to authenticated;

create policy verification_docs_insert on storage.objects for insert to authenticated
  with check (
    bucket_id = 'verification-docs'
    and public.has_role(public.storage_org_of(name), array['owner']::public.member_role[])
    and not public.org_is_verified(public.storage_org_of(name)));

create policy verification_docs_read on storage.objects for select to authenticated
  using (
    bucket_id = 'verification-docs'
    and (public.has_role(public.storage_org_of(name), array['owner','admin']::public.member_role[])
         or public.is_platform_admin()));
