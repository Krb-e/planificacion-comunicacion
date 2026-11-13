-- ============================================================
-- MIGRACIÓN V11 · (24 ago 2026)
-- A) Instagram: campos ig_handle / ig_avatar en clientes (para previews reales)
-- B) Capa de QA interno: estado 'qa_interno' + columna internal_ok.
--    El cliente NO ve una publicación hasta que pasó el visto bueno interno.
--    Cualquier miembro del equipo puede dar el visto bueno. Portón por publicación.
-- ============================================================

-- ---------- Columnas nuevas ----------
alter table clients add column if not exists ig_handle text default '';
alter table clients add column if not exists ig_avatar text default '';
alter table publications add column if not exists internal_ok boolean default false;

-- Backfill: lo que ya llegó al cliente sigue visible (no romper meses en curso)
update publications set internal_ok = true
 where status in ('esperando','modificado','aprobado','programado','publicado') and internal_ok is not true;

-- ---------- api_bootstrap (suma ig_handle/ig_avatar a cada cliente) ----------
create or replace function api_bootstrap(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v record; result jsonb; my_display text; has_slack boolean;
begin
  select * into v from _ctx(p_token);
  if v is null then raise exception 'ACCESO_DENEGADO'; end if;
  my_display := coalesce(
    (select nullif(tm.name,'') from team_members tm
     where tm.email = lower(coalesce(auth.jwt()->>'email','')) and tm.active),
    (select split_part(lower(auth.jwt()->>'email'),'@',1)
     where coalesce(auth.jwt()->>'email','') <> ''), '');
  select (value <> '') into has_slack from app_settings where key = 'slack_webhook';

  select jsonb_build_object(
    'role', v.role, 'can_comment', v.can_comment,
    'see_internal', (v.role = 'equipo') or v.see_internal,
    'me', jsonb_build_object('display', my_display),
    'slack_on', coalesce(has_slack,false),
    'team', case when v.role='equipo' then coalesce((
      select jsonb_agg(nullif(tm.name,'') order by tm.name) from team_members tm
      where tm.active and nullif(tm.name,'') is not null), '[]'::jsonb) else '[]'::jsonb end,
    'clients', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', c.id, 'name', c.name, 'slug', c.slug, 'industry', c.industry,
        'channels', c.channels, 'cm', c.cm, 'dg', c.dg, 'drive_url', c.drive_url,
        'monthly_posts', c.monthly_posts, 'monthly_stories', c.monthly_stories, 'pm', c.pm,
        'ig_handle', c.ig_handle, 'ig_avatar', c.ig_avatar,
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

-- ---------- api_create_client (acepta ig_handle/ig_avatar) ----------
create or replace function api_create_client(p_token text, p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare cid uuid; ctoken text;
begin
  perform _require_team(p_token);
  insert into clients (name, slug, industry, channels, cm, dg, drive_url, monthly_posts, monthly_stories, pm, ig_handle, ig_avatar)
  values (p->>'name',
          lower(regexp_replace(coalesce(p->>'slug', p->>'name'), '[^a-zA-Z0-9]+', '-', 'g')),
          coalesce(p->>'industry',''), coalesce(p->>'channels',''),
          coalesce(p->>'cm',''), coalesce(p->>'dg',''), coalesce(p->>'drive_url',''),
          coalesce(p->>'monthly_posts',''), coalesce(p->>'monthly_stories',''), coalesce(p->>'pm',''),
          coalesce(p->>'ig_handle',''), coalesce(p->>'ig_avatar',''))
  returning id into cid;
  insert into shares (client_id, role) values (cid, 'cliente') returning token into ctoken;
  if (p->>'year') is not null then
    insert into plans (client_id, year, month) values (cid, (p->>'year')::int, (p->>'month')::int);
  end if;
  return jsonb_build_object('id', cid, 'client_token', ctoken);
end $$;

-- ---------- api_update_client (acepta ig_handle/ig_avatar) ----------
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
    pm = coalesce(p->>'pm', pm),
    ig_handle = coalesce(p->>'ig_handle', ig_handle),
    ig_avatar = coalesce(p->>'ig_avatar', ig_avatar)
  where id = p_client_id;
end $$;

-- ---------- api_set_status (marca internal_ok al pasar a cliente; permite qa_interno) ----------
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
  update publications set
    status = p_status,
    internal_ok = (internal_ok or p_status in ('esperando','modificado','aprobado','programado','publicado'))
  where id = p_pub_id;
  insert into status_history (publication_id, from_status, to_status, author)
  values (p_pub_id, old, p_status, coalesce(p_author,''));
end $$;

-- ---------- api_get_plan (devuelve internal_ok; el cliente solo ve lo aprobado internamente) ----------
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
    'brief_strategy', pl.brief_strategy, 'brief_focos', pl.brief_focos, 'drive_url', pl.drive_url,
    'publications', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', pb.id, 'date', pb.date, 'type', pb.type, 'title', pb.title,
        'objective', pb.objective, 'strategy', pb.strategy, 'bajada', pb.bajada,
        'copy', pb.copy, 'refs', pb.refs, 'schedule_time', pb.schedule_time, 'status', pb.status,
        'internal_ok', pb.internal_ok,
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
      from publications pb
      where pb.plan_id = pl.id and (v.role = 'equipo' or pb.internal_ok = true)), '[]'::jsonb)
  );
end $$;

-- ---------- api_pendings (suma razón "Para control de calidad interno" al equipo) ----------
create or replace function api_pendings(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v record; me text; myname text; isadmin boolean; result jsonb;
begin
  select * into v from _ctx(p_token);
  if v is null then raise exception 'ACCESO_DENEGADO'; end if;
  me := _person(p_token);
  myname := coalesce((select tm.name from team_members tm where tm.email = me and tm.active), '');
  isadmin := coalesce((select tm.role = 'admin' from team_members tm where tm.email = me and tm.active), false);

  if v.role = 'equipo' then
    select coalesce(jsonb_agg(q.x order by (q.x->>'last_activity') desc), '[]'::jsonb) into result
    from (
      select jsonb_build_object(
        'pub_id', pb.id, 'client_id', pl.client_id, 'client', c.name,
        'year', pl.year, 'month', pl.month, 'date', pb.date,
        'type', pb.type, 'title', pb.title, 'status', pb.status,
        'reasons', coalesce((select jsonb_agg(rs.r) from (
            select 'Listo para diseñar' as r where exists (select 1 from status_history sh
              where sh.publication_id = pb.id and sh.to_status = 'listo_disenar'
                and sh.created_at > coalesce((select last_seen from reads where person = me and publication_id = pb.id),'epoch'::timestamptz))
            union all
            select 'Para control de calidad interno' where exists (select 1 from status_history sh
              where sh.publication_id = pb.id and sh.to_status = 'qa_interno'
                and sh.created_at > coalesce((select last_seen from reads where person = me and publication_id = pb.id),'epoch'::timestamptz))
            union all
            select 'Diseñado · para revisar' where exists (select 1 from status_history sh
              where sh.publication_id = pb.id and sh.to_status in ('esperando','modificado')
                and sh.created_at > coalesce((select last_seen from reads where person = me and publication_id = pb.id),'epoch'::timestamptz))
            union all
            select 'Aplicar feedback' where exists (select 1 from status_history sh
              where sh.publication_id = pb.id and sh.to_status = 'modificando'
                and sh.created_at > coalesce((select last_seen from reads where person = me and publication_id = pb.id),'epoch'::timestamptz))
            union all
            select 'Feedback nuevo del cliente' where exists (
              select 1 from comments cm where cm.publication_id = pb.id and cm.author_role = 'cliente'
                and cm.created_at > coalesce((select last_seen from reads where person = me and publication_id = pb.id),'epoch'::timestamptz))
            union all
            select 'Te mencionaron' where exists (
              select 1 from mentions mn where mn.publication_id = pb.id and mn.email = me
                and mn.created_at > coalesce((select last_seen from reads where person = me and publication_id = pb.id),'epoch'::timestamptz))
          ) rs), '[]'::jsonb),
        'last_activity', greatest(pb.created_at,
          coalesce((select max(created_at) from comments where publication_id = pb.id), pb.created_at))
      ) as x
      from publications pb join plans pl on pl.id = pb.plan_id join clients c on c.id = pl.client_id
      where (
        isadmin
        or myname = ''
        or lower(split_part(btrim(c.cm),' ',1))          = lower(split_part(myname,' ',1))
        or lower(split_part(btrim(c.dg),' ',1))          = lower(split_part(myname,' ',1))
        or lower(split_part(btrim(coalesce(c.pm,'')),' ',1)) = lower(split_part(myname,' ',1))
        or exists (select 1 from mentions mn where mn.publication_id = pb.id and mn.email = me)
      )
    ) q
    where jsonb_array_length(q.x->'reasons') > 0;

    result := result || coalesce((
      select jsonb_agg(jsonb_build_object(
        'kind','plan','client_id', pl.client_id, 'client', c.name,
        'year', pl.year, 'month', pl.month,
        'reasons', jsonb_build_array('Te mencionaron en el plan del mes'),
        'last_activity', (select max(mn.created_at) from mentions mn where mn.plan_id = pl.id and mn.email = me)))
      from plans pl join clients c on c.id = pl.client_id
      where exists (select 1 from mentions mn where mn.plan_id = pl.id and mn.email = me
        and mn.created_at > coalesce((select last_seen from plan_reads where person = me and plan_id = pl.id), 'epoch'::timestamptz))
    ), '[]'::jsonb);
  else
    select coalesce(jsonb_agg(q.x order by (q.x->>'last_activity') desc), '[]'::jsonb) into result
    from (
      select jsonb_build_object(
        'pub_id', pb.id, 'client_id', pl.client_id, 'client', c.name,
        'year', pl.year, 'month', pl.month, 'date', pb.date,
        'type', pb.type, 'title', pb.title, 'status', pb.status,
        'reasons', coalesce((select jsonb_agg(rs.r) from (
            select 'Esperando tu aprobación' as r where exists (select 1 from status_history sh
              where sh.publication_id = pb.id and sh.to_status in ('esperando','modificado')
                and sh.created_at > coalesce((select last_seen from reads where person = me and publication_id = pb.id),'epoch'::timestamptz))
            union all
            select 'Respuesta nueva del equipo' where exists (
              select 1 from comments cm where cm.publication_id = pb.id and cm.author_role <> 'cliente'
                and cm.created_at > coalesce((select last_seen from reads where person = me and publication_id = pb.id),'epoch'::timestamptz))
          ) rs), '[]'::jsonb),
        'last_activity', greatest(pb.created_at,
          coalesce((select max(created_at) from comments where publication_id = pb.id), pb.created_at))
      ) as x
      from publications pb join plans pl on pl.id = pb.plan_id join clients c on c.id = pl.client_id
      where pl.client_id = v.client_id and pb.internal_ok = true
    ) q
    where jsonb_array_length(q.x->'reasons') > 0;
  end if;
  return result;
end $$;

select 'MIGRACION V11 OK' as resultado;
