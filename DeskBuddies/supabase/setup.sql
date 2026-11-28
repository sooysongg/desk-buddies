-- Desk Buddies: private rooms with invites.
-- Run once in the Supabase dashboard: SQL Editor → New query → paste → Run.
-- Safe to run again.

-- Rooms, members and one-time invite codes. Clients never touch these tables
-- directly (row level security is on with no policies); they use the
-- functions below, which check who is asking.
create table if not exists public.rooms (
  id          text primary key default substr(md5(random()::text || clock_timestamp()::text), 1, 16),
  created_by  uuid not null default auth.uid(),
  created_at  timestamptz not null default now()
);

create table if not exists public.room_members (
  room_id    text not null references public.rooms(id) on delete cascade,
  user_id    uuid not null,
  joined_at  timestamptz not null default now(),
  primary key (room_id, user_id)
);

create table if not exists public.room_invites (
  code        text primary key default substr(md5(random()::text || clock_timestamp()::text), 1, 12),
  room_id     text not null references public.rooms(id) on delete cascade,
  created_by  uuid not null default auth.uid(),
  expires_at  timestamptz not null default now() + interval '14 days',
  used_by     uuid,
  used_at     timestamptz
);

alter table public.rooms        enable row level security;
alter table public.room_members enable row level security;
alter table public.room_invites enable row level security;

-- Is the signed-in user a member of this room?
create or replace function public.is_room_member(r text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from room_members where room_id = r and user_id = auth.uid());
$$;

-- Creates a room with the caller as its first member. Returns the room id.
create or replace function public.create_room()
returns text language plpgsql security definer set search_path = public as $$
declare r text;
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  insert into rooms default values returning id into r;
  insert into room_members (room_id, user_id) values (r, auth.uid());
  return r;
end $$;

-- Creates a one-time invite code for a room the caller belongs to.
create or replace function public.create_invite(r text)
returns text language plpgsql security definer set search_path = public as $$
declare c text;
begin
  if not is_room_member(r) then raise exception 'not a member of this room'; end if;
  insert into room_invites (room_id) values (r) returning code into c;
  return c;
end $$;

-- Uses an invite: adds the caller to the room and returns the room id.
-- The same person can redeem their own code again (e.g. after reopening the file).
create or replace function public.redeem_invite(c text)
returns text language plpgsql security definer set search_path = public as $$
declare r text;
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  select room_id into r from room_invites
   where code = c and used_at is null and expires_at > now()
   for update;
  if r is null then
    select room_id into r from room_invites where code = c and used_by = auth.uid();
    if r is null then raise exception 'invite is used or expired'; end if;
    return r;
  end if;
  update room_invites set used_by = auth.uid(), used_at = now() where code = c;
  insert into room_members (room_id, user_id) values (r, auth.uid()) on conflict do nothing;
  return r;
end $$;

revoke all on function public.is_room_member(text) from public, anon;
revoke all on function public.create_room()        from public, anon;
revoke all on function public.create_invite(text)  from public, anon;
revoke all on function public.redeem_invite(text)  from public, anon;
grant execute on function public.is_room_member(text) to authenticated;
grant execute on function public.create_room()        to authenticated;
grant execute on function public.create_invite(text)  to authenticated;
grant execute on function public.redeem_invite(text)  to authenticated;

-- Realtime: only members of a room may receive or send on its private channel.
drop policy if exists "desk buddies: members receive" on realtime.messages;
drop policy if exists "desk buddies: members send"    on realtime.messages;

create policy "desk buddies: members receive" on realtime.messages
  for select to authenticated
  using (public.is_room_member(realtime.topic()));

create policy "desk buddies: members send" on realtime.messages
  for insert to authenticated
  with check (public.is_room_member(realtime.topic()));
