-- =====================================================================
-- WESHA CONNECT — Migration 7 : documents et plans versionnés
-- (PLAN CONTROL minimal, lot 1 du plan 30 jours)
--
-- Principes :
--  * Un document (plan, CCTP, fiche technique, PV, autre) appartient à
--    l'entreprise qui le dépose, sur un chantier.
--  * Chaque dépôt crée une NOUVELLE version : rien n'est jamais remplacé
--    ni modifié en silence. Les anciennes versions restent lisibles,
--    marquées « remplacée ».
--  * « Dernière version publiée » est distinct de « bon pour exécution »
--    (BPE). Seul un chef d'entreprise de l'entreprise propriétaire
--    marque une version BPE, et seulement la dernière.
--  * Le BPE prévient de façon ciblée : techniciens affectés aux
--    interventions ouvertes du chantier dans l'entreprise propriétaire,
--    chefs d'entreprise du chantier si le document est partagé.
--  * Visibilité : entreprise propriétaire ; si partagé, les entreprises
--    et le client du chantier et les techniciens affectés. Jamais les
--    fournisseurs. Les codes d'accès restent à part.
--  * Fichiers dans un espace privé, liens temporaires, aucune
--    suppression ni modification possible depuis l'application.
-- =====================================================================

create type public.document_version_status as enum ('publiee', 'bon_pour_execution', 'remplacee');

create table public.site_documents (
  id              uuid primary key default gen_random_uuid(),
  site_id         uuid not null references public.sites (id),
  organization_id uuid not null references public.organizations (id),
  title           text not null check (length(trim(title)) > 0),
  kind            text not null default 'plan'
                  check (kind in ('plan', 'cctp', 'fiche_technique', 'note_calcul', 'pv', 'securite', 'autre')),
  zone            text,
  equipment       text,
  shared          boolean not null default true,
  created_by      uuid not null references auth.users (id),
  created_at      timestamptz not null default now(),
  archived_at     timestamptz
);
create index on public.site_documents (site_id);
create index on public.site_documents (organization_id);

create table public.document_versions (
  id            uuid primary key default gen_random_uuid(),
  document_id   uuid not null references public.site_documents (id),
  version_no    int not null,
  index_label   text,                         -- indice du plan (A, B, C…) tel que noté par l'auteur
  storage_path  text not null unique,
  file_name     text not null,
  mime_type     text,
  size_bytes    bigint,
  note          text,                         -- ce qui change par rapport à la version précédente
  status        public.document_version_status not null default 'publiee',
  uploaded_by   uuid not null references auth.users (id),
  uploaded_label text,
  uploaded_at   timestamptz not null default now(),
  bpe_by        uuid references auth.users (id),
  bpe_label     text,
  bpe_at        timestamptz,
  unique (document_id, version_no)
);
create index on public.document_versions (document_id);

alter table public.site_documents    enable row level security;
alter table public.document_versions enable row level security;
revoke all on public.site_documents, public.document_versions from anon, authenticated;
grant select on public.site_documents, public.document_versions to authenticated;

-- Qui peut voir un document
create or replace function public.can_see_document(p_doc uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.site_documents d where d.id = p_doc and (
       (public.is_member(d.organization_id) and (public.is_manager_of(d.organization_id)
          or exists (select 1 from public.assignments a
                     join public.interventions i on i.id = a.intervention_id
                     join public.memberships m on m.id = a.membership_id
                     where i.site_id = d.site_id and m.user_id = auth.uid() and m.status = 'active'
                       and m.organization_id = d.organization_id)))
    or (d.shared and (public.can_manage_site(d.site_id) or public.is_site_client(d.site_id)
          or exists (select 1 from public.assignments a
                     join public.interventions i on i.id = a.intervention_id
                     join public.memberships m on m.id = a.membership_id
                     where i.site_id = d.site_id and m.user_id = auth.uid() and m.status = 'active')))));
$$;

create policy docs_read on public.site_documents for select to authenticated
  using (public.can_see_document(id));
create policy doc_versions_read on public.document_versions for select to authenticated
  using (public.can_see_document(document_id));

-- Stockage privé : <site_id>/<document_id>/<fichier>
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('site-docs', 'site-docs', false, 26214400,
        array['application/pdf', 'image/jpeg', 'image/png', 'image/webp', 'image/heic',
              'application/acad', 'image/vnd.dwg', 'image/vnd.dxf', 'application/dxf', 'application/octet-stream'])
on conflict (id) do nothing;

create or replace function public.storage_doc_of(p_name text)
returns uuid language plpgsql immutable set search_path = '' as $$
begin
  return split_part(p_name, '/', 2)::uuid;
exception when others then
  return null;
end $$;

-- Dépôt : chef d'entreprise propriétaire du document, dans le bon dossier
create policy site_docs_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'site-docs' and exists (
    select 1 from public.site_documents d
    where d.id = public.storage_doc_of(name)
      and d.site_id = public.storage_org_of(name)
      and public.is_manager_of(d.organization_id)));

create policy site_docs_read on storage.objects for select to authenticated
  using (bucket_id = 'site-docs' and exists (
    select 1 from public.document_versions v where v.storage_path = objects.name
      and public.can_see_document(v.document_id)));

create or replace function public.doc_technician_ids(p_doc uuid)
returns uuid[] language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(distinct m.user_id), '{}')
  from public.site_documents d
  join public.interventions i on i.site_id = d.site_id and i.organization_id = d.organization_id
       and i.status not in ('termine', 'receptionne')
  join public.assignments a on a.intervention_id = i.id
  join public.memberships m on m.id = a.membership_id and m.status = 'active'
  where d.id = p_doc;
$$;

-- Créer un document (fiche) — le fichier est ajouté ensuite comme version 1
create or replace function public.create_site_document(p_site uuid, p_org uuid, p_title text,
  p_kind text default 'plan', p_zone text default null, p_equipment text default null, p_shared boolean default true)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  if not public.org_is_verified(p_org) or not public.is_manager_of(p_org)
     or public.site_kind_of(p_site, p_org) is distinct from 'entreprise' then
    raise exception 'FORBIDDEN';
  end if;
  insert into public.site_documents (site_id, organization_id, title, kind, zone, equipment, shared, created_by)
  values (p_site, p_org, trim(p_title), coalesce(p_kind, 'plan'), p_zone, p_equipment, coalesce(p_shared, true), auth.uid())
  returning id into v_id;
  perform public.write_audit(p_org, 'document.created', 'site_documents', v_id);
  return v_id;
end $$;

-- Ajouter une version : le fichier doit déjà être déposé par l'utilisateur.
-- La version précédente devient « remplacée » (toujours lisible).
create or replace function public.add_document_version(p_doc uuid, p_path text, p_file_name text,
  p_index text default null, p_note text default null, p_mime text default null, p_size bigint default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare d public.site_documents; v_no int; v_id uuid; v_prev_bpe boolean;
begin
  select * into d from public.site_documents where id = p_doc for update;
  if d.id is null or not public.is_manager_of(d.organization_id) then raise exception 'FORBIDDEN'; end if;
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
  -- Une nouvelle version retire le « bon pour exécution » : on prévient ceux qui l'utilisaient
  if v_prev_bpe then
    perform public.notify(public.doc_technician_ids(p_doc) || public.org_manager_ids(d.organization_id), 'yellow',
      'Plan modifié : attendre le bon pour exécution',
      d.title || ' — nouvelle version ' || coalesce(nullif(trim(p_index), ''), v_no::text) || ' publiée',
      '#/chantier/' || d.site_id || '?t=documents');
  end if;
  return v_id;
end $$;

-- Marquer « bon pour exécution » : seulement la dernière version
create or replace function public.mark_document_bpe(p_version uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare v public.document_versions; d public.site_documents; v_last int; v_users uuid[];
begin
  select * into v from public.document_versions where id = p_version for update;
  if v.id is null then raise exception 'NOT_FOUND'; end if;
  select * into d from public.site_documents where id = v.document_id;
  if not public.is_manager_of(d.organization_id) then raise exception 'FORBIDDEN'; end if;
  select max(version_no) into v_last from public.document_versions where document_id = v.document_id;
  if v.version_no <> v_last or v.status <> 'publiee' then raise exception 'INVALID_STATUS'; end if;
  update public.document_versions set status = 'bon_pour_execution', bpe_by = auth.uid(), bpe_at = now(),
    bpe_label = public.user_label(d.organization_id)
  where id = p_version;
  perform public.write_audit(d.organization_id, 'document.bpe', 'document_versions', p_version);
  v_users := public.doc_technician_ids(d.id);
  if d.shared then
    v_users := v_users || coalesce((select array_agg(distinct m.user_id) from public.site_participants sp
      join public.memberships m on m.organization_id = sp.organization_id
      where sp.site_id = d.site_id and sp.kind = 'entreprise' and m.status = 'active'
        and m.role in ('owner', 'admin', 'manager') and m.user_id <> auth.uid()), '{}');
  end if;
  perform public.notify(v_users, 'green', 'Plan bon pour exécution',
    d.title || ' — version ' || coalesce(v.index_label, v.version_no::text), '#/chantier/' || d.site_id || '?t=documents');
end $$;

create or replace function public.archive_site_document(p_doc uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare d public.site_documents;
begin
  select * into d from public.site_documents where id = p_doc for update;
  if d.id is null or not public.is_manager_of(d.organization_id) then raise exception 'FORBIDDEN'; end if;
  update public.site_documents set archived_at = now() where id = p_doc and archived_at is null;
  perform public.write_audit(d.organization_id, 'document.archived', 'site_documents', p_doc);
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
revoke execute on function public.doc_technician_ids(uuid) from authenticated;
