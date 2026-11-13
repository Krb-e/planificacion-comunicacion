-- ============================================================
-- MIGRACIÓN V17 · (31 ago 2026)
-- Realtime de bajo riesgo (Broadcast): cuando algo cambia en un mes,
-- se emite un "ping" SIN datos por el canal plan:<plan_id>. El navegador que
-- mira ese mes lo recibe y vuelve a pedir los datos por las funciones seguras.
-- No se abre RLS: el dato sensible sigue viajando por las RPC.
-- Los triggers están envueltos en exception handler: si el realtime fallara,
-- nunca traba una escritura.
-- ============================================================
create or replace function _rt_plan_ping() returns trigger
language plpgsql security definer set search_path = public, realtime as $$
declare pid uuid;
begin
  begin
    if TG_TABLE_NAME = 'plans' then
      pid := case when TG_OP='DELETE' then OLD.id else NEW.id end;
    elsif TG_TABLE_NAME = 'publications' then
      pid := case when TG_OP='DELETE' then OLD.plan_id else NEW.plan_id end;
    elsif TG_TABLE_NAME = 'plan_comments' then
      pid := case when TG_OP='DELETE' then OLD.plan_id else NEW.plan_id end;
    else
      pid := (select pb.plan_id from publications pb
              where pb.id = case when TG_OP='DELETE' then OLD.publication_id else NEW.publication_id end);
    end if;
    if pid is not null then
      perform realtime.send(
        jsonb_build_object('at', extract(epoch from clock_timestamp())),
        'changed', 'plan:'||pid::text, false);
    end if;
  exception when others then null;  -- nunca romper la escritura por un problema de realtime
  end;
  return null;
end $$;

drop trigger if exists rt_plans on plans;
create trigger rt_plans after insert or update or delete on plans
  for each row execute function _rt_plan_ping();

drop trigger if exists rt_pubs on publications;
create trigger rt_pubs after insert or update or delete on publications
  for each row execute function _rt_plan_ping();

drop trigger if exists rt_comments on comments;
create trigger rt_comments after insert or update or delete on comments
  for each row execute function _rt_plan_ping();

drop trigger if exists rt_pieces on pieces;
create trigger rt_pieces after insert or update or delete on pieces
  for each row execute function _rt_plan_ping();

drop trigger if exists rt_plan_comments on plan_comments;
create trigger rt_plan_comments after insert or update or delete on plan_comments
  for each row execute function _rt_plan_ping();

select 'MIGRACION V17 OK' as resultado;
