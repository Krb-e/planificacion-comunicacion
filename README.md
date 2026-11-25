# Planificaciones Mensuales · Krab-e

Sistema para planificar contenidos mensuales de clientes: espacio de trabajo para community managers y diseñadores, con revisión y feedback del cliente.

## Stack
- **Frontend:** una sola página `web/index.html` (HTML/CSS/JS inline, sin build), supabase-js por CDN.
- **Backend:** Supabase (Postgres), proyecto `asxxonwmtwdyutfwnzjd` en la organización Krab-e. RLS activado sin policies abiertas; todo el acceso pasa por funciones `api_*` (SECURITY DEFINER) validadas por token de share. El equipo entra con Google OAuth (@krab-e.com).
- **Hosting:** Vercel, conectado a este repo (deploy automático al pushear a la rama de producción). Headers y cache en `vercel.json`.
- **IA (opcional):** Edge Function `edge-generate-plan.ts` (deshabilitada en la UI actual).

## Estructura
- `web/index.html` — la app. Es lo único que Vercel publica (`outputDirectory`).
- `App Funcional/schema.sql` — esquema base.
- `App Funcional/migracion-v*.sql` — migraciones incrementales (en orden).
- `vercel.json`, `web/version.json` — headers de seguridad, cache y versionado del build.
- `App Funcional/*.md` — documentación técnica, deploy, accesos, auditorías, runbook.
- `App Funcional/*.pdf` — manuales de equipo y guía del cliente.
- `build_manual.py` — generador de los PDFs.

## Convenciones
- Toda la lógica de datos vive en funciones `api_*`; nunca tablas directas desde el front.
- Las migraciones se aplican en orden por número de versión.
- El marcador de build vive en `window.KE_BUILD` dentro de `web/index.html` y en `web/version.json`. Se suben juntos.
- Los links de cliente se arman con `location.origin`, así que **el dominio del sitio no se cambia sin dejar un redirect**: si cambia, se rompen los links ya enviados.

> Nota: los zips de versiones, los backups y los archivos con datos reales de clientes quedan fuera del repo a propósito (ver `.gitignore`).
> 
