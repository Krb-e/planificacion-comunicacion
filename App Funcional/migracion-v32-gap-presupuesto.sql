-- ============================================================
-- MIGRACION V32 - (10 nov 2026)
-- Margen flexible de +4 piezas sobre el 100% antes de avisar "excedido".
--  - Al tocar el 100% exacto: avisa "al 100%" (una vez).
--  - De 100%+1 a 100%+4: zona flexible, NO avisa.
--  - A partir de 100%+5: avisa "excedido", una vez por cada pieza nueva por encima.
-- Aplica a posteos y a historias por igual (gap = 4).
-- ============================================================
create or replace function _budget_eval(p_plan_id uuid, p_kind text, p_lbl text,
                                        p_planned int, p_bud int, p_hook text, p_label text)
returns void language plpgsql security definer set search_path = public as $$
declare last int; gap int := 4;
begin
  if p_bud is null or p_bud <= 0 then return; end if;
  select last_count into last from budget_alerts where plan_id = p_plan_id and kind = p_kind;
  if last is null then last := 0; end if;

  -- por debajo del presupuesto: resetear para poder volver a avisar
  if p_planned < p_bud then
    if last <> 0 then
      insert into budget_alerts(plan_id, kind, last_count) values (p_plan_id, p_kind, 0)
        on conflict (plan_id, kind) do update set last_count = 0, updated_at = now();
    end if;
    return;
  end if;

  -- 100% exacto: avisar una sola vez
  if p_planned = p_bud then
    if last < p_bud then
      perform _slack_to(p_hook, ':warning: *' || p_label || '*  ·  ' || p_lbl || ' al *100%* (' || p_planned || '/' || p_bud || ')');
      insert into budget_alerts(plan_id, kind, last_count) values (p_plan_id, p_kind, p_bud)
        on conflict (plan_id, kind) do update set last_count = p_bud, updated_at = now();
    end if;
    return;
  end if;

  -- zona flexible (100%+1 .. 100%+gap): sin alerta, pero marcamos que pasamos el 100%
  if p_planned <= p_bud + gap then
    if last < p_bud then
      insert into budget_alerts(plan_id, kind, last_count) values (p_plan_id, p_kind, p_bud)
        on conflict (plan_id, kind) do update set last_count = p_bud, updated_at = now();
    end if;
    return;
  end if;

  -- superado el margen (>= 100%+gap+1): avisar excedido por cada pieza nueva
  if p_planned > last then
    perform _slack_to(p_hook, ':rotating_light: *' || p_label || '*  ·  ' || p_lbl
      || ': se superó el margen de +' || gap || ' — ' || p_planned
      || ' sobre un presupuesto de ' || p_bud || ' (+' || (p_planned - p_bud) || ')');
    insert into budget_alerts(plan_id, kind, last_count) values (p_plan_id, p_kind, p_planned)
      on conflict (plan_id, kind) do update set last_count = p_planned, updated_at = now();
  end if;
end $$;

select 'MIGRACION V32 OK' as resultado;
