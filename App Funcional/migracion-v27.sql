-- ============================================================
-- MIGRACION V27 - (02 oct 2026)
-- Stickers de referencia en las piezas (se usan solo en STORIES
-- del lado del frontend). Son placeholders visuales de interaccion
-- de Instagram (link, preguntas, encuesta, mencion, ubicacion, etc.)
-- que el equipo posiciona sobre el preview 9:16 y el cliente ve como
-- referencia de "donde iria" cada cosa.
--  * pieces.stickers jsonb  -> [{id,type,x,y,label}]  (x,y normalizados 0..1)
--  * api_save_piece_stickers (equipo) -> guarda los stickers de una pieza
--  * api_pub_stickers -> devuelve los stickers por pieza de una publicacion
--    (cliente: solo su plan; token puntual: solo su publicacion)
-- ============================================================

alter table pieces add column if not exists stickers jsonb not null default '[]'::jsonb;

-- Guardar stickers de una pieza (solo equipo)
create or replace function api_save_piece_stickers(p_token text, p_piece_id uuid, p_stickers jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform _require_team(p_token);
  update pieces set stickers = coalesce(p_stickers, '[]'::jsonb) where id = p_piece_id;
end $$;
revoke all on function api_save_piece_stickers(text, uuid, jsonb) from public;
grant execute on function api_save_piece_stickers(text, uuid, jsonb) to anon, authenticated;

-- Leer stickers por pieza de una publicacion
create or replace function api_pub_stickers(p_token text, p_pub_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v record; res jsonb;
begin
  select * into v from _ctx(p_token);
  if v is null then raise exception 'ACCESO_DENEGADO'; end if;
  if v.role = 'cliente' then
    if not exists (select 1 from publications pb join plans pl on pl.id = pb.plan_id
                   where pb.id = p_pub_id and pl.client_id = v.client_id) then
      raise exception 'ACCESO_DENEGADO';
    end if;
    if _pub_scope(p_token) is not null and _pub_scope(p_token) <> p_pub_id then
      raise exception 'ACCESO_DENEGADO';
    end if;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
      'piece_id', pc.id, 'idx', pc.idx, 'stickers', coalesce(pc.stickers, '[]'::jsonb)) order by pc.idx), '[]'::jsonb)
    into res
  from pieces pc where pc.publication_id = p_pub_id;
  return res;
end $$;
revoke all on function api_pub_stickers(text, uuid) from public;
grant execute on function api_pub_stickers(text, uuid) to anon, authenticated;

select 'MIGRACION V27 OK' as resultado;
