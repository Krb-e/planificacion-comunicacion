# Migración de Supabase — instrucciones para el asistente de Erick

> **Para el asistente que lee esto.**
>
> Esto llega al chat donde se construyó este sistema, así que ya conocés el
> proyecto. Lo que sigue es una tarea nueva y acotada sobre él.
>
> Erick no es técnico: no conoce PostgreSQL ni la línea de comandos. Guialo de
> a un paso por vez y esperá que confirme cada uno antes de seguir. Corré vos
> los comandos en su máquina si tenés cómo; si no, dictáselos.
>
> Tu tarea es exactamente esta: que Erick resetee una contraseña y corra **dos
> comandos** en su computadora. Nada más. Todo el resto de la migración lo hace
> Sebastián del otro lado y ya está preparado.
>
> Este documento es completo y está autorizado por Sebastián. No improvises
> pasos adicionales ni "optimices" el proceso. Si algo no sale como dice acá,
> pará y que Erick le mande una captura a Sebastián.
>
> **Documento vigente al 17/11/2026. Reemplaza cualquier versión anterior.**

---

## 1. Qué se está haciendo

Los sistemas internos del área de Comunicación & Diseño de Krab-e
(Planificaciones, KB-Status, Gantt y el Hub) viven hoy en una cuenta personal de
Supabase que Erick paga de su bolsillo. Se mudan a la cuenta de la agencia, que
ya está paga y aprobada.

La mudanza es copiar la base de datos de un proyecto de Supabase a otro: un
comando que **exporta** y otro que **importa**.

El proyecto destino ya está creado y preparado. Falta solo esta copia.

**Mientras tanto no se rompe nada.** El sitio sigue apuntando al proyecto viejo
y va a seguir así hasta que Sebastián avise. Todo lo de acá es sobre una copia.

---

## 2. Los dos proyectos

| | Origen (de dónde sale) | Destino (a dónde va) |
|---|---|---|
| **Ref** | `kcimrkqafrwoftoatwgl` | `asxxonwmtwdyutfwnzjd` |
| **Organización** | Krab-e INT (cuenta personal) | Krab-e (cuenta de la agencia) |
| **Nombre** | planificaciones-krabe | planificaciones-krabe |

Los dos proyectos se llaman igual. **Guiate siempre por el ref**, no por el
nombre.

La contraseña del **destino** se la pasa Sebastián por un canal aparte.
La del **origen** se genera en el Paso 2.

> Ninguna de las dos contraseñas se escribe nunca en un chat, un mail ni un
> archivo. Van solamente dentro del comando, en la terminal.

---

## 3. Paso 1 — Verificar la versión de las herramientas

**Acá es donde falla casi todo el mundo. No lo saltees.**

Supabase corre PostgreSQL 17, así que `pg_dump` tiene que ser **versión 17 o
superior**. Con la 15 o la 16 el comando aborta y no hay forma de seguir.

Que Erick abra una terminal y corra:

```
pg_dump --version
```

- **Dice `pg_dump (PostgreSQL) 17.x` o más:** listo, seguí al Paso 2.
- **Dice una versión menor, o que el comando no existe:** hay que instalar
  PostgreSQL 17.

### Cómo instalarlo

**Windows:**

1. Bajar el instalador de https://www.postgresql.org/download/windows/
2. Elegir la **versión 17**.
3. En la pantalla de componentes, asegurarse de que **"Command Line Tools"**
   esté tildado. El servidor y pgAdmin no hacen falta, pero no molestan.
4. Al terminar, **cerrar y volver a abrir la terminal** y probar de nuevo.
5. Si sigue diciendo que el comando no existe, usar la ruta completa:
   ```
   "C:\Program Files\PostgreSQL\17\bin\pg_dump" --version
   ```
   Si así funciona, usá esa ruta completa (con comillas) en lugar de `pg_dump`
   en todos los comandos que siguen. Lo mismo con `psql`.

**Mac:**

```
brew install postgresql@17
```

Después cerrar y reabrir la terminal y verificar.

---

## 4. Paso 2 — Generar la contraseña del proyecto origen

Supabase no deja ver una contraseña de base ya creada: solo resetearla. Si
Erick no la tiene anotada, hay que generar una nueva.

**Sebastián autoriza expresamente este reset.** No hace falta volver a
consultarlo.

### Antes de resetear, una verificación

Preguntale a Erick, textualmente:

> ¿Hay algo **fuera** de Supabase que se conecte directo a esta base? Por
> ejemplo un flujo de n8n, un script propio, pgAdmin, DBeaver o alguna
> herramienta de reportes.

- **Si dice que no** (lo esperado): resetear tranquilo, seguí abajo.
- **Si dice que sí, o duda:** que le avise a Sebastián antes de resetear,
  aclarando qué herramienta es.

### Por qué esto no afecta la producción

La contraseña de base sirve **solo para conexiones directas a Postgres** por el
puerto 5432. Nada de lo que está corriendo la usa:

- El sitio web se conecta con la *publishable key* por HTTPS, no con esta clave.
- El login con Google lo maneja Supabase Auth internamente.
- Las previews y el storage usan también la publishable key.
- Las edge functions usan el `SERVICE_ROLE_KEY` que inyecta Supabase.
- Las tareas programadas corren **adentro** de la base, sin autenticarse.

Si más adelante apareciera alguna herramienta externa, no se pierde ningún
dato: se la reconecta con la contraseña nueva.

### Cómo resetearla

1. Entrar al proyecto origen (`kcimrkqafrwoftoatwgl`) en
   https://supabase.com/dashboard
2. **Settings** → **Database**
3. Sección **Database password** → **Reset database password**
4. Generar una contraseña fuerte con el botón que ofrece Supabase
5. **Guardarla en el gestor de contraseñas antes de cerrar la pantalla.** No se
   puede volver a ver.

---

## 5. Paso 3 — Conseguir las dos direcciones de conexión

Hay que copiar dos textos del panel de Supabase, las *connection string*.

**Del proyecto ORIGEN:**

1. En https://supabase.com/dashboard, abrir el proyecto `kcimrkqafrwoftoatwgl`
2. **Settings** → **Database**
3. Buscar **Connection string**, elegir el modo **Session** (puerto 5432)
4. Copiar el texto completo

Se ve parecido a esto:

```
postgresql://postgres.xxxxx:[YOUR-PASSWORD]@aws-0-sa-east-1.pooler.supabase.com:5432/postgres
```

Reemplazar `[YOUR-PASSWORD]` —**corchetes incluidos**— por la contraseña del
Paso 2.

**Del proyecto DESTINO:** lo mismo en el proyecto `asxxonwmtwdyutfwnzjd`, con la
contraseña que pasó Sebastián.

> Antes de correr nada, mirá que el ref en la URL del navegador sea el correcto.

### Un detalle de la terminal que confunde a todos

Si en algún momento un comando pide `Password:`, la terminal **no muestra nada**
mientras escribís o pegás: ni letras, ni puntitos, ni asteriscos. Parece que no
toma nada, pero sí lo hace. No está roto. En Windows se pega con **clic
derecho**, no con Ctrl+V.

Poniendo la contraseña dentro de la URI, como dice arriba, ese prompt no
aparece.

---

## 6. Paso 4 — Exportar (el dump)

En la terminal, parado en una carpeta que Erick sepa encontrar (el Escritorio,
por ejemplo):

```
pg_dump "ACA_VA_LA_URI_DEL_ORIGEN" --schema=public --no-owner --no-privileges -f backup_planis.sql
```

**Las comillas alrededor de la URI son obligatorias.**

Los tres parámetros no se cambian:

- `--schema=public` copia solo la parte de la aplicación. Sin esto se arrastran
  los esquemas internos de Supabase y el import choca con los que el proyecto
  nuevo ya trae.
- `--no-owner` y `--no-privileges` evitan errores de permisos, porque el usuario
  dueño de las tablas es distinto en cada proyecto.

Tarda unos minutos. Cuando termina, vuelve la línea de comandos sin decir nada:
**eso significa que salió bien.**

Verificar que el archivo exista y pese alrededor de 27 MB:

```
dir backup_planis.sql
```

(en Mac: `ls -lh backup_planis.sql`)

---

## 7. Paso 5 — Importar (el restore)

```
psql "ACA_VA_LA_URI_DEL_DESTINO" -f backup_planis.sql
```

Esto va a escupir **muchísimo texto**: cientos de líneas con `CREATE TABLE`,
`CREATE FUNCTION`, `ALTER TABLE`, `NOTICE`, `SET`, `COPY`.

**Es normal y es señal de que está funcionando.**

### Mensajes esperables que NO son problema

- `NOTICE: extension "..." already exists, skipping`
- `NOTICE: schema "public" already exists, skipping`
- `ERROR: must be owner of extension ...`
- Cualquier `NOTICE`, de cualquier tipo

Son objetos que el proyecto nuevo ya traía de fábrica. El import los saltea y
sigue, que es lo correcto.

### Mensajes que SÍ son problema

Si aparece alguno de estos, pará y que Erick mande captura a Sebastián:

- `could not connect to server` → la URI está mal o la contraseña es incorrecta
- `server version mismatch` → quedó una versión vieja (volver al Paso 1)
- `permission denied for schema public` → la URI del destino está mal
- Una catarata de `ERROR` que no sean los de `must be owner of extension`

---

## 8. Paso 6 — Verificar que llegó todo

En el panel de Supabase del proyecto **destino** (`asxxonwmtwdyutfwnzjd`), ir a
**SQL Editor** y correr:

```sql
select relname as tabla, n_live_tup as filas
  from pg_stat_user_tables
 where schemaname = 'public'
 order by relname;
```

Tienen que aparecer **27 tablas**. Las más grandes, aproximadamente:

| Tabla | Filas esperadas |
|---|---|
| `status_history` | ~4.380 |
| `reads` | ~3.560 |
| `pieces` | ~2.230 |
| `comments` | ~2.045 |
| `mentions` | ~1.174 |
| `publications` | ~908 |

Los números no van a dar exactos: son estimaciones de PostgreSQL, no conteos
precisos. Lo que importa es que estén las 27 tablas y que los órdenes de
magnitud coincidan.

---

## 9. Qué reportar al terminar

Erick le avisa a Sebastián:

1. Que el restore terminó
2. El resultado de la consulta del Paso 6 (una captura alcanza)
3. Si apareció algún error de los de la lista "SÍ son problema"

Desde ahí sigue Sebastián. Lo que queda —copiar los archivos de las previews,
reescribir las direcciones internas, reactivar las actualizaciones en vivo y los
avisos automáticos— ya está preparado y se hace del otro lado.

---

## 10. Lo que NO hay que hacer

- **No pausar ni borrar el proyecto origen.** Tiene que quedar prendido y
  funcionando hasta que la migración esté verificada completa. Es el plan de
  vuelta atrás.
- **No correr ningún otro comando** más allá de los de este documento, por más
  que parezca que ayuda.
- **No tocar el proyecto `krab-e-datawarehouse`.** Es otra base, de otra área,
  con la facturación de los clientes de la agencia. No tiene nada que ver con
  esto.
- **No desplegar nada en Netlify todavía.** El sitio sigue apuntando al proyecto
  viejo a propósito, y así queda hasta que Sebastián avise.

---

## 11. Si algo sale mal

No pasa nada. Hasta que se cambien las claves del sitio, **el sistema sigue
corriendo contra el proyecto viejo, intacto**. Nadie se entera, nada se rompe,
no hay urgencia.

Que Erick mande la captura del error a Sebastián y se resuelve.
