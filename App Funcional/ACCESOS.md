# Accesos · Sistema de Planificaciones Mensuales (v2)

## App online
https://planificaciones-krabe.netlify.app

## Equipo Krab-e → Login con Google
Cada miembro entra con **"Entrar con Google · Equipo"** usando su cuenta @krab-e.com.
Doble candado: (1) solo cuentas de la organización krab-e.com pueden autenticarse, y
(2) además el email tiene que estar dado de alta en la app: **Clientes → Gestionar equipo**
(email + nombre; el nombre define su @mención y firma sus comentarios).

Alta actual: erick@krab-e.com (admin).

## Token del equipo — DESACTIVADO (13 jul 2026, decisión de seguridad)
El acceso por token del equipo está apagado: Google es la única puerta del equipo.
Si alguna vez Google fallara y se necesita el acceso de emergencia, en Supabase → SQL Editor:
```sql
update shares set active = true where role = 'equipo';
select token from shares where role = 'equipo';  -- este token se pega en el login
```
(Y volver a apagarlo después: `update shares set active = false where role = 'equipo';`)

## Endurecimientos aplicados (13 jul 2026)
- Subida de imágenes al bucket: solo miembros autenticados con Google (se eliminó la subida anónima).
- Token de respaldo del equipo desactivado.
- Pendiente del lado de la agencia: 2FA obligatorio en Workspace (ideal passkeys), 2FA en las cuentas de Supabase y Netlify.

## Clientes → link directo (sin cuenta Google)
Cada cliente entra con su link (tarjeta del cliente → "Compartir con cliente" → Copiar).
Link de Aditi: en la app o en versiones anteriores de este archivo.

## Pendientes y menciones
- Pestaña **Pendientes**: a cada miembro le muestra qué publicaciones esperan su acción,
  feedback nuevo del cliente y dónde lo mencionaron. Al cliente: qué espera su aprobación.
- Mencionar: escribir **@primernombre** (ej: @erick) en un comentario.
- Abrir una publicación la marca como vista para vos.

## Infraestructura
- Base de datos + Auth: Supabase → proyecto "planificaciones-krabe" (cuenta de Erick)
- Hosting: Netlify → proyecto "planificaciones-krabe" (cuenta de Erick)
- OAuth Google: Google Cloud → proyecto "planificaciones-krabe" (org krab-e.com)
  - Cliente OAuth: "Supabase Planificaciones" · el secret vive solo en Supabase (Auth → Providers → Google)
- Actualizar la app: Netlify → Deploys → arrastrar el site.zip nuevo.

## Notas
- Si el login con Google da "OAuth state has expired": reintentar el flujo de corrido, sin demoras entre el botón y la selección de cuenta.
- Dar de baja a un miembro: Gestionar equipo → apagar su toggle (no borra su historial).
- Plan gratis de Supabase: se pausa tras 7 días sin uso; se reactiva con un click en su dashboard.
