-- =====================================================================================
-- NéoPix · fiche découverte client · schéma de la base (projet Supabase « neopix-fiche-client »)
-- Exporté le 13/12/2026 depuis la base en production : tables, fonctions et droits de la fiche.
-- Ordre d'installation : 01_schema_fiche.sql, 02_cles_admin.sql, 03_stockage_documents.sql.
--
-- Principe : aucune table n'est lisible ni modifiable par l'API publique (RLS active, aucun droit) ;
-- tout passe par des fonctions SECURITY DEFINER qui contrôlent soit l'identifiant de la fiche
-- (le lien envoyé au client, impossible à deviner), soit la clé d'administration de la fiche.
-- =====================================================================================

create table if not exists public.fiches (
  id         uuid primary key default gen_random_uuid(),
  label      text not null default '',
  values     jsonb not null default '{}'::jsonb,
  files      jsonb not null default '[]'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  sections   jsonb
);
alter table public.fiches enable row level security;
revoke all on public.fiches from public, anon, authenticated;

-- Champs réservés à NéoPix (section 10 et notes internes de la section 21) : jamais montrés au client
create or replace function public.is_pro_key(k text)
returns boolean language sql immutable set search_path to '' as $$
  select k like 's10\_%' or k in ('s21_3','s21_4');
$$;

create or replace function public.clean_sections(p_sections integer[])
returns jsonb language sql immutable set search_path to '' as $$
  select case when p_sections is null then null
    else coalesce((select jsonb_agg(distinct s order by s) from unnest(p_sections) s where s between 1 and 21), '[]'::jsonb) end;
$$;

create or replace function public.fiche_exists(p_id text)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from public.fiches where id::text = p_id);
$$;

-- ---------- Client (lien de la fiche) et NéoPix (clé de la fiche) ----------
create or replace function public.get_fiche(p_id uuid, p_key text default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare f public.fiches; adm boolean := public.fiche_is_admin(p_key); v jsonb;
begin
  select * into f from public.fiches where id = p_id;
  if not found then return null; end if;
  select coalesce(jsonb_object_agg(k, val), '{}'::jsonb) into v
    from jsonb_each(f.values) as t(k, val)
    where adm or not public.is_pro_key(k);
  return jsonb_build_object('values', v, 'files', f.files, 'updated_at', f.updated_at, 'sections', f.sections,
                            'label', case when adm then f.label else null end, 'admin', adm);
end $$;

create or replace function public.save_fiche(p_id uuid, p_values jsonb, p_key text default null)
returns void language plpgsql security definer set search_path to '' as $$
declare adm boolean := public.fiche_is_admin(p_key); v jsonb;
begin
  if jsonb_typeof(p_values) <> 'object' or length(p_values::text) > 100000 then
    raise exception 'invalid values';
  end if;
  select coalesce(jsonb_object_agg(k, val), '{}'::jsonb) into v
    from jsonb_each(p_values) as t(k, val)
    where k ~ '^s[0-9]{1,2}_[0-9]{1,2}(_more)?$' and (adm or not public.is_pro_key(k))
      and (jsonb_typeof(val) in ('string','array')) and length(val::text) < 20000;
  update public.fiches set values = values || v, updated_at = now() where id = p_id;
  if not found then raise exception 'unknown fiche'; end if;
end $$;

-- Déclare un document déjà déposé dans le dossier de la fiche (le fichier lui-même : voir 03_stockage_documents.sql)
create or replace function public.add_file(p_id uuid, p_name text, p_path text, p_size bigint, p_by text)
returns void language plpgsql security definer set search_path to '' as $$
begin
  if p_path not like p_id::text || '/%' or length(p_name) > 255 or length(p_path) > 400 then
    raise exception 'invalid file';
  end if;
  update public.fiches
     set files = files || jsonb_build_array(jsonb_build_object('name', p_name, 'path', p_path, 'size', p_size,
                                            'by', case when p_by = 'NéoPix' then 'NéoPix' else 'Client' end,
                                            'at', now())),
         updated_at = now()
   where id = p_id and jsonb_array_length(files) < 100;
  if not found then raise exception 'cannot add file'; end if;
end $$;

-- Retire la référence d'un document. Appelée UNIQUEMENT par la fonction serveur « fiche-documents »,
-- qui efface d'abord le fichier stocké (droit retiré à l'API publique dans 03_stockage_documents.sql).
create or replace function public.remove_file(p_id uuid, p_path text)
returns void language plpgsql security definer set search_path to '' as $$
begin
  update public.fiches
     set files = coalesce((select jsonb_agg(e) from jsonb_array_elements(files) e where e->>'path' <> p_path), '[]'::jsonb),
         updated_at = now()
   where id = p_id;
end $$;

-- ---------- Administration (clé de la fiche) ----------
create or replace function public.admin_list(p_key text)
returns jsonb language plpgsql security definer set search_path to '' as $$
begin
  if not public.fiche_is_admin(p_key) then raise exception 'forbidden'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', id, 'label', label, 'created_at', created_at,
            'updated_at', updated_at, 'sections', sections,
            'answers', (select count(*) from jsonb_each(values) t(k,v) where v <> '""'::jsonb and v <> '[]'::jsonb),
            'files', jsonb_array_length(files))
            order by updated_at desc) from public.fiches), '[]'::jsonb);
end $$;

create or replace function public.admin_create(p_key text, p_label text, p_sections integer[] default null)
returns uuid language plpgsql security definer set search_path to '' as $$
declare nid uuid;
begin
  if not public.fiche_is_admin(p_key) then raise exception 'forbidden'; end if;
  insert into public.fiches(label, sections) values (left(coalesce(p_label,''), 120), public.clean_sections(p_sections)) returning id into nid;
  return nid;
end $$;

create or replace function public.admin_set_sections(p_key text, p_id uuid, p_sections integer[])
returns void language plpgsql security definer set search_path to '' as $$
begin
  if not public.fiche_is_admin(p_key) then raise exception 'forbidden'; end if;
  update public.fiches set sections = public.clean_sections(p_sections), updated_at = now() where id = p_id;
end $$;

-- Supprime une fiche. Appelée UNIQUEMENT par la fonction serveur « fiche-documents », qui efface
-- d'abord tous les fichiers stockés de la fiche (droit retiré à l'API publique).
create or replace function public.admin_delete(p_key text, p_id uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  if not public.fiche_is_admin(p_key) then raise exception 'forbidden'; end if;
  delete from public.fiches where id = p_id;
end $$;

-- ---------- Droits ----------
revoke execute on function public.is_pro_key(text), public.clean_sections(integer[]) from public, anon, authenticated;
grant execute on function
  public.fiche_exists(text), public.get_fiche(uuid, text), public.save_fiche(uuid, jsonb, text),
  public.add_file(uuid, text, text, bigint, text),
  public.admin_list(text), public.admin_create(text, text, integer[]), public.admin_set_sections(text, uuid, integer[])
  to anon, authenticated;
