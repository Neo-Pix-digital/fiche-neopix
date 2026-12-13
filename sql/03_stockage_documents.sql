-- =====================================================================================
-- NéoPix · fiche découverte · stockage des documents déposés (bucket « fiche-docs »)
-- Appliqué le 13/12/2026 sur le projet Supabase « neopix-fiche-client ».
--
-- Règles :
--  - bucket PRIVÉ : aucune adresse publique, aucune lecture ni liste par l'API publique ;
--  - dépôt (INSERT) seulement dans le dossier d'une fiche existante, 20 Mo maximum, formats listés ;
--  - aucune modification ni suppression par l'API publique ;
--  - lecture : lien signé valable 10 minutes, délivré par la fonction serveur « fiche-documents »
--    à qui présente le lien de la fiche, et seulement pour un document enregistré dans cette fiche ;
--  - retrait d'un document et suppression d'une fiche : par cette même fonction, qui efface aussi
--    les fichiers stockés (remove_file et admin_delete ne sont plus appelables par l'API publique).
-- =====================================================================================

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('fiche-docs', 'fiche-docs', false, 20971520, array[
  'application/pdf', 'image/png', 'image/jpeg', 'image/webp', 'image/gif', 'video/mp4', 'text/csv', 'text/plain',
  'application/msword',
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

-- Dépôt : uniquement dans le dossier « <identifiant de fiche>/ » d'une fiche qui existe
drop policy if exists "depot documents fiche" on storage.objects;
create policy "depot documents fiche" on storage.objects for insert to anon, authenticated
  with check (bucket_id = 'fiche-docs' and public.fiche_exists((storage.foldername(name))[1]));
-- Aucune politique SELECT, UPDATE ou DELETE sur « fiche-docs » : volontaire.

revoke execute on function public.remove_file(uuid, text) from public, anon, authenticated;
revoke execute on function public.admin_delete(text, uuid) from public, anon, authenticated;
grant execute on function public.remove_file(uuid, text), public.admin_delete(text, uuid) to service_role;
