# Subir a GitHub — instrucciones para el área de Data

Este zip es el código fuente del **Sistema de Planificaciones Mensuales (Krab-e)**, listo para versionar.
Ya trae `README.md` y `.gitignore` (excluye zips de versiones y datos reales de clientes). No contiene secretos.

## Recomendado: repositorio privado dentro de la organización de Krab-e
Así el repo es de la agencia (no de una persona) y se pueden dar accesos por rol.

1. En la organización de Krab-e en GitHub: **New repository**
   - Nombre sugerido: `planificaciones-krabe`
   - Visibilidad: **Private**
   - No inicializar con README (este zip ya lo trae).
2. Descomprimir este zip en una carpeta local.
3. Desde esa carpeta, subir el contenido. Con terminal:
   ```bash
   git init
   git add -A
   git commit -m "Importar Sistema de Planificaciones Mensuales (codigo v66 + documentacion)"
   git branch -M main
   git remote add origin https://github.com/<ORG-KRABE>/planificaciones-krabe.git
   git push -u origin main
   ```
   (O con GitHub Desktop: *Add existing repository* -> elegir la carpeta -> *Publish repository* -> Private.)

## Acceso para Erick (para que pushee los deploys por su cuenta)
Cuando Erick tenga su usuario de GitHub, agregarlo al repo con rol **Write** (o **Maintain**):
`Settings -> Collaborators and teams -> Add people` -> rol **Write/Maintain**.
Con eso Erick hace `git push` de los deploys sin depender de autorizacion por cambio.
Ideal: sumarlo como **miembro de la organizacion** para que su acceso no dependa de una cuenta personal.

## Que NO esta en el repo (a proposito)
- Los `site_v*.zip` (builds empaquetados para Netlify).
- `Traspaso-Planificaciones-Krabe.zip` y el Demo con datos reales de clientes.
- No hay claves/secretos: el `anon key` de Supabase es publico por diseno; el `service_role` y la API key de Gemini viven solo en Supabase.
