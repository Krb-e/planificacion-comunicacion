-- ============================================================
-- MIGRACIÓN V20 · (18 sep 2026)
-- Marca "es video" por pieza. Permite señalar qué pieza de un carrusel
-- (o cualquier posteo) es un video, para mostrarle al cliente un play ▶ y
-- reproducir el archivo de Drive al tocar. El link de Drive no revela el
-- tipo por la URL, por eso se marca explícitamente (con autodetección por
-- extensión del preview en el front).
-- ============================================================

alter table pieces add column if not exists is_video boolean default false;

-- api_upsert_piece: aceptar is_video
create or replace function api_upsert_piece(p_token text, p_pub_id uuid, p_idx int, p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare pid uuid;
begin
  perform _require_team(p_token);
  if p_idx < 1 or p_idx > 6 then raise exception 'MAX_6_PIEZAS'; end if;
  insert into pieces (publication_id, idx, text, reference, preview_url, drive_link, qa, is_video)
  values (p_pub_id, p_idx, coalesce(p->>'text',''), coalesce(p->>'reference',''),
          coalesce(p->>'preview_url',''), coalesce(p->>'drive_link',''), coalesce(p->>'qa',''),
          coalesce((p->>'is_video')::boolean, false))
  on conflict (publication_id, idx) do update set
    text = coalesce(p->>'text', pieces.text),
    reference = coalesce(p->>'reference', pieces.reference),
    preview_url = coalesce(p->>'preview_url', pieces.preview_url),
    drive_link = coalesce(p->>'drive_link', pieces.drive_link),
    qa = coalesce(p->>'qa', pieces.qa),
    is_video = coalesce((p->>'is_video')::boolean, pieces.is_video)
  returning id into pid;
  return pid;
end $$;
grant execute on function api_upsert_piece(text, uuid, int, jsonb) to anon, authenticated;

-- _renumber_pieces: preservar is_video al reordenar (delete+reinsert)
create or replace function _renumber_pieces(p_pub_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  with m as (
    select idx as old_idx, row_number() over (order by idx) as new_idx
    from pieces where publication_id = p_pub_id
  )
  update comments c set piece_idx = m.new_idx
  from m
  where c.publication_id = p_pub_id and c.piece_idx = m.old_idx and m.old_idx <> m.new_idx;

  drop table if exists _tmp_renum;
  create temp table _tmp_renum on commit drop as
    select row_number() over (order by idx) as new_idx,
           text, reference, preview_url, drive_link, qa, is_video
    from pieces where publication_id = p_pub_id;

  delete from pieces where publication_id = p_pub_id;

  insert into pieces (publication_id, idx, text, reference, preview_url, drive_link, qa, is_video)
    select p_pub_id, new_idx, text, reference, preview_url, drive_link, qa, is_video
    from _tmp_renum order by new_idx;

  drop table if exists _tmp_renum;
end $$;
revoke execute on function _renumber_pieces(uuid) from public;

-- api_get_plan: incluir is_video en cada pieza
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
        'internal_ok', pb.internal_ok, 'collab', pb.collab, 'highlight', pb.highlight,
        'pieces', coalesce((select jsonb_agg(jsonb_build_object(
            'id', pc.id, 'idx', pc.idx, 'text', pc.text, 'reference', pc.reference,
            'preview_url', pc.preview_url, 'drive_link', pc.drive_link, 'is_video', pc.is_video) order by pc.idx)
          from pieces pc where pc.publication_id = pb.id
            and (v.role = 'equipo' or pb.internal_ok = true)), '[]'::jsonb),
        'comments', coalesce((select jsonb_agg(jsonb_build_object(
            'id', cm.id, 'piece_idx', cm.piece_idx, 'author_name', cm.author_name,
            'author_role', cm.author_role, 'text', cm.text, 'created_at', cm.created_at)
            order by cm.created_at)
          from comments cm where cm.publication_id = pb.id
            and (v.role = 'equipo' or cm.author_role = 'cliente')), '[]'::jsonb),
        'history', coalesce((select jsonb_agg(jsonb_build_object(
            'from', sh.from_status, 'to', sh.to_status, 'author', sh.author, 'at', sh.created_at)
            order by sh.created_at)
          from status_history sh where sh.publication_id = pb.id), '[]'::jsonb)
      ) order by pb.date, pb.created_at)
      from publications pb where pb.plan_id = pl.id), '[]'::jsonb)
  );
end $$;
grant execute on function api_get_plan(text, uuid, int, int) to anon, authenticated;

select 'MIGRACION V20 OK' as resultado;
