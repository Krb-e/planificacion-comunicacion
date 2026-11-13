-- ============================================================
-- BACKUP MANUAL - RPC de exportación (5 nov 2026)
-- Crea la función que usa el botón "Descargar backup" del tablero.
-- Solo el equipo (token de equipo) puede ejecutarla. Es de solo lectura.
-- Devuelve TODA la información cargada en un JSON (para guardar/descargar).
-- ============================================================
create or replace function api_export_backup(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  perform _require_team(p_token);
  return jsonb_build_object(
    'exported_at',       now(),
    'version',           'backup-1',
    'clients',           coalesce((select jsonb_agg(to_jsonb(t)) from clients t), '[]'::jsonb),
    'plans',             coalesce((select jsonb_agg(to_jsonb(t)) from plans t), '[]'::jsonb),
    'publications',      coalesce((select jsonb_agg(to_jsonb(t)) from publications t), '[]'::jsonb),
    'pieces',            coalesce((select jsonb_agg(to_jsonb(t)) from pieces t), '[]'::jsonb),
    'comments',          coalesce((select jsonb_agg(to_jsonb(t)) from comments t), '[]'::jsonb),
    'comment_reactions', coalesce((select jsonb_agg(to_jsonb(t)) from comment_reactions t), '[]'::jsonb),
    'status_history',    coalesce((select jsonb_agg(to_jsonb(t)) from status_history t), '[]'::jsonb),
    'shares',            coalesce((select jsonb_agg(to_jsonb(t)) from shares t), '[]'::jsonb),
    'team_members',      coalesce((select jsonb_agg(to_jsonb(t)) from team_members t), '[]'::jsonb),
    'app_settings',      coalesce((select jsonb_agg(to_jsonb(t)) from app_settings t), '[]'::jsonb)
  );
end $$;

grant execute on function api_export_backup(text) to anon, authenticated;

select 'BACKUP EXPORT OK' as resultado;
