-- ============================================================================
-- E-HAILING PLATFORM — SUPABASE SCHEMA
-- Run this once in the Supabase SQL editor (Project → SQL Editor → New query)
-- ============================================================================

-- ---------- EXTENSIONS ----------
create extension if not exists "uuid-ossp";

-- ---------- PROFILES ----------
-- One row per authenticated user. Created automatically on signup via trigger.
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  role text not null check (role in ('rider','driver','admin')) default 'rider',
  full_name text,
  phone text,
  vehicle_make text,
  vehicle_model text,
  vehicle_plate text,
  is_online boolean not null default false,
  rating numeric(2,1) not null default 5.0,
  created_at timestamptz not null default now()
);

-- ---------- RIDES ----------
create table if not exists public.rides (
  id uuid primary key default uuid_generate_v4(),
  rider_id uuid not null references public.profiles(id) on delete cascade,
  driver_id uuid references public.profiles(id) on delete set null,
  status text not null check (
    status in ('requested','accepted','arrived','in_progress','completed','cancelled')
  ) default 'requested',
  pickup_lat double precision not null,
  pickup_lng double precision not null,
  pickup_address text,
  dropoff_lat double precision not null,
  dropoff_lng double precision not null,
  dropoff_address text,
  distance_km numeric(6,2),
  fare_estimate numeric(8,2),
  requested_at timestamptz not null default now(),
  accepted_at timestamptz,
  arrived_at timestamptz,
  started_at timestamptz,
  completed_at timestamptz,
  cancelled_at timestamptz,
  cancel_reason text
);

-- ---------- LIVE DRIVER LOCATIONS ----------
-- One row per driver, upserted continuously while online.
create table if not exists public.driver_locations (
  driver_id uuid primary key references public.profiles(id) on delete cascade,
  lat double precision not null,
  lng double precision not null,
  heading double precision,
  updated_at timestamptz not null default now()
);

-- ---------- RIDE STATUS LOG (dispatch ticker) ----------
create table if not exists public.ride_events (
  id bigint generated always as identity primary key,
  ride_id uuid not null references public.rides(id) on delete cascade,
  event text not null,
  meta jsonb,
  created_at timestamptz not null default now()
);

-- ============================================================================
-- HELPER FUNCTIONS
-- ============================================================================

create or replace function public.is_admin()
returns boolean
language sql security definer stable
as $$
  select exists (
    select 1 from public.profiles where id = auth.uid() and role = 'admin'
  );
$$;

-- Auto-create a profile row whenever a new auth user signs up.
create or replace function public.handle_new_user()
returns trigger
language plpgsql security definer
as $$
begin
  insert into public.profiles (id, role, full_name)
  values (
    new.id,
    coalesce(new.raw_user_meta_data->>'role', 'rider'),
    coalesce(new.raw_user_meta_data->>'full_name', split_part(new.email, '@', 1))
  );
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute procedure public.handle_new_user();

-- Log a ride_events row whenever a ride's status changes.
create or replace function public.log_ride_status_change()
returns trigger
language plpgsql security definer
as $$
begin
  if (tg_op = 'INSERT') then
    insert into public.ride_events (ride_id, event, meta)
    values (new.id, 'requested', jsonb_build_object('pickup', new.pickup_address));
  elsif (new.status is distinct from old.status) then
    insert into public.ride_events (ride_id, event, meta)
    values (new.id, new.status, jsonb_build_object('driver_id', new.driver_id));
  end if;
  return new;
end;
$$;

drop trigger if exists on_ride_status_change on public.rides;
create trigger on_ride_status_change
  after insert or update on public.rides
  for each row execute procedure public.log_ride_status_change();

-- ============================================================================
-- ROW LEVEL SECURITY
-- ============================================================================

alter table public.profiles enable row level security;
alter table public.rides enable row level security;
alter table public.driver_locations enable row level security;
alter table public.ride_events enable row level security;

-- ---------- PROFILES ----------
create policy "profiles: read own" on public.profiles
  for select using (auth.uid() = id);

create policy "profiles: admins read all" on public.profiles
  for select using (public.is_admin());

-- Riders/drivers need to see the profile of the counterpart on their active ride.
create policy "profiles: read ride counterpart" on public.profiles
  for select using (
    exists (
      select 1 from public.rides r
      where (r.rider_id = auth.uid() and r.driver_id = profiles.id)
         or (r.driver_id = auth.uid() and r.rider_id = profiles.id)
    )
  );

create policy "profiles: update own" on public.profiles
  for update using (auth.uid() = id);

create policy "profiles: admins update all" on public.profiles
  for update using (public.is_admin());

-- ---------- RIDES ----------
create policy "rides: rider reads own" on public.rides
  for select using (auth.uid() = rider_id);

create policy "rides: driver reads assigned or open" on public.rides
  for select using (
    auth.uid() = driver_id or status = 'requested'
  );

create policy "rides: admin reads all" on public.rides
  for select using (public.is_admin());

create policy "rides: rider creates own" on public.rides
  for insert with check (auth.uid() = rider_id);

create policy "rides: rider updates own (cancel)" on public.rides
  for update using (auth.uid() = rider_id);

create policy "rides: driver accepts/updates" on public.rides
  for update using (
    status = 'requested' or auth.uid() = driver_id
  );

create policy "rides: admin updates all" on public.rides
  for update using (public.is_admin());

-- ---------- DRIVER LOCATIONS ----------
create policy "locations: driver writes own" on public.driver_locations
  for insert with check (auth.uid() = driver_id);

create policy "locations: driver updates own" on public.driver_locations
  for update using (auth.uid() = driver_id);

create policy "locations: driver reads own" on public.driver_locations
  for select using (auth.uid() = driver_id);

create policy "locations: rider reads assigned driver" on public.driver_locations
  for select using (
    exists (
      select 1 from public.rides r
      where r.driver_id = driver_locations.driver_id
        and r.rider_id = auth.uid()
        and r.status in ('accepted','arrived','in_progress')
    )
  );

create policy "locations: admin reads all" on public.driver_locations
  for select using (public.is_admin());

-- ---------- RIDE EVENTS ----------
create policy "events: participants read" on public.ride_events
  for select using (
    exists (
      select 1 from public.rides r
      where r.id = ride_events.ride_id
        and (r.rider_id = auth.uid() or r.driver_id = auth.uid())
    ) or public.is_admin()
  );

-- ============================================================================
-- REALTIME
-- ============================================================================
alter publication supabase_realtime add table public.rides;
alter publication supabase_realtime add table public.driver_locations;
alter publication supabase_realtime add table public.ride_events;
alter publication supabase_realtime add table public.profiles;

-- ============================================================================
-- MAKE SOMEONE AN ADMIN (run manually after they sign up)
-- ============================================================================
-- update public.profiles set role = 'admin' where id =
--   (select id from auth.users where email = 'you@example.com');
