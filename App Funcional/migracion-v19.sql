-- ============================================================
-- MIGRACIÓN V19 · (17 sep 2026)
-- Renumerar piezas al borrar: cuando se elimina una pieza (p.ej. la 1),
-- las piezas restantes se reordenan densamente a 1..N y los comentarios
-- fijados a una pieza se remapean a su nuevo número. Así el feed preview
-- (que toma la pieza 1) y el QA por pieza siguen funcionando siempre.
-- Incluye un arreglo one-time de las publicaciones que ya quedaron con
-- piezas no contiguas.
-- ============================================================

-- Helper interno: reordena densamente las piezas de UNA publicación a 1..N
-- (por orden de idx actual) y remapea comments.piece_idx en consecuencia.
create or replace function _renumber_pieces(p_pub_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  -- 1) remapear comentarios fijados a piezas, usando el orden actual de idx
  with m as (
    select idx as old_idx, row_number() over (order by idx) as new_idx
    from pieces where publication_id = p_pub_id
  )
  update comments c set piece_idx = m.new_idx
  from m
  where c.publication_id = p_pub_id
    and c.piece_idx = m.old_idx
    and m.old_idx <> m.new_idx;

  -- 2) reasignar idx de las piezas por delete+reinsert (evita choques con
  --    la unique(publication_id, idx) y el check idx between 1 and 6)
  drop table if exists _tmp_renum;
  create temp table _tmp_renum on commit drop as
    select row_number() over (order by idx) as new_idx,
           text, reference, preview_url, drive_link, qa
    from pieces where publication_id = p_pub_id;

  delete from pieces where publication_id = p_pub_id;

  insert into pieces (publication_id, idx, text, reference, preview_url, drive_link, qa)
    select p_pub_id, new_idx, text, reference, preview_url, drive_link, qa
    from _tmp_renum order by new_idx;

  drop table if exists _tmp_renum;
end $$;

-- El helper es interno: solo lo usan funciones security-definer y el arreglo one-time.
revoke execute on function _renumber_pieces(uuid) from public;

-- api_delete_piece: borra la pieza, pasa sus comentarios a "General" y
-- reordena las restantes a 1..N.
create or replace function api_delete_piece(p_token text, p_pub_id uuid, p_idx int)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform _require_team(p_token);
  delete from pieces where publication_id = p_pub_id and idx = p_idx;
  -- los comentarios de la pieza borrada pasan a generales (no quedan colgados)
  update comments set piece_idx = null where publication_id = p_pub_id and piece_idx = p_idx;
  -- reordenar las piezas que quedaron
  perform _renumber_pieces(p_pub_id);
end $$;

revoke execute on function api_delete_piece(text, uuid, int) from public;
grant execute on function api_delete_piece(text, uuid, int) to anon, authenticated;

-- ---------- Arreglo one-time de datos ya rotos ----------
-- Reordena toda publicación cuyas piezas no empiecen en 1 o no sean contiguas.
do $$
declare r record;
begin
  for r in (
    select publication_id
    from pieces
    group by publication_id
    having min(idx) <> 1 or max(idx) <> count(*)
  ) loop
    perform _renumber_pieces(r.publication_id);
  end loop;
end $$;

select 'MIGRACION V19 OK' as resultado;
