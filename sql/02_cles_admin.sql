-- =====================================================================================
-- NéoPix · clés d'administration séparées (fiche découverte / animateur de l'atelier)
-- Appliqué le 13/12/2026 sur le projet Supabase « neopix-fiche-client » (base partagée
-- par la fiche découverte et l'atelier IA).
--
-- Avant : une seule clé, stockée EN CLAIR dans public.config, vérifiée par public.is_admin()
--         et utilisée par les deux applications.
-- Après : une clé par application, jamais stockée en clair (empreinte SHA-256 salée) ;
--         chaque fonction vérifie la clé de SON application ; is_admin() et public.config
--         sont supprimés.
--
-- Aucune clé ni empreinte réelle dans ce fichier : elles se définissent à part (voir en bas).
-- =====================================================================================

create table if not exists public.cles_admin (
  app         text primary key check (app in ('fiche', 'atelier')),
  sel         text not null,
  empreinte   text not null,
  modifiee_le timestamptz not null default now()
);
alter table public.cles_admin enable row level security;
revoke all on public.cles_admin from public, anon, authenticated;

-- Vérification d'une clé (comparaison d'empreintes ; une clé courte ou vide est refusée d'emblée)
create or replace function public.cle_admin_valide(p_app text, p_cle text)
returns boolean language sql stable security definer set search_path to '' as $$
  select p_cle is not null and length(p_cle) between 20 and 200 and exists (
    select 1 from public.cles_admin c
     where c.app = p_app
       and c.empreinte = encode(extensions.digest(c.sel || p_cle, 'sha256'), 'hex'));
$$;

create or replace function public.fiche_is_admin(p_key text)
returns boolean language sql stable security definer set search_path to '' as $$
  select public.cle_admin_valide('fiche', p_key);
$$;

create or replace function public.atelier_is_admin(p_key text)
returns boolean language sql stable security definer set search_path to '' as $$
  select public.cle_admin_valide('atelier', p_key);
$$;

-- Changer une clé depuis l'éditeur SQL de Supabase (seul le propriétaire de la base peut l'appeler) :
--   select public.definir_cle_admin('fiche', 'NOUVELLE-CLE-LONGUE-ET-ALEATOIRE');
create or replace function public.definir_cle_admin(p_app text, p_cle text)
returns void language plpgsql security definer set search_path to '' as $$
declare v_sel text := encode(extensions.gen_random_bytes(16), 'hex');
begin
  if p_app not in ('fiche', 'atelier') then raise exception 'application inconnue'; end if;
  if p_cle is null or length(p_cle) < 20 then raise exception 'clé trop courte (20 caractères minimum)'; end if;
  insert into public.cles_admin(app, sel, empreinte, modifiee_le)
  values (p_app, v_sel, encode(extensions.digest(v_sel || p_cle, 'sha256'), 'hex'), now())
  on conflict (app) do update set sel = excluded.sel, empreinte = excluded.empreinte, modifiee_le = now();
end $$;

revoke execute on function public.cle_admin_valide(text, text), public.fiche_is_admin(text),
  public.atelier_is_admin(text), public.definir_cle_admin(text, text) from public, anon, authenticated;
-- La fonction serveur « fiche-documents » vérifie la clé de la fiche avant de supprimer une fiche
grant execute on function public.fiche_is_admin(text) to service_role;

-- Chaque fonction appelle désormais la clé de SON application
do $$
declare f record;
begin
  for f in
    select p.oid, p.proname from pg_proc p
     where p.pronamespace = 'public'::regnamespace and p.prokind = 'f' and p.proname <> 'is_admin'
       and (case when p.prokind = 'f' then pg_get_functiondef(p.oid) else '' end) like '%public.is_admin(%'
  loop
    execute replace(pg_get_functiondef(f.oid), 'public.is_admin(',
      case when f.proname like 'atelier%' then 'public.atelier_is_admin(' else 'public.fiche_is_admin(' end);
  end loop;
  if exists (select 1 from pg_proc p
              where p.pronamespace = 'public'::regnamespace and p.prokind = 'f' and p.proname <> 'is_admin'
                and (case when p.prokind = 'f' then pg_get_functiondef(p.oid) else '' end) ~ '(^|[^_a-z])is_admin\(') then
    raise exception 'une fonction appelle encore is_admin()';
  end if;
end $$;

-- L'ancienne clé partagée (stockée en clair) disparaît
drop function if exists public.is_admin(text);
drop table if exists public.config;

-- Définition des clés (à faire une fois, hors de ce fichier) :
--   select public.definir_cle_admin('fiche',   '<clé de la fiche>');
--   select public.definir_cle_admin('atelier', '<clé de l''animateur>');
