-- Schéma Supabase : location de jeux Switch entre voisins
create extension if not exists btree_gist;

create type rental_status as enum
  ('pending','approved','delivered','returned','rejected','cancelled');
create type extension_status as enum ('pending','approved','rejected');

create table profiles (
  id uuid primary key references auth.users on delete cascade,
  full_name text not null default '',
  phone text,
  role text not null default 'customer' check (role in ('customer','admin')),
  created_at timestamptz not null default now()
);

create table games (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  description text not null default '',
  cover_url text,
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create table rentals (
  id uuid primary key default gen_random_uuid(),
  game_id uuid not null references games on delete restrict,
  user_id uuid not null references profiles on delete restrict,
  status rental_status not null default 'pending',
  weeks int not null check (weeks between 1 and 8),
  start_date date not null,
  end_date date not null,
  price_cents int not null,
  address text not null,
  delivery_notes text,
  delivered_at timestamptz,
  paid_at timestamptz,
  created_at timestamptz not null default now(),
  -- Garantie absolue : un jeu ne peut pas être validé/loué deux fois sur des dates qui se chevauchent
  constraint no_double_booking exclude using gist (
    game_id with =,
    daterange(start_date, end_date, '[)') with &&
  ) where (status in ('approved','delivered'))
);

create table extensions (
  id uuid primary key default gen_random_uuid(),
  rental_id uuid not null references rentals on delete cascade,
  extra_weeks int not null check (extra_weeks between 1 and 4),
  extra_cents int not null,
  status extension_status not null default 'pending',
  created_at timestamptz not null default now()
);

-- Profil créé automatiquement à l'inscription
create function handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into profiles (id, full_name) values (new.id, coalesce(new.raw_user_meta_data->>'full_name',''));
  return new;
end $$;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function handle_new_user();

-- Prix et dates toujours calculés côté base (jamais fiables côté client)
create function compute_rental() returns trigger
language plpgsql as $$
begin
  new.end_date := new.start_date + (new.weeks * 7);
  new.price_cents := new.weeks * 200;
  return new;
end $$;
create trigger rentals_compute before insert or update of weeks, start_date on rentals
  for each row execute function compute_rental();

create function is_admin() returns boolean
language sql security definer stable set search_path = public as $$
  select exists (select 1 from profiles where id = auth.uid() and role = 'admin');
$$;

-- Empêche un client de se promouvoir admin
create function protect_role() returns trigger
language plpgsql as $$
begin
  if new.role <> old.role and not is_admin() then new.role := old.role; end if;
  return new;
end $$;
create trigger profiles_protect_role before update on profiles
  for each row execute function protect_role();

-- Sécurité : Row Level Security
alter table profiles enable row level security;
alter table games enable row level security;
alter table rentals enable row level security;
alter table extensions enable row level security;

create policy "profil: lecture/maj perso" on profiles for select using (id = auth.uid() or is_admin());
create policy "profil: maj perso" on profiles for update using (id = auth.uid() or is_admin());

create policy "jeux: lecture publique" on games for select using (true);
create policy "jeux: admin écrit" on games for all using (is_admin()) with check (is_admin());

create policy "locations: lecture perso" on rentals for select using (user_id = auth.uid() or is_admin());
create policy "locations: demande perso" on rentals for insert
  with check (user_id = auth.uid() and status = 'pending');
create policy "locations: admin gère" on rentals for update using (is_admin()) with check (is_admin());

create policy "prolong: lecture perso" on extensions for select
  using (is_admin() or exists (select 1 from rentals r where r.id = rental_id and r.user_id = auth.uid()));
create policy "prolong: demande perso" on extensions for insert
  with check (status = 'pending' and exists (select 1 from rentals r where r.id = rental_id and r.user_id = auth.uid() and r.status = 'delivered'));
create policy "prolong: admin gère" on extensions for update using (is_admin()) with check (is_admin());

-- Disponibilité publique sans exposer les données personnelles
create view game_availability with (security_invoker = false) as
  select g.id as game_id,
         not exists (select 1 from rentals r where r.game_id = g.id
           and r.status in ('approved','delivered') and r.end_date > current_date) as available,
         (select min(r.end_date) from rentals r where r.game_id = g.id
           and r.status in ('approved','delivered') and r.end_date > current_date) as back_on
  from games g;
grant select on game_availability to anon, authenticated;

-- ===== Créneaux de livraison (définis chaque semaine par l'admin) =====
create table delivery_slots (
  id uuid primary key default gen_random_uuid(),
  slot_date date not null,
  label text not null default 'Livraison',
  active boolean not null default true
);
alter table rentals add column slot_id uuid references delivery_slots on delete set null;
alter table delivery_slots enable row level security;
create policy "créneaux: lecture publique" on delivery_slots for select using (true);
create policy "créneaux: admin écrit" on delivery_slots for all using (is_admin()) with check (is_admin());

-- ===== Images des jeux (Supabase Storage) =====
insert into storage.buckets (id, name, public) values ('covers','covers',true) on conflict do nothing;
create policy "covers: lecture publique" on storage.objects for select using (bucket_id='covers');
create policy "covers: admin ajoute" on storage.objects for insert with check (bucket_id='covers' and is_admin());
create policy "covers: admin modifie" on storage.objects for update using (bucket_id='covers' and is_admin());
create policy "covers: admin supprime" on storage.objects for delete using (bucket_id='covers' and is_admin());
