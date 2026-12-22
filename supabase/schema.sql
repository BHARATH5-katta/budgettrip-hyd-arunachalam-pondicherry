-- BudgetTrip shared-trip schema. Run once in the Supabase SQL Editor.
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;
create schema if not exists budgettrip_private;
revoke all on schema budgettrip_private from public, anon;
grant usage on schema budgettrip_private to authenticated;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default 'Traveler' check (char_length(trim(display_name)) between 1 and 100),
  avatar_url text check (avatar_url is null or (char_length(avatar_url) <= 2048 and avatar_url ~ '^https?://')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.trips (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 1 and 120),
  created_by uuid not null references auth.users(id),
  destinations jsonb not null default '[]'::jsonb check (jsonb_typeof(destinations) = 'array'),
  duration_days integer not null default 1 check (duration_days between 1 and 60),
  budget numeric(14,2) not null default 0 check (budget >= 0),
  selected_transport text not null default 'car' check (selected_transport in ('car','bus','train')),
  planner_data jsonb not null default '{}'::jsonb check (jsonb_typeof(planner_data) = 'object' and pg_column_size(planner_data) <= 524288),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.trip_members (
  trip_id uuid not null references public.trips(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  member_role text not null default 'member' check (member_role in ('admin','member','viewer')),
  joined_at timestamptz not null default now(),
  primary key (trip_id, user_id)
);

create table if not exists public.trip_invites (
  id uuid primary key default gen_random_uuid(),
  trip_id uuid not null references public.trips(id) on delete cascade,
  code_hash text not null unique,
  member_role text not null default 'member' check (member_role in ('member','viewer')),
  created_by uuid not null references auth.users(id),
  expires_at timestamptz not null,
  max_uses integer not null default 25 check (max_uses between 1 and 1000),
  uses integer not null default 0 check (uses >= 0),
  created_at timestamptz not null default now()
);

create table if not exists public.expenses (
  id uuid primary key default gen_random_uuid(),
  trip_id uuid not null references public.trips(id) on delete cascade,
  created_by uuid not null references auth.users(id),
  description text not null check (char_length(description) between 1 and 240),
  category text not null check (char_length(category) between 1 and 80),
  amount numeric(14,2) not null check (amount > 0),
  paid_by uuid not null references auth.users(id),
  expense_date date not null default current_date,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.expense_shares (
  id uuid primary key default gen_random_uuid(),
  trip_id uuid not null references public.trips(id) on delete cascade,
  expense_id uuid not null references public.expenses(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  amount_due numeric(14,2) not null check (amount_due >= 0),
  payment_status text not null default 'pending' check (payment_status in ('pending','paid')),
  created_at timestamptz not null default now(),
  paid_at timestamptz,
  unique (expense_id, user_id)
);

create table if not exists public.expense_payments (
  id uuid primary key default gen_random_uuid(),
  expense_id uuid not null references public.expenses(id) on delete cascade,
  trip_id uuid not null references public.trips(id) on delete cascade,
  payer_id uuid not null references auth.users(id),
  payee_id uuid not null references auth.users(id),
  amount numeric(14,2) not null check (amount > 0),
  note text not null default '',
  paid_at timestamptz not null default now()
);

create index if not exists trip_members_user_idx on public.trip_members(user_id);
create index if not exists expenses_trip_date_idx on public.expenses(trip_id, expense_date desc);
create index if not exists expense_shares_user_idx on public.expense_shares(user_id);
create index if not exists expense_shares_trip_idx on public.expense_shares(trip_id);
create index if not exists expense_payments_trip_date_idx on public.expense_payments(trip_id, paid_at desc);

create or replace function public.set_updated_at()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists profiles_set_updated_at on public.profiles;
create trigger profiles_set_updated_at before update on public.profiles
for each row execute function public.set_updated_at();
drop trigger if exists trips_set_updated_at on public.trips;
create trigger trips_set_updated_at before update on public.trips
for each row execute function public.set_updated_at();
drop trigger if exists expenses_set_updated_at on public.expenses;
create trigger expenses_set_updated_at before update on public.expenses
for each row execute function public.set_updated_at();

create or replace function public.handle_new_auth_user()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  insert into public.profiles (id, display_name, avatar_url)
  values (
    new.id,
    coalesce(nullif(left(new.raw_user_meta_data->>'full_name', 100), ''), nullif(left(new.raw_user_meta_data->>'name', 100), ''), nullif(left(split_part(new.email, '@', 1), 100), ''), 'Traveler'),
    coalesce(nullif(new.raw_user_meta_data->>'avatar_url', ''), nullif(new.raw_user_meta_data->>'picture', ''))
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created_budgettrip on auth.users;
create trigger on_auth_user_created_budgettrip after insert on auth.users
for each row execute function public.handle_new_auth_user();

insert into public.profiles (id, display_name, avatar_url)
select
  u.id,
  coalesce(nullif(left(u.raw_user_meta_data->>'full_name', 100), ''), nullif(left(u.raw_user_meta_data->>'name', 100), ''), nullif(left(split_part(u.email, '@', 1), 100), ''), 'Traveler'),
  coalesce(nullif(u.raw_user_meta_data->>'avatar_url', ''), nullif(u.raw_user_meta_data->>'picture', ''))
from auth.users u
on conflict (id) do nothing;

create or replace function budgettrip_private.is_trip_member(p_trip_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.trip_members m
    where m.trip_id = p_trip_id and m.user_id = auth.uid()
  );
$$;

create or replace function budgettrip_private.is_trip_admin(p_trip_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.trip_members m
    where m.trip_id = p_trip_id and m.user_id = auth.uid() and m.member_role = 'admin'
  );
$$;

create or replace function public.create_trip(
  p_name text,
  p_destinations jsonb,
  p_duration_days integer,
  p_budget numeric,
  p_selected_transport text,
  p_planner_data jsonb
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_trip_id uuid;
begin
  if auth.uid() is null then raise exception 'Sign in is required'; end if;
  if p_name is null or char_length(trim(p_name)) not between 1 and 120 then raise exception 'Trip name must be 1-120 characters'; end if;
  if p_destinations is null or jsonb_typeof(p_destinations) <> 'array' or jsonb_array_length(p_destinations) > 20 then raise exception 'Invalid destinations'; end if;
  if p_duration_days not between 1 and 60 then raise exception 'Trip duration must be between 1 and 60 days'; end if;
  if p_budget is null or p_budget < 0 then raise exception 'Budget cannot be negative'; end if;
  if p_selected_transport not in ('car','bus','train') then raise exception 'Invalid transportation choice'; end if;
  if p_planner_data is null or jsonb_typeof(p_planner_data) <> 'object' or pg_column_size(p_planner_data) > 524288 then raise exception 'Invalid planner data'; end if;

  insert into public.trips (name, created_by, destinations, duration_days, budget, selected_transport, planner_data)
  values (trim(p_name), auth.uid(), p_destinations, p_duration_days, p_budget, p_selected_transport, p_planner_data)
  returning id into v_trip_id;
  insert into public.trip_members (trip_id, user_id, member_role) values (v_trip_id, auth.uid(), 'admin');
  return v_trip_id;
end;
$$;

create or replace function public.create_trip_invite(
  p_trip_id uuid,
  p_member_role text default 'member',
  p_expires_hours integer default 168
)
returns table(invite_code text, expires_at timestamptz)
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_code text;
  v_expires timestamptz;
begin
  if not budgettrip_private.is_trip_admin(p_trip_id) then raise exception 'Trip admin permission required'; end if;
  if p_member_role not in ('member','viewer') then raise exception 'Invite role must be member or viewer'; end if;
  if p_expires_hours not between 1 and 720 then raise exception 'Invite expiry must be 1-720 hours'; end if;
  v_code := encode(extensions.gen_random_bytes(18), 'hex');
  v_expires := now() + make_interval(hours => p_expires_hours);
  insert into public.trip_invites (trip_id, code_hash, member_role, created_by, expires_at)
  values (p_trip_id, encode(extensions.digest(v_code, 'sha256'), 'hex'), p_member_role, auth.uid(), v_expires);
  return query select v_code, v_expires;
end;
$$;

create or replace function public.join_trip(p_invite_code text)
returns uuid
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_invite public.trip_invites%rowtype;
begin
  if auth.uid() is null then raise exception 'Sign in is required'; end if;
  if p_invite_code is null or char_length(p_invite_code) > 100 then raise exception 'Invalid or expired invitation'; end if;
  select * into v_invite
  from public.trip_invites i
  where i.code_hash = encode(extensions.digest(trim(p_invite_code), 'sha256'), 'hex')
  for update;
  if not found or v_invite.expires_at <= now() or v_invite.uses >= v_invite.max_uses then
    raise exception 'Invalid or expired invitation';
  end if;
  if exists (select 1 from public.trip_members m where m.trip_id = v_invite.trip_id and m.user_id = auth.uid()) then
    return v_invite.trip_id;
  end if;
  insert into public.trip_members (trip_id, user_id, member_role)
  values (v_invite.trip_id, auth.uid(), v_invite.member_role);
  update public.trip_invites set uses = uses + 1 where id = v_invite.id;
  return v_invite.trip_id;
end;
$$;

create or replace function public.set_trip_member_role(p_trip_id uuid, p_user_id uuid, p_member_role text)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if not budgettrip_private.is_trip_admin(p_trip_id) then raise exception 'Trip admin permission required'; end if;
  if p_member_role not in ('admin','member','viewer') then raise exception 'Invalid member role'; end if;
  perform 1 from public.trips where id = p_trip_id for update;
  if exists (
    select 1 from public.trip_members
    where trip_id = p_trip_id and user_id = p_user_id and member_role = 'admin'
  ) and p_member_role <> 'admin'
     and (select count(*) from public.trip_members where trip_id = p_trip_id and member_role = 'admin') <= 1 then
    raise exception 'A trip must keep at least one admin';
  end if;
  if p_member_role = 'viewer' and exists (
    select 1 from public.expense_shares s
    where s.trip_id = p_trip_id and s.user_id = p_user_id and s.payment_status = 'pending'
  ) then
    raise exception 'Settle this member''s outstanding shares before changing them to viewer';
  end if;
  update public.trip_members set member_role = p_member_role
  where trip_id = p_trip_id and user_id = p_user_id;
  if not found then raise exception 'Trip member not found'; end if;
end;
$$;

create or replace function public.remove_trip_member(p_trip_id uuid, p_user_id uuid)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_role text;
begin
  if not budgettrip_private.is_trip_admin(p_trip_id) then raise exception 'Trip admin permission required'; end if;
  perform 1 from public.trips where id = p_trip_id for update;
  select member_role into v_role from public.trip_members where trip_id = p_trip_id and user_id = p_user_id for update;
  if not found then raise exception 'Trip member not found'; end if;
  if v_role = 'admin' and (select count(*) from public.trip_members where trip_id = p_trip_id and member_role = 'admin') <= 1 then
    raise exception 'A trip must keep at least one admin';
  end if;
  if exists (
    select 1 from public.expense_shares s
    join public.expenses e on e.id = s.expense_id
    where s.trip_id = p_trip_id and s.payment_status = 'pending'
      and (s.user_id = p_user_id or e.paid_by = p_user_id)
  ) then
    raise exception 'Settle this member''s outstanding balances before removing them';
  end if;
  delete from public.trip_members where trip_id = p_trip_id and user_id = p_user_id;
end;
$$;

create or replace function public.delete_trip(p_trip_id uuid)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if not budgettrip_private.is_trip_admin(p_trip_id) then raise exception 'Trip admin permission required'; end if;
  delete from public.trips where id = p_trip_id;
end;
$$;

create or replace function public.create_shared_expense(
  p_trip_id uuid,
  p_description text,
  p_category text,
  p_amount numeric,
  p_expense_date date,
  p_shared_members uuid[]
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_expense_id uuid;
  v_members uuid[];
  v_count integer;
begin
  if not budgettrip_private.is_trip_member(p_trip_id) then raise exception 'Trip membership required'; end if;
  if (select member_role from public.trip_members where trip_id = p_trip_id and user_id = auth.uid()) = 'viewer' then
    raise exception 'Viewers cannot add expenses';
  end if;
  if p_description is null or char_length(trim(p_description)) not between 1 and 240 then raise exception 'Description must be 1-240 characters'; end if;
  if p_category is null or char_length(trim(p_category)) not between 1 and 80 then raise exception 'Category must be 1-80 characters'; end if;
  if p_amount is null or p_amount < 0.01 or p_amount > 1000000000 then raise exception 'Expense amount must be between 0.01 and 1,000,000,000'; end if;

  select array_agg(distinct member_id order by member_id)
  into v_members
  from unnest(coalesce(p_shared_members, '{}'::uuid[]) || array[auth.uid()]) as selected(member_id)
  where member_id is not null;
  v_count := coalesce(cardinality(v_members), 0);
  if v_count < 1 or v_count > 100 then raise exception 'Select between 1 and 100 participants'; end if;
  if (select count(*) from public.trip_members m where m.trip_id = p_trip_id and m.user_id = any(v_members)) <> v_count then
    raise exception 'All expense participants must be current trip members';
  end if;
  if exists (select 1 from public.trip_members m where m.trip_id = p_trip_id and m.user_id = any(v_members) and m.member_role = 'viewer') then
    raise exception 'Viewers cannot be included in expense splits';
  end if;

  insert into public.expenses (trip_id, created_by, description, category, amount, paid_by, expense_date)
  values (p_trip_id, auth.uid(), trim(p_description), trim(p_category), p_amount, auth.uid(), coalesce(p_expense_date, current_date))
  returning id into v_expense_id;

  with participants as (
    select member_id, row_number() over (order by member_id) as rn, count(*) over () as cnt
    from unnest(v_members) as p(member_id)
  )
  insert into public.expense_shares (trip_id, expense_id, user_id, amount_due, payment_status, paid_at)
  select p_trip_id, v_expense_id, member_id,
    case when rn < cnt then round(p_amount / cnt, 2) else p_amount - round(p_amount / cnt, 2) * (cnt - 1) end,
    case when member_id = auth.uid() then 'paid' else 'pending' end,
    case when member_id = auth.uid() then now() else null end
  from participants;
  return v_expense_id;
end;
$$;

create or replace function public.update_shared_expense(
  p_expense_id uuid,
  p_description text,
  p_category text,
  p_amount numeric,
  p_expense_date date,
  p_shared_members uuid[]
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_expense public.expenses%rowtype;
  v_members uuid[];
  v_count integer;
begin
  select * into v_expense from public.expenses where id = p_expense_id for update;
  if not found then raise exception 'Expense not found'; end if;
  if v_expense.created_by <> auth.uid() and not budgettrip_private.is_trip_admin(v_expense.trip_id) then
    raise exception 'Only the expense owner or trip admin can edit this expense';
  end if;
  if not budgettrip_private.is_trip_member(v_expense.trip_id) then raise exception 'Trip membership required'; end if;
  if (select member_role from public.trip_members where trip_id = v_expense.trip_id and user_id = auth.uid()) = 'viewer' then
    raise exception 'Viewers cannot edit expenses';
  end if;
  if exists (select 1 from public.expense_payments p where p.expense_id = p_expense_id) then
    raise exception 'An expense with recorded payments cannot be edited';
  end if;
  if p_description is null or char_length(trim(p_description)) not between 1 and 240 then raise exception 'Description must be 1-240 characters'; end if;
  if p_category is null or char_length(trim(p_category)) not between 1 and 80 then raise exception 'Invalid expense category'; end if;
  if p_amount is null or p_amount < 0.01 or p_amount > 1000000000 then raise exception 'Expense amount must be between 0.01 and 1,000,000,000'; end if;

  select array_agg(distinct member_id order by member_id)
  into v_members
  from unnest(coalesce(p_shared_members, '{}'::uuid[]) || array[v_expense.paid_by]) as selected(member_id)
  where member_id is not null;
  v_count := coalesce(cardinality(v_members), 0);
  if v_count < 1 or v_count > 100 then raise exception 'Select between 1 and 100 participants'; end if;
  if (select count(*) from public.trip_members m where m.trip_id = v_expense.trip_id and m.user_id = any(v_members)) <> v_count then
    raise exception 'All expense participants must be current trip members';
  end if;
  if exists (select 1 from public.trip_members m where m.trip_id = v_expense.trip_id and m.user_id = any(v_members) and m.member_role = 'viewer') then
    raise exception 'Viewers cannot be included in expense splits';
  end if;

  update public.expenses set description = trim(p_description), category = trim(p_category), amount = p_amount,
    expense_date = coalesce(p_expense_date, expense_date)
  where id = p_expense_id;
  delete from public.expense_shares where expense_id = p_expense_id;
  with participants as (
    select member_id, row_number() over (order by member_id) as rn, count(*) over () as cnt
    from unnest(v_members) as p(member_id)
  )
  insert into public.expense_shares (trip_id, expense_id, user_id, amount_due, payment_status, paid_at)
  select v_expense.trip_id, p_expense_id, member_id,
    case when rn < cnt then round(p_amount / cnt, 2) else p_amount - round(p_amount / cnt, 2) * (cnt - 1) end,
    case when member_id = v_expense.paid_by then 'paid' else 'pending' end,
    case when member_id = v_expense.paid_by then now() else null end
  from participants;
end;
$$;

create or replace function public.settle_expense_share(p_share_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_share public.expense_shares%rowtype;
  v_expense public.expenses%rowtype;
  v_payment_id uuid;
begin
  select * into v_share from public.expense_shares where id = p_share_id for update;
  if not found then raise exception 'Expense share not found'; end if;
  if v_share.user_id <> auth.uid() then raise exception 'You can only settle your own share'; end if;
  if v_share.payment_status = 'paid' then raise exception 'This share is already settled'; end if;
  select * into v_expense from public.expenses where id = v_share.expense_id;
  if not budgettrip_private.is_trip_member(v_expense.trip_id) then raise exception 'Trip membership required'; end if;
  if (select member_role from public.trip_members where trip_id = v_expense.trip_id and user_id = auth.uid()) = 'viewer' then
    raise exception 'Viewers cannot record payments';
  end if;
  if v_share.amount_due = 0 then
    update public.expense_shares set payment_status = 'paid', paid_at = now() where id = p_share_id;
    return null;
  end if;
  insert into public.expense_payments (expense_id, trip_id, payer_id, payee_id, amount, note)
  values (v_expense.id, v_expense.trip_id, auth.uid(), v_expense.paid_by, v_share.amount_due, 'Expense share settlement')
  returning id into v_payment_id;
  update public.expense_shares set payment_status = 'paid', paid_at = now() where id = p_share_id;
  return v_payment_id;
end;
$$;

alter table public.profiles enable row level security;
alter table public.trips enable row level security;
alter table public.trip_members enable row level security;
alter table public.trip_invites enable row level security;
alter table public.expenses enable row level security;
alter table public.expense_shares enable row level security;
alter table public.expense_payments enable row level security;

drop policy if exists "profiles visible to self and tripmates" on public.profiles;
create policy "profiles visible to self and tripmates" on public.profiles for select to authenticated
using (
  id = auth.uid() or exists (
    select 1
    from public.trip_members mine
    join public.trip_members theirs on theirs.trip_id = mine.trip_id
    where mine.user_id = auth.uid() and theirs.user_id = profiles.id
  )
);
drop policy if exists "users update own profile" on public.profiles;
create policy "users update own profile" on public.profiles for update to authenticated using (id = auth.uid()) with check (id = auth.uid());

drop policy if exists "trip members can view trips" on public.trips;
create policy "trip members can view trips" on public.trips for select to authenticated using (budgettrip_private.is_trip_member(id));
drop policy if exists "trip admins can update trips" on public.trips;
create policy "trip admins can update trips" on public.trips for update to authenticated using (budgettrip_private.is_trip_admin(id)) with check (budgettrip_private.is_trip_admin(id));

drop policy if exists "trip members can view membership" on public.trip_members;
create policy "trip members can view membership" on public.trip_members for select to authenticated using (budgettrip_private.is_trip_member(trip_id));

drop policy if exists "trip admins can view invites" on public.trip_invites;
create policy "trip admins can view invites" on public.trip_invites for select to authenticated using (budgettrip_private.is_trip_admin(trip_id));

drop policy if exists "trip members can view expenses" on public.expenses;
create policy "trip members can view expenses" on public.expenses for select to authenticated using (budgettrip_private.is_trip_member(trip_id));
drop policy if exists "owners and admins can delete expenses" on public.expenses;
create policy "owners and admins can delete expenses" on public.expenses for delete to authenticated
using (
  budgettrip_private.is_trip_member(trip_id)
  and (select member_role from public.trip_members where trip_id = expenses.trip_id and user_id = auth.uid()) <> 'viewer'
  and (
    budgettrip_private.is_trip_admin(trip_id)
    or (created_by = auth.uid() and not exists (select 1 from public.expense_payments p where p.expense_id = expenses.id))
  )
);

drop policy if exists "trip members can view shares" on public.expense_shares;
create policy "trip members can view shares" on public.expense_shares for select to authenticated
using (budgettrip_private.is_trip_member(trip_id));

drop policy if exists "trip members can view payment history" on public.expense_payments;
create policy "trip members can view payment history" on public.expense_payments for select to authenticated
using (budgettrip_private.is_trip_member(trip_id));

revoke all on public.profiles, public.trips, public.trip_members, public.trip_invites,
  public.expenses, public.expense_shares, public.expense_payments from anon;
revoke insert, delete on public.profiles from authenticated;
revoke insert, delete on public.trips from authenticated;
revoke insert, update, delete on public.trip_members, public.trip_invites, public.expense_shares, public.expense_payments from authenticated;
revoke insert, update on public.expenses from authenticated;
grant select, update on public.profiles to authenticated;
grant select, update on public.trips to authenticated;
grant select on public.trip_members, public.trip_invites, public.expenses, public.expense_shares, public.expense_payments to authenticated;
grant delete on public.expenses to authenticated;

revoke all on function public.set_updated_at() from public, anon, authenticated;
revoke all on function public.handle_new_auth_user() from public, anon, authenticated;
revoke all on function budgettrip_private.is_trip_member(uuid) from public, anon;
revoke all on function budgettrip_private.is_trip_admin(uuid) from public, anon;
grant execute on function budgettrip_private.is_trip_member(uuid), budgettrip_private.is_trip_admin(uuid) to authenticated;
revoke all on function public.create_trip(text,jsonb,integer,numeric,text,jsonb) from public, anon;
revoke all on function public.create_trip_invite(uuid,text,integer) from public, anon;
revoke all on function public.join_trip(text) from public, anon;
revoke all on function public.set_trip_member_role(uuid,uuid,text) from public, anon;
revoke all on function public.remove_trip_member(uuid,uuid) from public, anon;
revoke all on function public.delete_trip(uuid) from public, anon;
revoke all on function public.create_shared_expense(uuid,text,text,numeric,date,uuid[]) from public, anon;
revoke all on function public.update_shared_expense(uuid,text,text,numeric,date,uuid[]) from public, anon;
revoke all on function public.settle_expense_share(uuid) from public, anon;
grant execute on function public.create_trip(text,jsonb,integer,numeric,text,jsonb),
  public.create_trip_invite(uuid,text,integer), public.join_trip(text),
  public.set_trip_member_role(uuid,uuid,text), public.remove_trip_member(uuid,uuid),
  public.delete_trip(uuid), public.create_shared_expense(uuid,text,text,numeric,date,uuid[]),
  public.update_shared_expense(uuid,text,text,numeric,date,uuid[]), public.settle_expense_share(uuid)
to authenticated;

do $$
declare
  v_table text;
begin
  foreach v_table in array array['trips','trip_members','expenses','expense_shares','expense_payments'] loop
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = v_table
    ) then
      execute format('alter publication supabase_realtime add table public.%I', v_table);
    end if;
  end loop;
end;
$$;
