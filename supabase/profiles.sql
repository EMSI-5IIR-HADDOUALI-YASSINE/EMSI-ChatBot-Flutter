-- ============================================================
-- Exercice 5 : table public.profiles + RLS liée à auth.uid()
-- À exécuter UNE FOIS : Supabase Dashboard -> SQL Editor -> New query -> Run
-- ============================================================

-- 1) Table : une ligne par utilisateur (id = auth.users.id)
create table if not exists public.profiles (
  id          uuid primary key references auth.users (id) on delete cascade,
  full_name   text,
  phone       text,
  filiere     text,
  updated_at  timestamptz not null default now()
);

-- 2) Row Level Security : activée, aucun accès par défaut
alter table public.profiles enable row level security;

-- 3) Politiques : chaque utilisateur ne voit / ne modifie QUE sa ligne
drop policy if exists "profiles_select_own" on public.profiles;
create policy "profiles_select_own"
  on public.profiles for select
  to authenticated
  using ((select auth.uid()) = id);

drop policy if exists "profiles_insert_own" on public.profiles;
create policy "profiles_insert_own"
  on public.profiles for insert
  to authenticated
  with check ((select auth.uid()) = id);

drop policy if exists "profiles_update_own" on public.profiles;
create policy "profiles_update_own"
  on public.profiles for update
  to authenticated
  using ((select auth.uid()) = id)
  with check ((select auth.uid()) = id);

-- (pas de politique DELETE : la ligne disparaît avec le compte, cascade)

-- 4) Création automatique du profil à l'inscription
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, full_name)
  values (new.id, coalesce(new.raw_user_meta_data ->> 'display_name', ''))
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- 5) Profils pour les comptes DÉJÀ créés
insert into public.profiles (id, full_name)
select id, coalesce(raw_user_meta_data ->> 'display_name', '')
from auth.users
on conflict (id) do nothing;
