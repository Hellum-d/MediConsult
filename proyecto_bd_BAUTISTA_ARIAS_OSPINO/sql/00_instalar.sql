-- 00_instalar.sql: crea el proyecto completo en la base actual.
-- Uso (desde la carpeta sql/):
--     psql -U postgres -h localhost -d nombre_base -f 00_instalar.sql
-- Opcional: -v app_password='clave' define la contraseña del rol de aplicación.
\set ON_ERROR_STOP on
\encoding UTF8
\i 01_esquemas.sql
\i 02_tablas.sql
\i 03_datos.sql
\i 04_vistas.sql
\i 05_programacion.sql
\i 06_seguridad.sql
\i 07_indices.sql
\i 03_validacion_datos.sql
