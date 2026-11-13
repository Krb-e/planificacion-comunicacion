-- ============================================================
-- MIGRACIÓN V2 · Login con Google + Pendientes + Menciones
-- Correr en Supabase > SQL Editor sobre la base existente
-- ============================================================

-- ---------- NUEVAS TABLAS ----------

create table if not exists team_members (
  email text primary key,
  name text not null default '',
  role text not null default 'miembro' check (role in ('admin','miembro')),
  active boolean default true,
  created_at timestamptz default now()
);

create table if not exists reads (
  person text not null,
  publication_id uuid not null references publications(id) on delete cascade,
  last_seen timestamptz not null default now(),
  primary key (person, publication_id)
);

create table if not exists mentions (
  id uuid primary key default gen_random_uuid(),
  comment_id uuid references comments(id) on delete cascade,
  publication_id uuid references publications(id) on delete cascade,
  email text not null,
  created_at timestamptz default now()
);

alter table team_members enable row level security;
alter table reads enable row level security;
alter table mentions enable row level security;

-- Primer admin del equipo
insert into team_members (email, name, role) values ('erick@krab-e.com','Erick','admin')
on conflict (email) do nothing;

-- ---------- IDENTIDAD: JWT de Google O token ----------

create or replace function _ctx(p_token text)
returns table(role text, client_id uuid, can_comment boolean, see_internal boolean)
language sql security definer set search_path = public as $$
  select * from (
    select 'equipo'::text as role, null::uuid as client_id, true as can_comment, true as see_internal
    where exists (select 1 from team_members tm
                  where tm.email = lower(coalesce(auth.jwt()->>'email','')) and tm.active)
    union all
    select s.role, s.client_id, s.can_comment, s.see_internal
    from shares s where s.token = p_token and s.active
  ) t limit 1;
$$;

create or replace function _require_team(p_token text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from team_members tm
             where tm.email = lower(coalesce(auth.jwt()->>'email','')) and tm.active) then
    return;
  end if;
  if not exists (select 1 from shares where token = p_token and active and role = 'equipo') then
    raise exception 'ACCESO_DENEGADO';
  end if;
end $$;

-- Identificador de la persona para el seguimiento visto/no-visto
create or replace function _person(p_token text)
returns text language sql security definer set search_path = public as $$
  select coalesce(
    (select tm.email from team_members tm
     where tm.email = lower(coalesce(auth.jwt()->>'email','')) and tm.active),
    (select case when s.role = 'equipo' then 'equipo-token'
                 else 'cliente:'||s.client_id::text end
     from shares s where s.token = p_token and s.active)
  );
$$;

-- ---------- BOOTSTRAP con identidad ----------

create or replace function api_bootstrap(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v record; result jsonb; my_display text;
begin
  select * into v from _ctx(p_token);
  if v is null then raise exception 'ACCESO_DENEGADO'; end if;

  my_display := coalesce(
    (select nullif(tm.name,'') from team_members tm
     where tm.email = lower(coalesce(auth.jwt()->>'email','')) and tm.active),
    (select split_part(lower(auth.jwt()->>'email'),'@',1)
     where coalesce(auth.jwt()->>'email','') <> ''),
    '');

  select jsonb_build_object(
    'role', v.role,
    'can_comment', v.can_comment,
    'see_internal', (v.role = 'equipo') or v.see_internal,
    'me', jsonb_build_object('display', my_display),
    'clients', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', c.id, 'name', c.name, 'slug', c.slug, 'industry', c.industry,
        'channels', c.channels, 'cm', c.cm, 'dg', c.dg, 'drive_url', c.drive_url,
        'share', case when v.role = 'equipo' then (
          select jsonb_build_object('token', s.token, 'can_comment', s.can_comment,
                 'see_internal', s.see_internal, 'active', s.active)
          from shares s where s.client_id = c.id and s.role = 'cliente'
          order by s.created_at desc limit 1) else null end,
        'months', coalesce((
          select jsonb_agg(jsonb_build_object('year', p.year, 'month', p.month,
                 'counts', (select jsonb_object_agg(x.status, x.n) from
                   (select status, count(*) n from publications where plan_id = p.id group by status) x))
                 order by p.year, p.month)
          from plans p where p.client_id = c.id), '[]'::jsonb)
      ) order by c.name)
      from clients c
      where v.role = 'equipo' or c.id = v.client_id), '[]'::jsonb)
  ) into result;
  return result;
end $$;

-- ---------- COMENTARIOS v2: nombre real + menciones ----------

create or replace function api_add_comment(p_token text, p_pub_id uuid, p_piece_idx int,
                                           p_author text, p_text text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v record; r comments; real_author text;
begin
  select * into v from _ctx(p_token);
  if v is null then raise exception 'ACCESO_DENEGADO'; end if;
  if v.role = 'cliente' then
    if not v.can_comment then raise exception 'ACCESO_DENEGADO'; end if;
    if not exists (select 1 from publications pb join plans pl on pl.id = pb.plan_id
                   where pb.id = p_pub_id and pl.client_id = v.client_id) then
      raise exception 'ACCESO_DENEGADO';
    end if;
  end if;
  real_author := coalesce(
    (select nullif(tm.name,'') from team_members tm
     where tm.email = lower(coalesce(auth.jwt()->>'email','')) and tm.active),
    nullif(p_author,''), 'Sin nombre');
  insert into comments (publication_id, piece_idx, author_name, author_role, text)
  values (p_pub_id, p_piece_idx, real_author,
          case when v.role = 'cliente' then 'cliente' else 'equipo' end, p_text)
  returning * into r;
  -- registrar menciones @primernombre contra el equipo
  insert into mentions (comment_id, publication_id, email)
  select r.id, p_pub_id, tm.email from team_members tm
  where tm.active and nullif(tm.name,'') is not null
    and position('@'||lower(split_part(tm.name,' ',1)) in lower(p_text)) > 0;
  return jsonb_build_object('id', r.id, 'created_at', r.created_at);
end $$;

-- ---------- PENDIENTES ----------

create or replace function api_pendings(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v record; me text; result jsonb;
begin
  select * into v from _ctx(p_token);
  if v is null then raise exception 'ACCESO_DENEGADO'; end if;
  me := _person(p_token);

  if v.role = 'equipo' then
    select coalesce(jsonb_agg(q.x order by (q.x->>'last_activity') desc), '[]'::jsonb) into result
    from (
      select jsonb_build_object(
        'pub_id', pb.id, 'client_id', pl.client_id, 'client', c.name,
        'year', pl.year, 'month', pl.month, 'date', pb.date,
        'type', pb.type, 'title', pb.title, 'status', pb.status,
        'reasons', coalesce((select jsonb_agg(rs.r) from (
            select 'Aplicar feedback' as r where pb.status = 'modificando'
            union all
            select 'Feedback nuevo del cliente' where exists (
              select 1 from comments cm where cm.publication_id = pb.id and cm.author_role = 'cliente'
                and cm.created_at > coalesce((select last_seen from reads
                     where person = me and publication_id = pb.id), 'epoch'::timestamptz))
            union all
            select 'Te mencionaron' where exists (
              select 1 from mentions mn where mn.publication_id = pb.id and mn.email = me
                and mn.created_at > coalesce((select last_seen from reads
                     where person = me and publication_id = pb.id), 'epoch'::timestamptz))
          ) rs), '[]'::jsonb),
        'last_activity', greatest(pb.created_at,
          coalesce((select max(created_at) from comments where publication_id = pb.id), pb.created_at))
      ) as x
      from publications pb
      join plans pl on pl.id = pb.plan_id
      join clients c on c.id = pl.client_id
    ) q
    where jsonb_array_length(q.x->'reasons') > 0;
  else
    select coalesce(jsonb_agg(q.x order by (q.x->>'last_activity') desc), '[]'::jsonb) into result
    from (
      select jsonb_build_object(
        'pub_id', pb.id, 'client_id', pl.client_id, 'client', c.name,
        'year', pl.year, 'month', pl.month, 'date', pb.date,
        'type', pb.type, 'title', pb.title, 'status', pb.status,
        'reasons', coalesce((select jsonb_agg(rs.r) from (
            select 'Esperando tu aprobación' as r where pb.status = 'esperando'
            union all
            select 'Cambios aplicados: re-revisar' where pb.status = 'modificado'
            union all
            select 'Respuesta nueva del equipo' where exists (
              select 1 from comments cm where cm.publication_id = pb.id and cm.author_role <> 'cliente'
                and cm.created_at > coalesce((select last_seen from reads
                     where person = me and publication_id = pb.id), 'epoch'::timestamptz))
          ) rs), '[]'::jsonb),
        'last_activity', greatest(pb.created_at,
          coalesce((select max(created_at) from comments where publication_id = pb.id), pb.created_at))
      ) as x
      from publications pb
      join plans pl on pl.id = pb.plan_id
      join clients c on c.id = pl.client_id
      where pl.client_id = v.client_id
    ) q
    where jsonb_array_length(q.x->'reasons') > 0;
  end if;
  return result;
end $$;

create or replace function api_mark_read(p_token text, p_pub_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare me text;
begin
  me := _person(p_token);
  if me is null then raise exception 'ACCESO_DENEGADO'; end if;
  insert into reads (person, publication_id) values (me, p_pub_id)
  on conflict (person, publication_id) do update set last_seen = now();
end $$;

-- ---------- GESTIÓN DE EQUIPO ----------

create or replace function api_list_team(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  perform _require_team(p_token);
  return coalesce((select jsonb_agg(jsonb_build_object(
    'email', email, 'name', name, 'role', role, 'active', active) order by created_at)
    from team_members), '[]'::jsonb);
end $$;

create or replace function api_upsert_member(p_token text, p_email text, p_name text)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform _require_team(p_token);
  insert into team_members (email, name) values (lower(trim(p_email)), coalesce(p_name,''))
  on conflict (email) do update set name = coalesce(nullif(p_name,''), team_members.name), active = true;
end $$;

create or replace function api_toggle_member(p_token text, p_email text, p_active boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform _require_team(p_token);
  update team_members set active = p_active where email = lower(trim(p_email));
end $$;

-- ---------- PERMISOS ----------

revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function
  api_bootstrap(text), api_get_plan(text, uuid, int, int),
  api_create_client(text, jsonb), api_update_client(text, uuid, jsonb), api_delete_client(text, uuid),
  api_create_plan(text, uuid, int, int), api_update_plan(text, uuid, jsonb),
  api_create_publication(text, uuid, jsonb), api_update_publication(text, uuid, jsonb),
  api_delete_publication(text, uuid), api_set_status(text, uuid, text, text),
  api_upsert_piece(text, uuid, int, jsonb), api_delete_piece(text, uuid, int),
  api_add_comment(text, uuid, int, text, text), api_delete_comment(text, uuid),
  api_update_share(text, uuid, jsonb), api_regenerate_share(text, uuid),
  api_pendings(text), api_mark_read(text, uuid),
  api_list_team(text), api_upsert_member(text, text, text), api_toggle_member(text, text, boolean)
to anon, authenticated;

-- Storage: los miembros logueados también pueden subir previews
drop policy if exists "previews_auth_upload" on storage.objects;
create policy "previews_auth_upload" on storage.objects
  for insert to authenticated with check (bucket_id = 'previews');

-- ENDURECIMIENTO (13 jul 2026): se eliminó la subida anónima al bucket.
-- Solo miembros autenticados con Google pueden subir previews.
drop policy if exists "previews_anon_upload" on storage.objects;

select 'MIGRACION V2 OK' as resultado, count(*)::text || ' miembro(s) de equipo' as equipo from team_members;
