-- ============================================================
-- MIGRACIÓN V18 · (1 sep 2026)
-- Mover una publicación a otro mes: la re-asigna al plan del mes destino
-- (lo crea si no existe) y ajusta la fecha (mantiene el día si cabe, si no
-- usa el último día del mes destino).
-- ============================================================
create or replace function api_move_publication(p_token text, p_pub_id uuid, p_year int, p_month int)
returns void language plpgsql security definer set search_path = public as $$
declare cli uuid; d date; newplan uuid; dd int; lastd int;
begin
  perform _require_team(p_token);
  select pl.client_id, pb.date into cli, d
  from publications pb join plans pl on pl.id = pb.plan_id where pb.id = p_pub_id;
  if cli is null then raise exception 'PUBLICACION_NO_EXISTE'; end if;

  -- plan destino (crear si no existe)
  insert into plans (client_id, year, month) values (cli, p_year, p_month)
    on conflict (client_id, year, month) do update set year = excluded.year
    returning id into newplan;
  if newplan is null then
    select id into newplan from plans where client_id = cli and year = p_year and month = p_month;
  end if;

  -- día válido en el mes destino
  lastd := extract(day from (make_date(p_year, p_month, 1) + interval '1 month' - interval '1 day'))::int;
  dd := least(extract(day from d)::int, lastd);

  update publications set plan_id = newplan, date = make_date(p_year, p_month, dd) where id = p_pub_id;
end $$;

grant execute on function api_move_publication(text, uuid, int, int) to anon, authenticated;

select 'MIGRACION V18 OK' as resultado;
