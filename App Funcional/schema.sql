-- ============================================================
-- SISTEMA DE PLANIFICACIONES MENSUALES · KRAB-E
-- Esquema para Supabase (Postgres)
-- Pegar completo en: Supabase > SQL Editor > New query > Run
-- ============================================================

-- ---------- TABLAS ----------

create table clients (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  slug text not null unique,
  industry text default '',
  channels text default '',
  cm text default '',
  dg text default '',
  drive_url text default '',
  created_at timestamptz default now()
);

create table plans (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null references clients(id) on delete cascade,
  year int not null,
  month int not null check (month between 1 and 12),
  brief_suggestions text default '',
  brief_products text default '',
  brief_strategy text default '',
  drive_url text default '',
  created_at timestamptz default now(),
  unique (client_id, year, month)
);

create table publications (
  id uuid primary key default gen_random_uuid(),
  plan_id uuid not null references plans(id) on delete cascade,
  date date not null,
  type text not null check (type in ('reel','carrusel','stories','otro')),
  title text default '',
  objective text default '',
  strategy text default '',
  bajada text default '',
  copy text default '',
  refs text default '',
  schedule_time text default '',
  status text not null default 'en_diseno'
    check (status in ('en_diseno','esperando','modificando','modificado','aprobado','programado')),
  created_at timestamptz default now()
);

create table pieces (
  id uuid primary key default gen_random_uuid(),
  publication_id uuid not null references publications(id) on delete cascade,
  idx int not null check (idx between 1 and 6),
  text text default '',
  reference text default '',
  preview_url text default '',
  drive_link text default '',
  unique (publication_id, idx)
);

create table comments (
  id uuid primary key default gen_random_uuid(),
  publication_id uuid not null references publications(id) on delete cascade,
  piece_idx int,
  author_name text not null,
  author_role text not null check (author_role in ('cm','dg','equipo','cliente')),
  text text not null,
  created_at timestamptz default now()
);

create table status_history (
  id uuid primary key default gen_random_uuid(),
  publication_id uuid not null references publications(id) on delete cascade,
  from_status text,
  to_status text not null,
  author text default '',
  created_at timestamptz default now()
);

create table shares (
  id uuid primary key default gen_random_uuid(),
  client_id uuid references clients(id) on delete cascade, -- null = acceso de equipo (todos los clientes)
  role text not null default 'cliente' check (role in ('equipo','cliente')),
  token text not null unique default replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''),
  can_comment boolean default true,
  see_internal boolean default false,
  active boolean default true,
  created_at timestamptz default now()
);

-- ---------- SEGURIDAD: RLS cerrado, todo pasa por funciones RPC ----------

alter table clients enable row level security;
alter table plans enable row level security;
alter table publications enable row level security;
alter table pieces enable row level security;
alter table comments enable row level security;
alter table status_history enable row level security;
alter table shares enable row level security;
-- (sin policies: nadie accede directo a las tablas; solo por RPC security definer)

-- ---------- HELPERS ----------

-- Valida el token y devuelve (role, client_id, can_comment, see_internal)
create or replace function _ctx(p_token text)
returns table(role text, client_id uuid, can_comment boolean, see_internal boolean)
language sql security definer set search_path = public as $$
  select s.role, s.client_id, s.can_comment, s.see_internal
  from shares s where s.token = p_token and s.active;
$$;

create or replace function _require_team(p_token text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from shares where token = p_token and active and role = 'equipo') then
    raise exception 'ACCESO_DENEGADO';
  end if;
end $$;

-- ---------- RPC: BOOTSTRAP ----------
-- Devuelve el contexto inicial según el token: rol + clientes visibles + meses disponibles
create or replace function api_bootstrap(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v record; result jsonb;
begin
  select * into v from _ctx(p_token);
  if v is null then raise exception 'ACCESO_DENEGADO'; end if;

  select jsonb_build_object(
    'role', v.role,
    'can_comment', v.can_comment,
    'see_internal', (v.role = 'equipo') or v.see_internal,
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

-- ---------- RPC: PLAN COMPLETO ----------
create or replace function api_get_plan(p_token text, p_client_id uuid, p_year int, p_month int)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v record; pl plans;
begin
  select * into v from _ctx(p_token);
  if v is null then raise exception 'ACCESO_DENEGADO'; end if;
  if v.role <> 'equipo' and v.client_id <> p_client_id then raise exception 'ACCESO_DENEGADO'; end if;

  select * into pl from plans where client_id = p_client_id and year = p_year and month = p_month;
  if pl is null then return null; end if;

  return jsonb_build_object(
    'id', pl.id, 'year', pl.year, 'month', pl.month,
    'brief_suggestions', pl.brief_suggestions, 'brief_products', pl.brief_products,
    'brief_strategy', pl.brief_strategy, 'drive_url', pl.drive_url,
    'publications', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', pb.id, 'date', pb.date, 'type', pb.type, 'title', pb.title,
        'objective', pb.objective, 'strategy', pb.strategy, 'bajada', pb.bajada,
        'copy', pb.copy, 'refs', pb.refs, 'schedule_time', pb.schedule_time, 'status', pb.status,
        'pieces', coalesce((select jsonb_agg(jsonb_build_object(
            'id', pc.id, 'idx', pc.idx, 'text', pc.text, 'reference', pc.reference,
            'preview_url', pc.preview_url, 'drive_link', pc.drive_link) order by pc.idx)
          from pieces pc where pc.publication_id = pb.id), '[]'::jsonb),
        'comments', coalesce((select jsonb_agg(jsonb_build_object(
            'id', cm.id, 'piece_idx', cm.piece_idx, 'author_name', cm.author_name,
            'author_role', cm.author_role, 'text', cm.text, 'created_at', cm.created_at)
            order by cm.created_at)
          from comments cm where cm.publication_id = pb.id), '[]'::jsonb),
        'history', coalesce((select jsonb_agg(jsonb_build_object(
            'from', sh.from_status, 'to', sh.to_status, 'author', sh.author, 'at', sh.created_at)
            order by sh.created_at)
          from status_history sh where sh.publication_id = pb.id), '[]'::jsonb)
      ) order by pb.date, pb.created_at)
      from publications pb where pb.plan_id = pl.id), '[]'::jsonb)
  );
end $$;

-- ---------- RPC: CLIENTES ----------
create or replace function api_create_client(p_token text, p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare cid uuid; ctoken text;
begin
  perform _require_team(p_token);
  insert into clients (name, slug, industry, channels, cm, dg, drive_url)
  values (p->>'name',
          lower(regexp_replace(coalesce(p->>'slug', p->>'name'), '[^a-zA-Z0-9]+', '-', 'g')),
          coalesce(p->>'industry',''), coalesce(p->>'channels',''),
          coalesce(p->>'cm',''), coalesce(p->>'dg',''), coalesce(p->>'drive_url',''))
  returning id into cid;
  insert into shares (client_id, role) values (cid, 'cliente') returning token into ctoken;
  if (p->>'year') is not null then
    insert into plans (client_id, year, month) values (cid, (p->>'year')::int, (p->>'month')::int);
  end if;
  return jsonb_build_object('id', cid, 'client_token', ctoken);
end $$;

create or replace function api_update_client(p_token text, p_client_id uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform _require_team(p_token);
  update clients set
    name = coalesce(p->>'name', name), industry = coalesce(p->>'industry', industry),
    channels = coalesce(p->>'channels', channels), cm = coalesce(p->>'cm', cm),
    dg = coalesce(p->>'dg', dg), drive_url = coalesce(p->>'drive_url', drive_url)
  where id = p_client_id;
end $$;

create or replace function api_delete_client(p_token text, p_client_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform _require_team(p_token);
  delete from clients where id = p_client_id;
end $$;

-- ---------- RPC: PLANES ----------
create or replace function api_create_plan(p_token text, p_client_id uuid, p_year int, p_month int)
returns uuid language plpgsql security definer set search_path = public as $$
declare pid uuid;
begin
  perform _require_team(p_token);
  insert into plans (client_id, year, month) values (p_client_id, p_year, p_month)
  on conflict (client_id, year, month) do update set year = excluded.year
  returning id into pid;
  return pid;
end $$;

create or replace function api_update_plan(p_token text, p_plan_id uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform _require_team(p_token);
  update plans set
    brief_suggestions = coalesce(p->>'brief_suggestions', brief_suggestions),
    brief_products = coalesce(p->>'brief_products', brief_products),
    brief_strategy = coalesce(p->>'brief_strategy', brief_strategy),
    drive_url = coalesce(p->>'drive_url', drive_url)
  where id = p_plan_id;
end $$;

-- ---------- RPC: PUBLICACIONES ----------
create or replace function api_create_publication(p_token text, p_plan_id uuid, p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare pid uuid;
begin
  perform _require_team(p_token);
  insert into publications (plan_id, date, type, title, objective, strategy, schedule_time)
  values (p_plan_id, (p->>'date')::date, p->>'type', coalesce(p->>'title',''),
          coalesce(p->>'objective',''), coalesce(p->>'strategy',''), coalesce(p->>'schedule_time',''))
  returning id into pid;
  insert into status_history (publication_id, from_status, to_status, author)
  values (pid, null, 'en_diseno', coalesce(p->>'author',''));
  return pid;
end $$;

create or replace function api_update_publication(p_token text, p_pub_id uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform _require_team(p_token);
  update publications set
    date = coalesce((p->>'date')::date, date), type = coalesce(p->>'type', type),
    title = coalesce(p->>'title', title), objective = coalesce(p->>'objective', objective),
    strategy = coalesce(p->>'strategy', strategy), bajada = coalesce(p->>'bajada', bajada),
    copy = coalesce(p->>'copy', copy), refs = coalesce(p->>'refs', refs),
    schedule_time = coalesce(p->>'schedule_time', schedule_time)
  where id = p_pub_id;
end $$;

create or replace function api_delete_publication(p_token text, p_pub_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform _require_team(p_token);
  delete from publications where id = p_pub_id;
end $$;

-- Cambio de estado: equipo puede todo; cliente solo aprobar / pedir modificación
create or replace function api_set_status(p_token text, p_pub_id uuid, p_status text, p_author text)
returns void language plpgsql security definer set search_path = public as $$
declare v record; old text;
begin
  select * into v from _ctx(p_token);
  if v is null then raise exception 'ACCESO_DENEGADO'; end if;
  if v.role = 'cliente' then
    if not v.can_comment or p_status not in ('aprobado','modificando') then
      raise exception 'ACCESO_DENEGADO';
    end if;
    if not exists (select 1 from publications pb join plans pl on pl.id = pb.plan_id
                   where pb.id = p_pub_id and pl.client_id = v.client_id) then
      raise exception 'ACCESO_DENEGADO';
    end if;
  end if;
  select status into old from publications where id = p_pub_id;
  update publications set status = p_status where id = p_pub_id;
  insert into status_history (publication_id, from_status, to_status, author)
  values (p_pub_id, old, p_status, coalesce(p_author,''));
end $$;

-- ---------- RPC: PIEZAS (máx 6) ----------
create or replace function api_upsert_piece(p_token text, p_pub_id uuid, p_idx int, p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare pid uuid;
begin
  perform _require_team(p_token);
  if p_idx < 1 or p_idx > 6 then raise exception 'MAX_6_PIEZAS'; end if;
  insert into pieces (publication_id, idx, text, reference, preview_url, drive_link)
  values (p_pub_id, p_idx, coalesce(p->>'text',''), coalesce(p->>'reference',''),
          coalesce(p->>'preview_url',''), coalesce(p->>'drive_link',''))
  on conflict (publication_id, idx) do update set
    text = coalesce(p->>'text', pieces.text),
    reference = coalesce(p->>'reference', pieces.reference),
    preview_url = coalesce(p->>'preview_url', pieces.preview_url),
    drive_link = coalesce(p->>'drive_link', pieces.drive_link)
  returning id into pid;
  return pid;
end $$;

create or replace function api_delete_piece(p_token text, p_pub_id uuid, p_idx int)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform _require_team(p_token);
  delete from pieces where publication_id = p_pub_id and idx = p_idx;
end $$;

-- ---------- RPC: COMENTARIOS ----------
create or replace function api_add_comment(p_token text, p_pub_id uuid, p_piece_idx int,
                                           p_author text, p_text text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v record; r comments;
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
  insert into comments (publication_id, piece_idx, author_name, author_role, text)
  values (p_pub_id, p_piece_idx, coalesce(nullif(p_author,''),'Sin nombre'),
          case when v.role = 'cliente' then 'cliente' else 'equipo' end, p_text)
  returning * into r;
  return jsonb_build_object('id', r.id, 'created_at', r.created_at);
end $$;

create or replace function api_delete_comment(p_token text, p_comment_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform _require_team(p_token);
  delete from comments where id = p_comment_id;
end $$;

-- ---------- RPC: COMPARTIR ----------
create or replace function api_update_share(p_token text, p_client_id uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform _require_team(p_token);
  update shares set
    can_comment = coalesce((p->>'can_comment')::boolean, can_comment),
    see_internal = coalesce((p->>'see_internal')::boolean, see_internal),
    active = coalesce((p->>'active')::boolean, active)
  where client_id = p_client_id and role = 'cliente';
end $$;

create or replace function api_regenerate_share(p_token text, p_client_id uuid)
returns text language plpgsql security definer set search_path = public as $$
declare t text;
begin
  perform _require_team(p_token);
  update shares set token = replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '')
  where client_id = p_client_id and role = 'cliente'
  returning token into t;
  return t;
end $$;

-- ---------- PERMISOS DE EJECUCIÓN ----------
-- Revocar todo por defecto y permitir solo las funciones api_* al rol anon
revoke execute on all functions in schema public from anon, authenticated;
grant execute on function
  api_bootstrap(text), api_get_plan(text, uuid, int, int),
  api_create_client(text, jsonb), api_update_client(text, uuid, jsonb), api_delete_client(text, uuid),
  api_create_plan(text, uuid, int, int), api_update_plan(text, uuid, jsonb),
  api_create_publication(text, uuid, jsonb), api_update_publication(text, uuid, jsonb),
  api_delete_publication(text, uuid), api_set_status(text, uuid, text, text),
  api_upsert_piece(text, uuid, int, jsonb), api_delete_piece(text, uuid, int),
  api_add_comment(text, uuid, int, text, text), api_delete_comment(text, uuid),
  api_update_share(text, uuid, jsonb), api_regenerate_share(text, uuid)
to anon;

-- ---------- STORAGE: bucket para previews ----------
insert into storage.buckets (id, name, public) values ('previews', 'previews', true)
on conflict (id) do nothing;

create policy "previews_public_read" on storage.objects
  for select using (bucket_id = 'previews');
create policy "previews_anon_upload" on storage.objects
  for insert to anon with check (bucket_id = 'previews');

-- ---------- TOKEN INICIAL DEL EQUIPO ----------
insert into shares (client_id, role, can_comment, see_internal)
values (null, 'equipo', true, true);

-- Para ver el token del equipo (guardalo, es tu acceso):
select token as "TOKEN DEL EQUIPO — GUARDAR" from shares where role = 'equipo';
