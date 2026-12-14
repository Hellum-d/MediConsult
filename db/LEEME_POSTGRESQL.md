# CLINEX con PostgreSQL 18 (base del proyecto de aula)

La aplicación usa la base del proyecto (`proyecto_bd_BAUTISTA_ARIAS_OSPINO`):

| Lo que usa la app | Dónde está |
|---|---|
| Pacientes, médicos, especialidades, consultorios, citas | Esquema `app` del proyecto (sin cambios) |
| Usuarios y login, historial y alergias, estado del médico, solicitudes de cita, diagnóstico IA, historia clínica, órdenes, remisiones, consultas especializadas, altas, autodiagnóstico | Esquema `clinica` (`db/clinica_app.sql`) |

La app se conecta con `rol_app_clinex`, el rol de aplicación del proyecto (nunca con `postgres`).
El esquema `app` no se modifica, así que el verificador sigue en CUMPLE.

## Instalación (una vez)

En pgAdmin, sobre la base `clinex`, abre **Tools → PSQL Tool** y ejecuta una línea a la vez:

```
\cd 'C:/Users/Hewlett-Packard/Desktop/Proyecto_Aula/proyecto_bd_BAUTISTA_ARIAS_OSPINO/sql'
\i 00_instalar.sql
\i 'C:/Users/Hewlett-Packard/Desktop/Proyecto_Aula/repo_mediconsult/db/clinica_app.sql'
```

Si la base `clinex` ya tiene el proyecto instalado, basta la última línea.
Si vuelves a correr `00_instalar.sql`, vuelve a correr también `clinica_app.sql`.

## Conexión

Por defecto: `jdbc:postgresql://localhost:5432/clinex`, usuario `rol_app_clinex`,
clave `EJEMPLO_cambiar_esta_clave` (la que deja el proyecto si no se le pasa `-v app_password`).
Para otra clave u otra base, define variables de entorno y vuelve a abrir la app:

```
setx PG_PASSWORD "la_clave"
setx PG_URL "jdbc:postgresql://localhost:5432/otra_base"
```

## Usuarios iniciales

`admin` / `admin123` y `medico` / `medico123`.

## Diferencias con la versión MySQL

- Al registrar un paciente se piden además **documento** y **sexo**; al registrar un médico,
  **documento** y **registro médico** (la base del proyecto los exige y no deja repetirlos).
- El consultorio de cada cita se asigna solo (el primero libre a esa hora).
- Las reglas del proyecto siguen activas: una cita futura no se puede marcar como completada,
  una cita terminada no se reabre, y una hora ya usada por el médico no se reutiliza aunque la
  cita se haya cancelado.
- Dar de baja pacientes o médicos los deja inactivos; no se borran.
- Los datos de la base MySQL anterior no se copian: la app arranca con los 220 pacientes,
  30 médicos y 320 citas del proyecto.
