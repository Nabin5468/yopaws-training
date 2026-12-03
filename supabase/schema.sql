-- =====================================================================
-- YoPaws Training: database schema, Row Level Security and storage rules
-- Run once in the Supabase dashboard: SQL Editor > New query > paste > Run.
-- Safe to read top to bottom; each section is commented.
-- =====================================================================

-- ---------- 1. Tables -------------------------------------------------

create table public.profiles (
  id          uuid primary key references auth.users(id) on delete cascade,
  email       text not null default '',
  full_name   text not null default '',
  role        text not null default 'client' check (role in ('client','coach','admin')),
  consent_at  timestamptz,
  created_at  timestamptz not null default now()
);

create table public.dogs (
  id          uuid primary key default gen_random_uuid(),
  handler_id  uuid not null references public.profiles(id) on delete cascade,
  coach_id    uuid references public.profiles(id) on delete set null,
  name        text not null check (length(trim(name)) > 0),
  breed       text not null default '',
  age_text    text not null default '',
  stage       int  not null default 0 check (stage between 0 and 4),
  photo_path  text,
  quota_mb    int  not null default 200 check (quota_mb between 10 and 5000),
  created_at  timestamptz not null default now()
);
create index dogs_handler_idx on public.dogs(handler_id);
create index dogs_coach_idx   on public.dogs(coach_id);

create table public.goals (
  id        uuid primary key default gen_random_uuid(),
  dog_id    uuid not null references public.dogs(id) on delete cascade,
  stage     int  not null check (stage between 0 and 4),
  title     text not null,
  position  int  not null
);
create index goals_dog_idx on public.goals(dog_id);

create table public.milestones (
  id        uuid primary key default gen_random_uuid(),
  goal_id   uuid not null references public.goals(id) on delete cascade,
  dog_id    uuid not null references public.dogs(id) on delete cascade,
  title     text not null,
  position  int  not null,
  done      boolean not null default false,
  done_at   timestamptz
);
create index milestones_dog_idx on public.milestones(dog_id);

create table public.logs (
  id            uuid primary key default gen_random_uuid(),
  dog_id        uuid not null references public.dogs(id) on delete cascade,
  author_id     uuid not null references public.profiles(id) on delete cascade,
  log_date      date not null check (log_date <= current_date + 1),
  duration_min  int  not null check (duration_min between 1 and 240),
  environment   text not null check (length(trim(environment)) > 0),
  goal_id       uuid references public.goals(id) on delete set null,
  outcome       text not null check (length(trim(outcome)) >= 3),
  created_at    timestamptz not null default now()
);
create index logs_dog_idx on public.logs(dog_id, log_date desc);

create table public.log_media (
  id          uuid primary key default gen_random_uuid(),
  log_id      uuid not null references public.logs(id) on delete cascade,
  dog_id      uuid not null references public.dogs(id) on delete cascade,
  kind        text not null check (kind in ('photo','voice','video')),
  path        text not null unique,
  size_bytes  bigint not null check (size_bytes > 0),
  duration_s  numeric,
  created_at  timestamptz not null default now()
);
create index log_media_log_idx on public.log_media(log_id);
create index log_media_dog_idx on public.log_media(dog_id);

create table public.feedback (
  id          uuid primary key default gen_random_uuid(),
  log_id      uuid not null references public.logs(id) on delete cascade,
  author_id   uuid not null references public.profiles(id) on delete cascade,
  body        text not null check (length(trim(body)) > 0),
  created_at  timestamptz not null default now()
);
create index feedback_log_idx on public.feedback(log_id);

-- ---------- 2. Helper functions (used by the security rules) ---------
-- SECURITY DEFINER lets them read the tables without triggering the rules
-- recursively. They only ever answer yes/no for the signed-in user.

create function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from profiles where id = auth.uid() and role = 'admin')
$$;

create function public.is_handler_of(d uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from dogs where id = d and handler_id = auth.uid())
$$;

create function public.can_coach_dog(d uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_admin()
      or exists (select 1 from dogs where id = d and coach_id = auth.uid())
$$;

create function public.can_access_dog(d uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_admin()
      or exists (select 1 from dogs where id = d
                 and (handler_id = auth.uid() or coach_id = auth.uid()))
$$;

-- Who may see whose name/email: yourself, admins, the coach of your dog,
-- the handler of a dog you coach, and anyone who wrote feedback on your dog.
create function public.can_see_profile(p uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select p = auth.uid()
      or public.is_admin()
      or exists (select 1 from dogs d where d.handler_id = p and d.coach_id = auth.uid())
      or exists (select 1 from dogs d where d.coach_id = p and d.handler_id = auth.uid())
      or exists (select 1 from feedback f
                   join logs l on l.id = f.log_id
                   join dogs d on d.id = l.dog_id
                  where f.author_id = p
                    and (d.handler_id = auth.uid() or d.coach_id = auth.uid()))
$$;

create function public.dog_from_path(p text) returns uuid
language plpgsql immutable as $$
begin
  return (storage.foldername(p))[1]::uuid;
exception when others then
  return null;
end $$;

-- ---------- 3. Triggers ------------------------------------------------

-- 3a. Every new sign-up gets a profile (role = client).
create function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, email, full_name)
  values (new.id, coalesce(new.email, ''),
          coalesce(nullif(trim(new.raw_user_meta_data->>'full_name'), ''),
                   split_part(coalesce(new.email, ''), '@', 1)));
  return new;
end $$;
create trigger on_auth_user_created
  after insert on auth.users for each row execute function public.handle_new_user();

-- 3b. People cannot promote themselves. Only an admin (or the Supabase
-- dashboard / service role, where auth.uid() is null) can change role/email.
create function public.guard_profile_update() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is not null and not public.is_admin() then
    new.role  := old.role;
    new.email := old.email;
    new.id    := old.id;
  end if;
  return new;
end $$;
create trigger guard_profile_update before update on public.profiles
  for each row execute function public.guard_profile_update();

-- 3c. Dogs: non-admins cannot assign coaches, change quota or owner.
create function public.guard_dog_write() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is not null and not public.is_admin() then
    if tg_op = 'INSERT' then
      new.coach_id := null; new.stage := 0; new.quota_mb := 200;
    else
      new.handler_id := old.handler_id; new.coach_id := old.coach_id;
      new.quota_mb := old.quota_mb;
    end if;
  end if;
  if new.coach_id is not null and not exists
     (select 1 from profiles where id = new.coach_id and role in ('coach','admin')) then
    raise exception 'The assigned coach must have the coach or admin role';
  end if;
  return new;
end $$;
create trigger guard_dog_write before insert or update on public.dogs
  for each row execute function public.guard_dog_write();

-- 3d. Each new dog gets the five-stage training program.
create function public.create_program() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  tpl jsonb := '[
   {"s":0,"t":"Name & eye contact","m":["Responds to name","Holds eye contact 5s","Settles on mat"]},
   {"s":0,"t":"Handling & grooming","m":["Accepts paw handling","Tolerates brushing","Calm vet-style exam"]},
   {"s":1,"t":"Sit, down, stay","m":["Sit on cue","Down on cue","Stay 30s"]},
   {"s":1,"t":"Loose-lead walking","m":["Walks beside handler","Ignores distractions","Stops at kerbs"]},
   {"s":2,"t":"Calm in shops","m":["Enters quietly","Settles under table","Ignores food"]},
   {"s":2,"t":"Public transport","m":["Boards calmly","Settles on floor","Exits on cue"]},
   {"s":3,"t":"Retrieve items","m":["Picks up dropped item","Brings to hand","Retrieves on cue"]},
   {"s":3,"t":"Door & light tasks","m":["Opens door","Switches light","Closes door"]},
   {"s":4,"t":"Mock assessment","m":["Full public-access run","Task demonstration","Handler checklist"]},
   {"s":4,"t":"Certification paperwork","m":["Records complete","Vet clearance","Trainer sign-off"]}]';
  g jsonb; gid uuid; i int; k int;
begin
  for i in 0 .. jsonb_array_length(tpl) - 1 loop
    g := tpl -> i; gid := gen_random_uuid();
    insert into goals (id, dog_id, stage, title, position)
      values (gid, new.id, (g->>'s')::int, g->>'t', i);
    for k in 0 .. jsonb_array_length(g->'m') - 1 loop
      insert into milestones (goal_id, dog_id, title, position)
        values (gid, new.id, g->'m'->>k, k);
    end loop;
  end loop;
  return new;
end $$;
create trigger create_program after insert on public.dogs
  for each row execute function public.create_program();

-- 3e. Milestones: non-admins may only tick/untick.
create function public.guard_milestone_update() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is not null and not public.is_admin() then
    new.goal_id := old.goal_id; new.dog_id := old.dog_id;
    new.title := old.title;     new.position := old.position;
  end if;
  if new.done and not old.done then new.done_at := now();
  elsif not new.done then new.done_at := null;
  else new.done_at := old.done_at; end if;
  return new;
end $$;
create trigger guard_milestone_update before update on public.milestones
  for each row execute function public.guard_milestone_update();

-- 3f. Evidence limits, enforced here so they cannot be bypassed in the app:
-- 3 photos, 1 voice memo (<= 5 min), 1 video (<= 2 min and 100 MB) per log,
-- and a storage quota per dog.
create function public.guard_media_insert() returns trigger
language plpgsql security definer set search_path = public as $$
declare used bigint; quota bigint; n int;
begin
  if public.dog_from_path(new.path) is distinct from new.dog_id then
    raise exception 'File path must start with the dog id';
  end if;
  select count(*) into n from log_media where log_id = new.log_id and kind = new.kind;
  if new.kind = 'photo' then
    if n >= 3 then raise exception 'A log can have at most 3 photos'; end if;
    if new.size_bytes > 15*1048576 then raise exception 'Photo is over the 15 MB limit'; end if;
  elsif new.kind = 'voice' then
    if n >= 1 then raise exception 'A log can have only 1 voice memo'; end if;
    if new.duration_s is null or new.duration_s > 300 then raise exception 'Voice memo must be 5 minutes or less'; end if;
    if new.size_bytes > 30*1048576 then raise exception 'Voice memo is over the 30 MB limit'; end if;
  else
    if n >= 1 then raise exception 'A log can have only 1 video'; end if;
    if new.duration_s is null or new.duration_s > 120 then raise exception 'Video must be 2 minutes or less'; end if;
    if new.size_bytes > 104857600 then raise exception 'Video is over the 100 MB limit'; end if;
  end if;
  select coalesce(sum(size_bytes), 0) into used from log_media where dog_id = new.dog_id;
  select quota_mb::bigint * 1048576 into quota from dogs where id = new.dog_id;
  if used + new.size_bytes > quota then
    raise exception 'Storage quota reached for this team';
  end if;
  return new;
end $$;
create trigger guard_media_insert before insert on public.log_media
  for each row execute function public.guard_media_insert();

-- ---------- 4. Row Level Security -------------------------------------

alter table public.profiles   enable row level security;
alter table public.dogs       enable row level security;
alter table public.goals      enable row level security;
alter table public.milestones enable row level security;
alter table public.logs       enable row level security;
alter table public.log_media  enable row level security;
alter table public.feedback   enable row level security;

create policy profiles_select on public.profiles for select to authenticated
  using (public.can_see_profile(id));
create policy profiles_update on public.profiles for update to authenticated
  using (id = auth.uid() or public.is_admin())
  with check (id = auth.uid() or public.is_admin());

-- (Checks the columns directly, not through a helper, so a brand-new dog is
-- visible to the person creating it.)
create policy dogs_select on public.dogs for select to authenticated
  using (handler_id = auth.uid() or coach_id = auth.uid() or public.is_admin());
create policy dogs_insert on public.dogs for insert to authenticated
  with check (handler_id = auth.uid() or public.is_admin());
create policy dogs_update on public.dogs for update to authenticated
  using (public.can_access_dog(id)) with check (public.can_access_dog(id));
create policy dogs_delete on public.dogs for delete to authenticated
  using (public.is_admin());

create policy goals_select on public.goals for select to authenticated
  using (public.can_access_dog(dog_id));
create policy goals_admin_write on public.goals for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

create policy milestones_select on public.milestones for select to authenticated
  using (public.can_access_dog(dog_id));
create policy milestones_update on public.milestones for update to authenticated
  using (public.can_access_dog(dog_id)) with check (public.can_access_dog(dog_id));
create policy milestones_admin_write on public.milestones for insert to authenticated
  with check (public.is_admin());
create policy milestones_admin_delete on public.milestones for delete to authenticated
  using (public.is_admin());

create policy logs_select on public.logs for select to authenticated
  using (public.can_access_dog(dog_id));
create policy logs_insert on public.logs for insert to authenticated
  with check (public.is_handler_of(dog_id) and author_id = auth.uid());
create policy logs_delete on public.logs for delete to authenticated
  using (public.is_handler_of(dog_id) or public.is_admin());

create policy media_select on public.log_media for select to authenticated
  using (public.can_access_dog(dog_id));
create policy media_insert on public.log_media for insert to authenticated
  with check (public.is_handler_of(dog_id)
              and exists (select 1 from public.logs l
                           where l.id = log_id and l.dog_id = log_media.dog_id
                             and l.author_id = auth.uid()));
create policy media_delete on public.log_media for delete to authenticated
  using (public.is_handler_of(dog_id) or public.is_admin());

create policy feedback_select on public.feedback for select to authenticated
  using (exists (select 1 from public.logs l
                  where l.id = log_id and public.can_access_dog(l.dog_id)));
create policy feedback_insert on public.feedback for insert to authenticated
  with check (author_id = auth.uid()
              and exists (select 1 from public.logs l
                           where l.id = log_id and public.can_coach_dog(l.dog_id)));
create policy feedback_delete on public.feedback for delete to authenticated
  using (author_id = auth.uid() or public.is_admin());

-- Only signed-in users get any access; anonymous visitors get none.
revoke all on all tables in schema public from anon;
grant usage on schema public to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
grant execute on all functions in schema public to authenticated;

-- ---------- 5. Private file storage -----------------------------------
-- One private bucket. Files live under <dog id>/<log id>/<file>.
-- The bucket itself caps files at 100 MB and restricts file types.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('evidence', 'evidence', false, 104857600, array[
  'image/jpeg','image/png','image/webp',
  'audio/webm','audio/mp4','audio/mpeg','audio/ogg','audio/wav','audio/x-m4a','audio/aac',
  'video/mp4','video/webm','video/quicktime'])
on conflict (id) do update
  set public = false,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

create policy evidence_read on storage.objects for select to authenticated
  using (bucket_id = 'evidence' and public.can_access_dog(public.dog_from_path(name)));
create policy evidence_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'evidence' and public.is_handler_of(public.dog_from_path(name)));
create policy evidence_delete on storage.objects for delete to authenticated
  using (bucket_id = 'evidence'
         and (public.is_handler_of(public.dog_from_path(name)) or public.is_admin()));
