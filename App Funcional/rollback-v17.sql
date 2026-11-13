-- ROLLBACK de la migración V17 (realtime). Deja todo como antes.
drop trigger if exists rt_plans on plans;
drop trigger if exists rt_pubs on publications;
drop trigger if exists rt_comments on comments;
drop trigger if exists rt_pieces on pieces;
drop trigger if exists rt_plan_comments on plan_comments;
drop function if exists _rt_plan_ping();
select 'ROLLBACK V17 OK' as resultado;
