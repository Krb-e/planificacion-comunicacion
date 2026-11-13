-- ============================================================
-- MIGRACIÓN V8 · QA por pieza + pendientes por owner + limpieza al abrir (27 jul 2026)
-- ============================================================

-- 1) QA por pieza: '' | 'ok' (aprobada) | 'change' (pedir cambio)
alter table pieces add column if not exists qa text default '';

create or replace function api_upsert_piece(p_token text, p_pub_id uuid, p_idx int, p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare pid uuid;
begin
  perform _require_team(p_token);
  if p_idx < 1 or p_idx > 6 then raise exception 'MAX_6_PIEZAS'; end if;
  insert into pieces (publication_id, idx, text, reference, preview_url, drive_link, qa)
  values (p_pub_id, p_idx, coalesce(p->>'text',''), coalesce(p->>'reference',''),
          coalesce(p->>'preview_url',''), coalesce(p->>'drive_link',''), coalesce(p->>'qa',''))
  on conflict (publication_id, idx) do update set
    text = coalesce(p->>'text', pieces.text),
    reference = coalesce(p->>'reference', pieces.reference),
    preview_url = coalesce(p->>'preview_url', pieces.preview_url),
    drive_link = coalesce(p->>'drive_link', pieces.drive_link),
    qa = coalesce(p->>'qa', pieces.qa)
  returning id into pid;
  return pid;
end $$;

-- 2) api_get_plan: incluir qa en cada pieza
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
            'preview_url', pc.preview_url, 'drive_link', pc.drive_link, 'qa', pc.qa) order by pc.idx)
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

-- 3) api_pendings: por owner del cliente + basado en transiciones/actividad NO vista
--    (abrir la publicación marca leído y limpia sus avisos)
create or replace function api_pendings(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v record; me text; myname text; result jsonb;
begin
  select * into v from _ctx(p_token);
  if v is null then raise exception 'ACCESO_DENEGADO'; end if;
  me := _person(p_token);
  myname := coalesce((select tm.name from team_members tm where tm.email = me and tm.active), '');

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
        myname = ''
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
      where pl.client_id = v.client_id
    ) q
    where jsonb_array_length(q.x->'reasons') > 0;
  end if;
  return result;
end $$;

select 'MIGRACION V8 OK' as resultado;
