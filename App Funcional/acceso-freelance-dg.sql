-- ============================================================
-- ACCESO PROVISIONAL · DG FREELANCE (mail externo) · 05 oct 2026
-- Link de acceso de EQUIPO dedicado (todas las cuentas), revocable.
-- No usa Google ni mail de la organizacion: entra con el link.
-- ============================================================

-- 1) CREAR el acceso (token dedicado, todas las cuentas)
insert into shares (role, active, token, can_comment, see_internal, client_id)
values ('equipo', true,
        'e546e77dd9376c0ee3cc96088f407989cf2b1adc37004a97c48fe6b04b1fc604',
        true, true, null);

-- Confirmacion (sin exponer el token completo):
select role, active, (publication_id is null) as todas_las_cuentas, left(token,6) as prefijo
from shares
where token = 'e546e77dd9376c0ee3cc96088f407989cf2b1adc37004a97c48fe6b04b1fc604';

-- ============================================================
-- LINK para la DG freelance:
-- https://planificaciones-krabe.netlify.app/?acceso=e546e77dd9376c0ee3cc96088f407989cf2b1adc37004a97c48fe6b04b1fc604
-- ============================================================

-- 2) REVOCAR cuando termine el contrato (apaga el acceso al instante):
-- update shares set active = false
-- where token = 'e546e77dd9376c0ee3cc96088f407989cf2b1adc37004a97c48fe6b04b1fc604';
