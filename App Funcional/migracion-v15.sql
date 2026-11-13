-- ============================================================
-- MIGRACIÓN V15 · (26 ago 2026)
-- Flags de publicación:
--   collab    = Colaboración (no aparece en el feed preview)
--   highlight = Historia para Destacadas (señalización)
-- Se agregan columnas y se exponen/aceptan en las RPC.
-- ============================================================
alter table publications add column if not exists collab boolean default false;
alter table publications add column if not exists highlight boolean default false;

-- ---------- api_update_publication (acepta collab / highlight) ----------
create or replace function api_update_publication(p_token text, p_pub_id uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform _require_team(p_token);
  update publications set
    date = coalesce((p->>'date')::date, date), type = coalesce(p->>'type', type),
    title = coalesce(p->>'title', title), objective = coalesce(p->>'objective', objective),
    strategy = coalesce(p->>'strategy', strategy), bajada = coalesce(p->>'bajada', bajada),
    copy = coalesce(p->>'copy', copy), refs = coalesce(p->>'refs', refs),
    schedule_time = coalesce(p->>'schedule_time', schedule_time),
    collab = coalesce((p->>'collab')::boolean, collab),
    highlight = coalesce((p->>'highlight')::boolean, highlight)
  where id = p_pub_id;
end $$;

-- ---------- api_get_plan (devuelve collab / highlight) ----------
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
            'preview_url', pc.preview_url, 'drive_link', pc.drive_link) order by pc.idx)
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

select 'MIGRACION V15 OK' as resultado;
