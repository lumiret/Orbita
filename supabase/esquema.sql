-- ÓRBITA · Lumiret — esquema de la base de datos compartida (Supabase)
-- Reglas: cada persona entra con su cuenta de Google; solo entran los correos autorizados.
-- Lo de equipo lo ven todos; lo individual solo su dueño. Solo el administrador borra.

create table if not exists public.allowed (
  email text primary key,
  role text not null default 'member' check (role in ('admin','member')),
  added_at timestamptz not null default now()
);

create table if not exists public.members (
  user_id uuid primary key references auth.users on delete cascade,
  email text not null unique,
  name text,
  photo text,
  color text not null default '#99d3f0',
  role text not null default 'member' check (role in ('admin','member')),
  now jsonb,          -- estado público "en ello" (sin detalles de lo privado)
  busy jsonb,         -- huecos ocupados personales que quiso mostrar al equipo
  created_at timestamptz not null default now()
);

create table if not exists public.items (
  id text primary key,
  kind text not null check (kind in ('task','client','event','invoice','project')),
  scope text not null default 'equipo' check (scope in ('equipo','solo')),
  owner uuid not null default auth.uid() references auth.users,
  data jsonb not null,
  deleted boolean not null default false,
  updated_at timestamptz not null default now(),
  updated_by uuid default auth.uid()
);
create index if not exists items_kind_idx on public.items(kind);

insert into public.allowed(email, role) values ('cdbermudezs@gmail.com','admin')
  on conflict (email) do update set role = 'admin';

create or replace function public.is_member() returns boolean
  language sql stable security definer set search_path = public as
  $$ select exists(select 1 from members where user_id = auth.uid()) $$;

create or replace function public.is_admin() returns boolean
  language sql stable security definer set search_path = public as
  $$ select exists(select 1 from members where user_id = auth.uid() and role = 'admin') $$;

-- Se llama al entrar: crea o actualiza la ficha si el correo está autorizado.
create or replace function public.join_team(p_name text, p_photo text)
  returns public.members language plpgsql security definer set search_path = public as $$
declare e text := lower(coalesce(auth.jwt() ->> 'email','')); r text; m members;
begin
  select role into r from allowed where lower(email) = e;
  if r is null then raise exception 'not_allowed'; end if;
  insert into members(user_id, email, name, photo, role)
    values (auth.uid(), e, p_name, p_photo, r)
  on conflict (user_id) do update
    set email = excluded.email, role = r,
        name = coalesce(members.name, excluded.name),
        photo = coalesce(excluded.photo, members.photo)
  returning * into m;
  return m;
end $$;

create or replace function public.items_guard() returns trigger
  language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'UPDATE' then
    if new.owner <> old.owner and not is_admin() then new.owner := old.owner; end if;
    if new.deleted <> old.deleted and not is_admin() then
      raise exception 'Solo el administrador puede borrar o restaurar';
    end if;
  else
    new.owner := auth.uid();
    new.deleted := false;
  end if;
  new.updated_at := now();
  new.updated_by := auth.uid();
  return new;
end $$;
drop trigger if exists items_guard on public.items;
create trigger items_guard before insert or update on public.items
  for each row execute function public.items_guard();

alter table public.allowed enable row level security;
alter table public.members enable row level security;
alter table public.items   enable row level security;

drop policy if exists allowed_admin on public.allowed;
create policy allowed_admin on public.allowed for all to authenticated
  using (is_admin()) with check (is_admin());

drop policy if exists members_read on public.members;
create policy members_read on public.members for select to authenticated using (is_member());
drop policy if exists members_self on public.members;
create policy members_self on public.members for update to authenticated
  using (user_id = auth.uid() or is_admin()) with check (user_id = auth.uid() or is_admin());
drop policy if exists members_admin_delete on public.members;
create policy members_admin_delete on public.members for delete to authenticated using (is_admin());

drop policy if exists items_read on public.items;
create policy items_read on public.items for select to authenticated
  using (is_member() and (scope = 'equipo' or owner = auth.uid()));
drop policy if exists items_insert on public.items;
create policy items_insert on public.items for insert to authenticated
  with check (is_member());
drop policy if exists items_update on public.items;
create policy items_update on public.items for update to authenticated
  using (is_member() and (scope = 'equipo' or owner = auth.uid()))
  with check (is_member() and (scope = 'equipo' or owner = auth.uid()));
drop policy if exists items_delete on public.items;
create policy items_delete on public.items for delete to authenticated using (is_admin());

grant usage on schema public to authenticated;
grant select, insert, update, delete on public.items to authenticated;
grant select, delete on public.members to authenticated;
grant update (name, photo, color, now, busy) on public.members to authenticated;
grant select, insert, update, delete on public.allowed to authenticated;
grant execute on function public.join_team(text, text) to authenticated;
grant execute on function public.is_member() to authenticated;
grant execute on function public.is_admin() to authenticated;

do $$ begin
  begin alter publication supabase_realtime add table public.items; exception when duplicate_object then null; end;
  begin alter publication supabase_realtime add table public.members; exception when duplicate_object then null; end;
end $$;
