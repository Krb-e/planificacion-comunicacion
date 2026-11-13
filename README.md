# Planificaciones Mensuales · Krab-e

Sistema para planificar contenidos mensuales de clientes: espacio de trabajo para community managers y diseñadores, con revisión y feedback del cliente.

## Stack
- **Frontend:** una sola página `App Funcional/index.html` (HTML/CSS/JS inline, sin build), supabase-js por CDN.
- **Backend:** Supabase (Postgres). RLS activado sin policies abiertas; todo el acceso pasa por funciones `api_*` (SECURITY DEFINER) validadas por token de share. El equipo entra con Google OAuth (@krab-e.com).
- **Hosting:** Netlify (deploy arrastrando el `site_*.zip`). Headers en `App Funcional/_headers`.
- **IA (opcional):** Edge Function `edge-generate-plan.ts` (deshabilitada en la UI actual).

## Estructura
- `App Funcional/index.html` — la app.
- `App Funcional/schema.sql` — esquema base.
- `App Funcional/migracion-v*.sql` — migraciones incrementales (en orden).
- `App Funcional/_headers`, `version.json` — config de hosting / versionado del build.
- `App Funcional/*.md` — documentación técnica, deploy, accesos, auditorías, runbook.
- `App Funcional/*.pdf` — manuales de equipo y guía del cliente.
- `build_manual.py` — generador de los PDFs.

## Convenciones
- Toda la lógica de datos vive en funciones `api_*`; nunca tablas directas desde el front.
- Las migraciones se aplican en orden por número de versión.
- El marcador de build vive en `window.KE_BUILD` dentro de `index.html` y en `version.json`.

> Nota: los zips de versiones, los backups y los archivos con datos reales de clientes quedan fuera del repo a propósito (ver `.gitignore`).
