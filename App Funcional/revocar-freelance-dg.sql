-- ============================================================
-- Revocar el acceso provisional de la DG freelance
-- Corré esto cuando quieras cortar el acceso (p. ej. el 23 oct).
-- Es reversible: para reactivar, cambiá false por true.
-- ============================================================
update shares
set active = false
where token = 'e546e77dd9376c0ee3cc96088f407989cf2b1adc37004a97c48fe6b04b1fc604';

-- verificación (debe devolver active = false)
select token, role, active
from shares
where token = 'e546e77dd9376c0ee3cc96088f407989cf2b1adc37004a97c48fe6b04b1fc604';
