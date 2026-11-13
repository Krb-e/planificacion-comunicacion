-- ============================================================
-- MIGRACION V21 - (21 sep 2026)
-- Reordenar piezas dentro de una publicacion (carrusel / bateria de stories).
-- Recibe los IDs de las piezas en el nuevo orden y reasigna idx = 1..N,
-- remapeando comments.piece_idx para que los comentarios sigan a su pieza.
-- El feed preview, el carrusel/stories y el QA usan idx, asi que quedan
-- consistentes automaticamente.
-- ============================================================
create or replace function api_reorder_pieces(p_token text, p_pub_id uuid, p_ids uuid[])
returns void language plpgsql security definer set search_path = public as $$
declare cnt int;
begin
  perform _require_team(p_token);
  select count(*) into cnt from pieces where publication_id = p_pub_id;
  if cnt is null or cnt <> coalesce(array_length(p_ids,1),0) then
    raise exception 'ORDEN_INCOMPLETO';
  end if;
  if exists (select 1 from unnest(p_ids) x
             where not exists (select 1 from pieces pc where pc.id = x and pc.publication_id = p_pub_id)) then
    raise exception 'PIEZA_INVALIDA';
  end if;

  -- remapear comentarios fijados (old idx -> nueva posicion), antes de tocar las piezas
  with m as (
    select pc.idx as old_idx, ord.rn::int as new_idx
    from unnest(p_ids) with ordinality as ord(id, rn)
    join pieces pc on pc.id = ord.id
    where pc.publication_id = p_pub_id
  )
  update comments c set piece_idx = m.new_idx
  from m
  where c.publication_id = p_pub_id and c.piece_idx = m.old_idx and m.old_idx <> m.new_idx;

  -- reasignar idx via delete+reinsert (evita choques con unique/check)
  drop table if exists _tmp_reorder;
  create temp table _tmp_reorder on commit drop as
    select ord.rn::int as new_idx, pc.text, pc.reference, pc.preview_url, pc.drive_link, pc.qa, pc.is_video
    from unnest(p_ids) with ordinality as ord(id, rn)
    join pieces pc on pc.id = ord.id
    where pc.publication_id = p_pub_id;

  delete from pieces where publication_id = p_pub_id;

  insert into pieces (publication_id, idx, text, reference, preview_url, drive_link, qa, is_video)
    select p_pub_id, new_idx, text, reference, preview_url, drive_link, qa, is_video
    from _tmp_reorder order by new_idx;

  drop table if exists _tmp_reorder;
end $$;

revoke execute on function api_reorder_pieces(text, uuid, uuid[]) from public;
grant execute on function api_reorder_pieces(text, uuid, uuid[]) to anon, authenticated;

select 'MIGRACION V21 OK' as resultado;
