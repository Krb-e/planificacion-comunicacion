-- ============================================================
-- MIGRACIÓN V3 · Feedback de la CM (16 jul 2026)
-- Estados publicado/descartado · campos de cliente · comentarios
-- de equipo a nivel plan con menciones · objetivo como desplegable
-- ============================================================

-- ---------- ESTADOS NUEVOS ----------
alter table publications drop constraint publications_status_check;
alter table publications add constraint publications_status_check
  check (status in ('en_diseno','esperando','modificando','modificado','aprobado','programado','publicado','descartado'));

-- ---------- CAMPOS NUEVOS DE CLIENTE ----------
alter table clients add column if not exists monthly_posts text default '';
alter table clients add column if not exists monthly_stories text default '';
alter table clients add column if not exists pm text default '';

-- ---------- COMENTARIOS DE EQUIPO A NIVEL PLAN ----------
create table if not exists plan_comments (
  id uuid primary key default gen_random_uuid(),
  plan_id uuid not null references plans(id) on delete cascade,
  author_name text not null,
  author_role text not null default 'equipo',
  text text not null,
  created_at timestamptz default now()
);
create table if not exists plan_reads (
  person text not null,
  plan_id uuid not null references plans(id) on delete cascade,
  last_seen timestamptz not null default now(),
  primary key (person, plan_id)
);
alter table plan_comments enable row level security;
alter table plan_reads enable row level security;
alter table mentions add column if not exists plan_id uuid references plans(id) on delete cascade;

-- ---------- CLIENTES: crear / actualizar con campos nuevos ----------
create or replace function api_create_client(p_token text, p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare cid uuid; ctoken text;
begin
  perform _require_team(p_token);
  insert into clients (name, slug, industry, channels, cm, dg, drive_url, monthly_posts, monthly_stories, pm)
  values (p->>'name',
          lower(regexp_replace(coalesce(p->>'slug', p->>'name'), '[^a-zA-Z0-9]+', '-', 'g')),
          coalesce(p->>'industry',''), coalesce(p->>'channels',''),
          coalesce(p->>'cm',''), coalesce(p->>'dg',''), coalesce(p->>'drive_url',''),
          coalesce(p->>'monthly_posts',''), coalesce(p->>'monthly_stories',''), coalesce(p->>'pm',''))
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
    dg = coalesce(p->>'dg', dg), drive_url = coalesce(p->>'drive_url', drive_url),
    monthly_posts = coalesce(p->>'monthly_posts', monthly_posts),
    monthly_stories = coalesce(p->>'monthly_stories', monthly_stories),
    pm = coalesce(p->>'pm', pm)
  where id = p_client_id;
end $$;

-- ---------- BOOTSTRAP con campos nuevos ----------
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
        'monthly_posts', c.monthly_posts, 'monthly_stories', c.monthly_stories, 'pm', c.pm,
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

-- ---------- PLAN con comentarios de equipo (solo visibles para el equipo) ----------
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
    'team_comments', case when v.role = 'equipo' then coalesce((
      select jsonb_agg(jsonb_build_object('id', tc.id, 'author_name', tc.author_name,
             'author_role', tc.author_role, 'text', tc.text, 'created_at', tc.created_at)
             order by tc.created_at)
      from plan_comments tc where tc.plan_id = pl.id), '[]'::jsonb) else '[]'::jsonb end,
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

-- ---------- COMENTARIOS DE PLAN ----------
create or replace function api_add_plan_comment(p_token text, p_plan_id uuid, p_author text, p_text text)
returns void language plpgsql security definer set search_path = public as $$
declare real_author text;
begin
  perform _require_team(p_token);
  real_author := coalesce(
    (select nullif(tm.name,'') from team_members tm
     where tm.email = lower(coalesce(auth.jwt()->>'email','')) and tm.active),
    nullif(p_author,''), 'Sin nombre');
  insert into plan_comments (plan_id, author_name, text) values (p_plan_id, real_author, p_text);
  insert into mentions (plan_id, email)
  select p_plan_id, tm.email from team_members tm
  where tm.active and nullif(tm.name,'') is not null
    and position('@'||lower(split_part(tm.name,' ',1)) in lower(p_text)) > 0;
end $$;

create or replace function api_delete_plan_comment(p_token text, p_comment_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform _require_team(p_token);
  delete from plan_comments where id = p_comment_id;
end $$;

create or replace function api_mark_plan_read(p_token text, p_plan_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare me text;
begin
  me := _person(p_token);
  if me is null then raise exception 'ACCESO_DENEGADO'; end if;
  insert into plan_reads (person, plan_id) values (me, p_plan_id)
  on conflict (person, plan_id) do update set last_seen = now();
end $$;

-- ---------- PENDIENTES con menciones a nivel plan ----------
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

    -- menciones en comentarios del plan del mes
    result := result || coalesce((
      select jsonb_agg(jsonb_build_object(
        'kind', 'plan', 'client_id', pl.client_id, 'client', c.name,
        'year', pl.year, 'month', pl.month,
        'reasons', jsonb_build_array('Te mencionaron en el plan del mes'),
        'last_activity', (select max(mn.created_at) from mentions mn
                          where mn.plan_id = pl.id and mn.email = me)
      ))
      from plans pl join clients c on c.id = pl.client_id
      where exists (select 1 from mentions mn where mn.plan_id = pl.id and mn.email = me
        and mn.created_at > coalesce((select last_seen from plan_reads
             where person = me and plan_id = pl.id), 'epoch'::timestamptz))
    ), '[]'::jsonb);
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

-- ---------- PERMISOS ----------
revoke execute on function api_add_plan_comment(text, uuid, text, text),
  api_delete_plan_comment(text, uuid), api_mark_plan_read(text, uuid) from public;
grant execute on function api_add_plan_comment(text, uuid, text, text),
  api_delete_plan_comment(text, uuid), api_mark_plan_read(text, uuid) to anon, authenticated;

select 'MIGRACION V3 OK' as resultado;
