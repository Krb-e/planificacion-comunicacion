-- ============================================================
-- Cargar el webhook de Slack de cada cuenta (canal propio)
-- Pegá la URL del webhook de cada canal entre las comillas ''.
-- Dejá vacío el que todavía no tengas; podés correrlo las veces que quieras.
-- (Krab-e y KrabStudio quedan afuera a propósito.)
-- ============================================================
update clients set slack_webhook='' where name = 'Aditi Consulting';
update clients set slack_webhook='' where name = 'Colombraro';
update clients set slack_webhook='' where name = 'El Rey Ferretero';
update clients set slack_webhook='' where name = 'Garcon Garcia';
update clients set slack_webhook='' where name = 'Goalty';
update clients set slack_webhook='' where name = 'Los Prados';
update clients set slack_webhook='' where name = 'Multienvase';
update clients set slack_webhook='' where name = 'Riera Golf';
update clients set slack_webhook='' where name = 'Tejedurías Textiles';

-- verificación: muestra qué cuentas ya tienen webhook (sin exponer la URL)
select name, (coalesce(slack_webhook,'') <> '') as tiene_webhook
from clients
where name not in ('Krab-e','KrabStudio')
order by name;
