-- =====================================================================
-- verificar_proyecto.sql
-- Bases de Datos - Proyecto de aula - Universidad Popular del Cesar
-- Docente: Roberto Enrique Quiroz Moscarella
--
-- Revisa AUTOMATICAMENTE los requisitos minimos de la base de datos del
-- proyecto. Solo LEE el catalogo y cuenta filas: no modifica nada.
--
-- Como ejecutarlo (conectado a la base del proyecto, con el usuario
-- dueno de las tablas o un superusuario):
--     psql -U usuario -d nombre_de_su_base -f verificar_proyecto.sql
--
-- Resultado: una fila por criterio con estado OK, FALTA, REVISAR o INFO.
--   OK       cumple el minimo.
--   FALTA    no cumple: debe corregirse antes de la entrega.
--   REVISAR  recomendacion: no resta puntos automaticamente, pero el
--            docente puede preguntar por ella en la sustentacion.
--   INFO     dato informativo (elementos opcionales).
-- Los minimos se pueden ajustar en las lineas \set de abajo.
-- =====================================================================
\set ON_ERROR_STOP off
\pset pager off
\pset null '-'
\set min_tablas 10
\set min_fk 12
\set min_check 8
\set min_unique 3
\set min_vistas 5
\set min_funciones 4
\set min_triggers 2
\set min_roles 3
\set min_indices 4
\set min_filas 500

SELECT current_database() AS base_verificada;

SET client_min_messages = warning;
DROP TABLE IF EXISTS pg_temp.verif;
RESET client_min_messages;
CREATE TEMP TABLE verif AS
WITH
tablas AS (
    SELECT c.oid, n.nspname, c.relname
    FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'app' AND c.relkind IN ('r', 'p') AND NOT c.relispartition),
filas AS (
    SELECT t.relname,
           (xpath('/row/c/text()', query_to_xml(format('SELECT count(*) AS c FROM %I.%I', t.nspname, t.relname), false, true, '')))[1]::text::bigint AS n
    FROM tablas t),
filas_audit AS (
    SELECT (xpath('/row/c/text()', query_to_xml(format('SELECT count(*) AS c FROM %I.%I', n.nspname, c.relname), false, true, '')))[1]::text::bigint AS n
    FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'audit' AND c.relkind IN ('r', 'p')),
fks AS (
    SELECT f.* FROM pg_constraint f JOIN tablas t ON t.oid = f.conrelid WHERE f.contype = 'f'),
roles_db AS (
    -- roles (del clúster) que tienen algun privilegio sobre los esquemas o tablas del proyecto
    SELECT DISTINCT a.grantee
    FROM (SELECT n.nspacl AS acl FROM pg_namespace n WHERE n.nspname IN ('app', 'staging', 'audit', 'reportes')
          UNION ALL
          SELECT c.relacl FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname IN ('app', 'staging', 'audit', 'reportes')) x,
         LATERAL aclexplode(x.acl) a
    WHERE a.grantee <> 0),
cons AS (
    SELECT k.oid, k.conname, k.contype FROM pg_constraint k JOIN tablas t ON t.oid = k.conrelid WHERE k.contype IN ('p', 'f', 'u', 'c')),
r (n, area, criterio, tipo, minimo, encontrado) AS (VALUES
 (1,  'Estructura',   'Esquemas app, staging, audit y reportes', 'min', 4, (SELECT count(*) FROM pg_namespace WHERE nspname IN ('app', 'staging', 'audit', 'reportes'))::numeric),
 (2,  'Estructura',   'Tablas en el esquema app', 'min', :min_tablas, (SELECT count(*) FROM tablas)::numeric),
 (3,  'Estructura',   'Tablas de app sin llave primaria', 'cero', 0, (SELECT count(*) FROM tablas t WHERE NOT EXISTS (SELECT 1 FROM pg_constraint p WHERE p.conrelid = t.oid AND p.contype = 'p'))::numeric),
 (4,  'Estructura',   'Relaciones (llaves foraneas) en app', 'min', :min_fk, (SELECT count(*) FROM fks)::numeric),
 (5,  'Estructura',   'Relaciones N:M resueltas (llave primaria compuesta solo por llaves foraneas)', 'min', 1,
      (SELECT count(*) FROM tablas t JOIN pg_constraint p ON p.conrelid = t.oid AND p.contype = 'p'
       WHERE cardinality(p.conkey) >= 2
         AND NOT EXISTS (SELECT 1 FROM unnest(p.conkey) AS k (a)
                         WHERE k.a <> ALL (SELECT unnest(f.conkey) FROM pg_constraint f WHERE f.conrelid = t.oid AND f.contype = 'f')))::numeric),
 (6,  'Reglas',       'Restricciones CHECK', 'min', :min_check, (SELECT count(*) FROM cons WHERE contype = 'c')::numeric),
 (7,  'Reglas',       'Restricciones UNIQUE', 'min', :min_unique, (SELECT count(*) FROM cons WHERE contype = 'u')::numeric),
 (8,  'Reglas',       'Listas cerradas de valores (CHECK ... IN)', 'min', 2, (SELECT count(*) FROM cons WHERE contype = 'c' AND pg_get_constraintdef(oid) LIKE '%= ANY%')::numeric),
 (9,  'Convencion',   'Restricciones sin el prefijo pk_, fk_, uq_ o ck_', 'cero', 0,
      (SELECT count(*) FROM cons WHERE (contype = 'p' AND conname !~ '^pk_') OR (contype = 'f' AND conname !~ '^fk_') OR (contype = 'u' AND conname !~ '^uq_') OR (contype = 'c' AND conname !~ '^ck_'))::numeric),
 (10, 'Convencion',   'Tablas o columnas con mayusculas o espacios en el nombre', 'cero', 0,
      (SELECT count(*) FROM (SELECT relname::text AS nombre FROM tablas UNION ALL SELECT a.attname::text FROM pg_attribute a JOIN tablas t ON t.oid = a.attrelid WHERE a.attnum > 0 AND NOT a.attisdropped) x WHERE nombre ~ '[A-Z ]')::numeric),
 (11, 'Convencion',   'Tablas de app sin COMMENT', 'cero', 0, (SELECT count(*) FROM tablas t WHERE obj_description(t.oid, 'pg_class') IS NULL)::numeric),
 (12, 'Datos',        'Tablas de app vacias', 'cero', 0, (SELECT count(*) FROM filas WHERE n = 0)::numeric),
 (13, 'Datos',        'Filas en total en app', 'min', :min_filas, (SELECT COALESCE(sum(n), 0) FROM filas)::numeric),
 (14, 'Datos',        'Tablas con 100 filas o mas', 'min', 2, (SELECT count(*) FROM filas WHERE n >= 100)::numeric),
 (15, 'Informes',     'Vistas en el esquema reportes', 'min', :min_vistas, (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'reportes' AND c.relkind IN ('v', 'm'))::numeric),
 (16, 'Programacion', 'Funciones y procedimientos propios (app, reportes, audit)', 'min', :min_funciones, (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname IN ('app', 'reportes', 'audit') AND p.prokind IN ('f', 'p'))::numeric),
 (17, 'Programacion', 'Funciones o procedimientos escritos en PL/pgSQL', 'min', 2, (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace JOIN pg_language l ON l.oid = p.prolang WHERE n.nspname IN ('app', 'reportes', 'audit') AND p.prokind IN ('f', 'p') AND l.lanname = 'plpgsql')::numeric),
 (18, 'Programacion', 'Disparadores (triggers) propios en app', 'min', :min_triggers, (SELECT count(*) FROM pg_trigger g JOIN tablas t ON t.oid = g.tgrelid WHERE NOT g.tgisinternal)::numeric),
 (19, 'Auditoria',    'Tablas en el esquema audit', 'min', 1, (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'audit' AND c.relkind IN ('r', 'p'))::numeric),
 (20, 'Auditoria',    'Filas registradas en audit', 'min', 1, (SELECT COALESCE(sum(n), 0) FROM filas_audit)::numeric),
 (21, 'Seguridad',    'Roles de grupo (NOLOGIN) con privilegios en el proyecto', 'min', :min_roles, (SELECT count(*) FROM pg_roles r WHERE NOT r.rolcanlogin AND r.oid IN (SELECT grantee FROM roles_db))::numeric),
 (22, 'Seguridad',    'Rol de la aplicacion (LOGIN, sin superusuario) con privilegios en el proyecto', 'min', 1, (SELECT count(*) FROM pg_roles r WHERE r.rolcanlogin AND NOT r.rolsuper AND r.oid IN (SELECT grantee FROM roles_db))::numeric),
 (23, 'Seguridad',    'Tablas de app con privilegios otorgados a PUBLIC', 'cero', 0, (SELECT count(*) FROM tablas t JOIN pg_class c ON c.oid = t.oid WHERE EXISTS (SELECT 1 FROM aclexplode(c.relacl) a WHERE a.grantee = 0))::numeric),
 (24, 'Rendimiento',  'Indices adicionales (que no sean de llave primaria ni unica)', 'min', :min_indices, (SELECT count(*) FROM pg_index i JOIN tablas t ON t.oid = i.indrelid WHERE NOT i.indisprimary AND NOT i.indisunique)::numeric),
 (25, 'Rendimiento',  'Llaves foraneas sin indice que empiece por su columna', 'aviso', 0, (SELECT count(*) FROM fks f WHERE NOT EXISTS (SELECT 1 FROM pg_index i WHERE i.indrelid = f.conrelid AND i.indkey[0] = f.conkey[1]))::numeric),
 (26, 'Opcional',     'Tablas particionadas', 'info', 0, (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'app' AND c.relkind = 'p')::numeric),
 (27, 'Opcional',     'Llaves foraneas con ON DELETE CASCADE (deben estar justificadas)', 'info', 0, (SELECT count(*) FROM fks WHERE confdeltype = 'c')::numeric)
)
SELECT n, area, criterio,
       CASE tipo WHEN 'min' THEN '>= ' || minimo WHEN 'cero' THEN '0' WHEN 'aviso' THEN '0 (recomendado)' ELSE '-' END AS esperado,
       encontrado,
       CASE tipo WHEN 'min'   THEN CASE WHEN encontrado >= minimo THEN 'OK' ELSE 'FALTA' END
                 WHEN 'cero'  THEN CASE WHEN encontrado = 0 THEN 'OK' ELSE 'FALTA' END
                 WHEN 'aviso' THEN CASE WHEN encontrado = 0 THEN 'OK' ELSE 'REVISAR' END
                 ELSE 'INFO' END AS estado
FROM r;

SELECT n AS "#", area, criterio, esperado, encontrado, estado FROM verif ORDER BY n;
SELECT estado, count(*) AS criterios FROM verif GROUP BY estado ORDER BY estado;
SELECT CASE WHEN count(*) FILTER (WHERE estado = 'FALTA') = 0
            THEN 'RESULTADO: CUMPLE los requisitos minimos automaticos'
            ELSE 'RESULTADO: NO CUMPLE. Corrija los criterios en estado FALTA' END AS resultado
FROM verif;
