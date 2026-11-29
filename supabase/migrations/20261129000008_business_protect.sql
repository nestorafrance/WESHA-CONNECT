-- =====================================================================
-- WESHA CONNECT — Migration 8 : WESHA BUSINESS PROTECT (§118)
--
-- Constat de l'audit (29/11/2026) : sur un chantier partagé, une
-- intervention, une réserve, une photo ou un plan marqués « partagés »
-- étaient lisibles par TOUTES les entreprises du chantier, y compris
-- une entreprise concurrente. Ce n'est pas une fuite hors chantier, mais
-- c'est contraire au principe de refus par défaut.
--
-- Nouvelle règle « collaboration contractuelle » :
-- un élément partagé d'une entreprise n'est lisible que par
--   * l'entreprise elle-même (inchangé),
--   * le donneur d'ordre du chantier (entreprise propriétaire),
--   * l'entreprise qui décide du GO de cette intervention,
--   * le client du chantier,
--   * les techniciens affectés à l'intervention concernée.
-- Les autres entreprises du chantier (y compris concurrentes) ne voient
-- plus ces éléments. L'espace commun du chantier se limite à la fiche
-- chantier (accès, sécurité, base vie), la liste des participants et les
-- messages « tout le chantier ».
-- Rien n'est supprimé : seules les règles de lecture changent.
-- =====================================================================

-- Interventions : retrait de « toutes les entreprises du chantier »
create or replace function public.can_see_intervention(p_int uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.interventions i where i.id = p_int and (
    (public.is_manager_of(i.organization_id) and public.can_see_site(i.site_id))
    or public.is_assigned(i.id)
    or (i.shared and public.is_site_owner_manager(i.site_id))
    or (i.shared and public.is_manager_of(i.go_decider_org_id) and public.org_is_verified(i.go_decider_org_id))
    or (i.shared and public.is_site_client(i.site_id))
    or public.is_platform_admin()));
$$;

-- Réserves / signalements partagés : donneur d'ordre et client, plus les
-- personnes qui voient l'intervention visée (inchangé)
drop policy reports_read on public.reports;
create policy reports_read on public.reports for select to authenticated
  using (author = auth.uid()
         or (public.is_manager_of(organization_id) and public.can_see_site(site_id))
         or (shared and public.is_site_owner_manager(site_id))
         or (shared and public.is_site_client(site_id))
         or (intervention_id is not null and public.can_see_intervention(intervention_id))
         or public.is_platform_admin());

-- Photos partagées : même règle
drop policy media_read on public.media;
create policy media_read on public.media for select to authenticated
  using (author = auth.uid()
         or (public.is_manager_of(organization_id) and public.can_see_site(site_id))
         or (shared and public.is_site_owner_manager(site_id))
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
                    or (m.shared and public.is_site_owner_manager(m.site_id))
                    or (m.shared and public.is_site_client(m.site_id))
                    or (m.intervention_id is not null and public.can_see_intervention(m.intervention_id))
                    or public.is_platform_admin()))));

-- Plans et documents partagés : donneur d'ordre et client uniquement
-- (plus, côté entreprise propriétaire, ses chefs et ses techniciens affectés)
create or replace function public.can_see_document(p_doc uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.site_documents d where d.id = p_doc and (
       (public.is_member(d.organization_id) and (public.is_manager_of(d.organization_id)
          or exists (select 1 from public.assignments a
                     join public.interventions i on i.id = a.intervention_id
                     join public.memberships m on m.id = a.membership_id
                     where i.site_id = d.site_id and m.user_id = auth.uid() and m.status = 'active'
                       and m.organization_id = d.organization_id)))
    or (d.shared and (public.is_site_owner_manager(d.site_id) or public.is_site_client(d.site_id)
          -- techniciens du donneur d'ordre affectés sur ce chantier
          or exists (select 1 from public.assignments a
                     join public.interventions i on i.id = a.intervention_id
                     join public.memberships m on m.id = a.membership_id
                     join public.sites s on s.id = d.site_id
                     where i.site_id = d.site_id and m.user_id = auth.uid() and m.status = 'active'
                       and m.organization_id = s.owner_org_id)))));
$$;

-- Validation d'un plan partagé : seul le donneur d'ordre est prévenu
-- (plus les chefs de l'entreprise propriétaire et ses techniciens affectés)
create or replace function public.mark_document_bpe(p_version uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare v public.document_versions; d public.site_documents; v_last int; v_users uuid[]; v_owner uuid;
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
  v_users := public.doc_technician_ids(d.id) || public.org_manager_ids(d.organization_id);
  if d.shared then
    select owner_org_id into v_owner from public.sites where id = d.site_id;
    if v_owner <> d.organization_id then v_users := v_users || public.org_manager_ids(v_owner); end if;
  end if;
  perform public.notify(array(select distinct u from unnest(v_users) u where u <> auth.uid()), 'green',
    'Plan bon pour exécution',
    d.title || ' — version ' || coalesce(v.index_label, v.version_no::text), '#/chantier/' || d.site_id || '?t=documents');
end $$;

-- Un signalement partagé ne prévient plus que le donneur d'ordre et les
-- entreprises concernées par l'intervention (inchangé : create_report
-- vise déjà le donneur d'ordre, le décideur du GO et l'entreprise de
-- l'intervention).

-- Droits : même convention que les migrations précédentes
-- ---------------------------------------------------------------------
-- Révocation (troisième constat) : un technicien retiré d'une entreprise
-- gardait la lecture des diffusions reçues et de ses notifications passées,
-- qui citent les affaires de l'entreprise. Rien n'est supprimé : les
-- notifications sont masquées (hidden_at) et restent tracées en base.
-- ---------------------------------------------------------------------
alter table public.notifications add column if not exists hidden_at timestamptz;

drop policy if exists notifications_read on public.notifications;
create policy notifications_read on public.notifications for select to authenticated
  using (user_id = auth.uid() and hidden_at is null);

create or replace function public.hide_notifications_on_exit()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if old.status = 'active' and new.status <> 'active' then
    update public.notifications set hidden_at = now()
     where user_id = new.user_id and hidden_at is null;
  end if;
  return new;
end $$;
drop trigger if exists memberships_hide_notifications on public.memberships;
create trigger memberships_hide_notifications after update of status on public.memberships
  for each row execute function public.hide_notifications_on_exit();

drop policy if exists broadcasts_read on public.broadcasts;
create policy broadcasts_read on public.broadcasts for select to authenticated
  using (public.is_manager_of(organization_id)
         or (public.is_broadcast_recipient(id) and public.can_see_site(site_id)));

-- ---------------------------------------------------------------------
-- Journal d'intervention : second constat de l'audit. Le journal recopie
-- des informations internes (intitulé d'une demande de matériel, champs
-- modifiés, notes d'avancement). Il était lisible par toute personne qui
-- voit l'intervention, donc par le client et le donneur d'ordre.
-- Désormais : journal complet pour l'entreprise qui réalise l'intervention
-- (et l'administrateur) ; les tiers ne voient que les changements de statut.
-- ---------------------------------------------------------------------
drop policy if exists events_read on public.intervention_events;
create policy events_read on public.intervention_events for select to authenticated
  using (
    public.can_see_intervention(intervention_id)
    and (
      public.is_platform_admin()
      or exists (select 1 from public.interventions i
                 where i.id = intervention_id and public.is_member(i.organization_id))
      or kind = 'status'
    )
  );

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
