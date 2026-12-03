-- =====================================================================
-- 99_pruebas.sql
-- Pruebas de programación (funciones, procedimiento, triggers, restricciones),
-- de transacciones (BEGIN/SAVEPOINT/COMMIT) y de roles (SET ROLE).
-- No se ejecuta desde 00_instalar.sql. Se corre con el dueño de la base:
--     psql -U postgres -d clinex -f 99_pruebas.sql > ../evidencias/pruebas_roles.txt 2>&1
-- Las pruebas no dejan datos: cada una se deshace al terminar.
-- Los errores que aparecen en la PARTE 4 (roles) son los esperados: demuestran permisos negados.
-- =====================================================================
\set ON_ERROR_STOP off
\pset pager off
\pset null '-'
\encoding UTF8

\echo '=================================================================='
\echo 'PARTE 1: funciones, procedimiento, triggers y restricciones'
\echo '=================================================================='

-- Tabla temporal donde se acumulan los resultados (esperado frente a obtenido).
SET client_min_messages = warning;
DROP TABLE IF EXISTS pg_temp.pruebas;
RESET client_min_messages;
CREATE TEMP TABLE pruebas (n SERIAL, prueba TEXT, esperado TEXT, obtenido TEXT, estado TEXT);

-- pg_temp.ejecutar: corre los pasos dentro de un sub-bloque (SAVEPOINT implícito), ejecuta
-- opcionalmente una consulta de comprobación y SIEMPRE deshace los cambios al final.
-- Devuelve el resultado de la consulta, 'sin error' o el mensaje del error ocurrido.
CREATE OR REPLACE FUNCTION pg_temp.ejecutar(p_pasos TEXT[], p_consulta TEXT DEFAULT NULL)
RETURNS TEXT
LANGUAGE plpgsql
AS $f$
DECLARE
    v_paso TEXT;
    v_res  TEXT;
BEGIN
    BEGIN
        FOREACH v_paso IN ARRAY p_pasos LOOP
            EXECUTE v_paso;
        END LOOP;
        IF p_consulta IS NOT NULL THEN
            EXECUTE p_consulta INTO v_res;
        END IF;
        RAISE EXCEPTION '__deshacer__';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM = '__deshacer__' THEN
            RETURN COALESCE(v_res, 'sin error');
        END IF;
        RETURN 'ERROR: ' || SQLERRM;
    END;
END;
$f$;

-- Sentencias de apoyo reutilizadas por varias pruebas.
\set cita_pasada   'INSERT INTO app.cita (id_paciente, id_medico, id_consultorio, fecha_hora, estado, motivo) VALUES (1, 1, 1, TIMESTAMP ''2020-01-15 10:00'', ''COMPLETADA'', ''Control de ensayo'')'
\set cita_futura   'INSERT INTO app.cita (id_paciente, id_medico, id_consultorio, fecha_hora, estado, motivo) VALUES (1, 1, 1, TIMESTAMP ''2099-01-01 08:00'', ''PROGRAMADA'', ''Control de ensayo'')'
-- CALL no admite subconsultas como argumento: se busca el id en una variable dentro de un bloque DO.
\set facturar_pasada 'DO $d$ DECLARE v_id INTEGER; BEGIN SELECT id_cita INTO v_id FROM app.cita WHERE fecha_hora = TIMESTAMP ''2020-01-15 10:00''; CALL app.pr_facturar_cita(v_id); END $d$'
\set facturar_futura 'DO $d$ DECLARE v_id INTEGER; BEGIN SELECT id_cita INTO v_id FROM app.cita WHERE fecha_hora = TIMESTAMP ''2099-01-01 08:00''; CALL app.pr_facturar_cita(v_id); END $d$'

-- Funciones.
INSERT INTO pruebas (prueba, esperado, obtenido) VALUES
('T01 fn_edad: el cumpleaños aún no llegó',  '35',   app.fn_edad(DATE '1990-05-10', DATE '2026-05-09')::text),
('T02 fn_edad: el cumpleaños ya llegó',      '36',   app.fn_edad(DATE '1990-05-10', DATE '2026-05-10')::text),
('T03 fn_total_factura coincide con el total guardado', 'true',
     (app.fn_total_factura(1) = (SELECT total FROM app.factura WHERE id_factura = 1))::text);

-- trg_cita_estado.
INSERT INTO pruebas (prueba, esperado, obtenido) VALUES
('T04 trg_cita_estado: una cita COMPLETADA no se reabre (error esperado)', 'ERROR: %estado final%',
     pg_temp.ejecutar(ARRAY[$s$UPDATE app.cita SET estado = 'PROGRAMADA'
                               WHERE id_cita = (SELECT min(id_cita) FROM app.cita WHERE estado = 'COMPLETADA')$s$])),
('T05 trg_cita_estado: no se completa una cita futura (error esperado)', 'ERROR: %fecha es futura%',
     pg_temp.ejecutar(ARRAY[:'cita_futura',
                            $s$UPDATE app.cita SET estado = 'COMPLETADA' WHERE fecha_hora = TIMESTAMP '2099-01-01 08:00'$s$])),
('T06 trg_cita_estado: PROGRAMADA -> CANCELADA sí se permite', 'CANCELADA',
     pg_temp.ejecutar(ARRAY[:'cita_futura',
                            $s$UPDATE app.cita SET estado = 'CANCELADA' WHERE fecha_hora = TIMESTAMP '2099-01-01 08:00'$s$],
                      $s$SELECT estado FROM app.cita WHERE fecha_hora = TIMESTAMP '2099-01-01 08:00'$s$));

-- trg_factura_bloquear y trg_detalle_total.
INSERT INTO pruebas (prueba, esperado, obtenido) VALUES
('T07 trg_factura_bloquear: una factura PAGADA no se modifica (error esperado)', 'ERROR: %no se modifica%',
     pg_temp.ejecutar(ARRAY[$s$UPDATE app.factura SET fecha_emision = fecha_emision
                               WHERE id_factura = (SELECT min(id_factura) FROM app.factura WHERE estado = 'PAGADA')$s$])),
('T08 trg_factura_bloquear: una factura PAGADA no se elimina (error esperado)', 'ERROR: %No se puede eliminar%',
     pg_temp.ejecutar(ARRAY[$s$DELETE FROM app.factura
                               WHERE id_factura = (SELECT min(id_factura) FROM app.factura WHERE estado = 'PAGADA')$s$])),
('T09 trg_detalle_total: agregar detalle recalcula el total de la factura EMITIDA', 'true',
     pg_temp.ejecutar(ARRAY[$s$INSERT INTO app.factura_detalle (id_factura, id_servicio, cantidad, valor_unitario)
                               VALUES ((SELECT min(id_factura) FROM app.factura WHERE estado = 'EMITIDA'),
                                       (SELECT max(id_servicio) FROM app.servicio), 2, 20000)$s$],
                      $s$SELECT (f.total = (SELECT sum(d.cantidad * d.valor_unitario) FROM app.factura_detalle d WHERE d.id_factura = f.id_factura)
                                 AND f.total >= 40000)::text
                         FROM app.factura f WHERE f.id_factura = (SELECT min(id_factura) FROM app.factura WHERE estado = 'EMITIDA')$s$)),
('T10 trg_detalle_total: no se agrega detalle a una factura PAGADA (error esperado)', 'ERROR: %no se modifica%',
     pg_temp.ejecutar(ARRAY[$s$INSERT INTO app.factura_detalle (id_factura, id_servicio, cantidad, valor_unitario)
                               VALUES ((SELECT min(id_factura) FROM app.factura WHERE estado = 'PAGADA'),
                                       (SELECT max(id_servicio) FROM app.servicio), 1, 20000)$s$]));

-- trg_prescripcion_stock.
INSERT INTO pruebas (prueba, esperado, obtenido) VALUES
('T11 trg_prescripcion_stock: recetar 5 unidades descuenta 5 del stock', '5',
     pg_temp.ejecutar(ARRAY[$s$CREATE TEMP TABLE _antes AS
                               SELECT stock FROM app.medicamento WHERE id_medicamento = (SELECT min(id_medicamento) FROM app.medicamento)$s$,
                            $s$INSERT INTO app.prescripcion (id_consulta, id_medicamento, dosis, cantidad, dias)
                               VALUES (1, (SELECT min(id_medicamento) FROM app.medicamento), 'Una tableta cada 8 horas', 5, 3)$s$],
                      $s$SELECT ((SELECT stock FROM _antes) - m.stock)::text FROM app.medicamento m
                         WHERE m.id_medicamento = (SELECT min(id_medicamento) FROM app.medicamento)$s$)),
('T12 trg_prescripcion_stock: stock insuficiente se rechaza (error esperado)', 'ERROR: %Stock insuficiente%',
     pg_temp.ejecutar(ARRAY[$s$INSERT INTO app.prescripcion (id_consulta, id_medicamento, dosis, cantidad, dias)
                               VALUES (1, (SELECT min(id_medicamento) FROM app.medicamento), 'Una tableta cada 8 horas', 999999, 3)$s$]));

-- Auditoría.
INSERT INTO pruebas (prueba, esperado, obtenido) VALUES
('T13 trg_paciente_auditar: un UPDATE deja un registro con valores antes y después', '1',
     pg_temp.ejecutar(ARRAY[$s$UPDATE app.paciente SET telefono = '3000000000' WHERE id_paciente = 2$s$],
                      $s$SELECT count(*)::text FROM audit.registro_auditoria
                         WHERE tabla = 'paciente' AND operacion = 'UPDATE' AND id_afectado = '2'
                           AND datos_nuevos ->> 'telefono' = '3000000000' AND datos_anteriores ->> 'telefono' <> '3000000000'$s$));

-- Restricciones.
INSERT INTO pruebas (prueba, esperado, obtenido) VALUES
('T14 ck_medicamento_precio: un precio negativo se rechaza (error esperado)', 'ERROR: %ck_medicamento_precio%',
     pg_temp.ejecutar(ARRAY[$s$INSERT INTO app.medicamento (nombre, presentacion, precio, stock) VALUES ('Medicamento de ensayo', 'Tableta', -5, 1)$s$])),
('T15 uq_paciente_documento: un documento repetido se rechaza (error esperado)', 'ERROR: %uq_paciente_documento%',
     pg_temp.ejecutar(ARRAY[$s$INSERT INTO app.paciente (tipo_documento, documento, nombres, apellidos, fecha_nacimiento, sexo)
                               SELECT tipo_documento, documento, 'Ensayo', 'Ensayo', fecha_nacimiento, sexo FROM app.paciente WHERE id_paciente = 1$s$])),
('T16 fk_cita_paciente (RESTRICT): no se borra un paciente con citas (error esperado)', 'ERROR: %fk_cita_paciente%',
     pg_temp.ejecutar(ARRAY[$s$DELETE FROM app.paciente WHERE id_paciente = 1$s$]));

-- Procedimiento pr_facturar_cita.
INSERT INTO pruebas (prueba, esperado, obtenido) VALUES
('T17 pr_facturar_cita: factura una cita completada con la tarifa de consulta general', '65000.00',
     pg_temp.ejecutar(ARRAY[:'cita_pasada', :'facturar_pasada'],
                      $s$SELECT f.total::text FROM app.factura f JOIN app.cita c ON c.id_cita = f.id_cita
                         WHERE c.fecha_hora = TIMESTAMP '2020-01-15 10:00'$s$)),
('T18 pr_facturar_cita: no factura dos veces la misma cita (error esperado)', 'ERROR: %ya fue facturada%',
     pg_temp.ejecutar(ARRAY[:'cita_pasada', :'facturar_pasada', :'facturar_pasada'])),
('T19 pr_facturar_cita: no factura una cita no completada (error esperado)', 'ERROR: %Solo se facturan citas COMPLETADAS%',
     pg_temp.ejecutar(ARRAY[:'cita_futura', :'facturar_futura'])),
('T20 pr_facturar_cita: una cita inexistente se rechaza (error esperado)', 'ERROR: %no existe%',
     pg_temp.ejecutar(ARRAY['CALL app.pr_facturar_cita(-1)']));

-- Atomicidad: una transacción que falla a la mitad no deja datos a medias.
CREATE TEMP TABLE _antes_facturas AS SELECT count(*) AS n FROM app.factura;
CREATE TEMP TABLE _antes_citas    AS SELECT count(*) AS n FROM app.cita;
INSERT INTO pruebas (prueba, esperado, obtenido) VALUES
('T21 transacción fallida: se factura una cita y luego falla una cita inexistente (error esperado)', 'ERROR: %no existe%',
     pg_temp.ejecutar(ARRAY[:'cita_pasada', :'facturar_pasada', 'CALL app.pr_facturar_cita(-1)']));
INSERT INTO pruebas (prueba, esperado, obtenido) VALUES
('T22 la transacción fallida no dejó facturas a medias (diferencia de filas)', '0',
     ((SELECT count(*) FROM app.factura) - (SELECT n FROM _antes_facturas))::text),
('T23 la transacción fallida no dejó la cita de ensayo (diferencia de filas)', '0',
     ((SELECT count(*) FROM app.cita) - (SELECT n FROM _antes_citas))::text);

UPDATE pruebas SET estado = CASE WHEN obtenido LIKE esperado THEN 'OK' ELSE 'FALLA' END;

SELECT n AS "#", prueba, esperado, obtenido, estado FROM pruebas ORDER BY n;
SELECT estado, count(*) AS pruebas FROM pruebas GROUP BY estado ORDER BY estado;

\echo '=================================================================='
\echo 'PARTE 2: transacción explícita con SAVEPOINT (BEGIN ... COMMIT)'
\echo 'Se inserta un consultorio, se intenta un duplicado, se vuelve al SAVEPOINT'
\echo 'y se confirma: queda UN solo consultorio de ensayo.'
\echo '=================================================================='
BEGIN;
INSERT INTO app.consultorio (codigo, piso, descripcion) VALUES ('T-99', 9, 'Consultorio de ensayo');
SAVEPOINT sp_duplicado;
INSERT INTO app.consultorio (codigo, piso, descripcion) VALUES ('T-99', 9, 'Duplicado de ensayo');   -- falla: uq_consultorio_codigo
ROLLBACK TO SAVEPOINT sp_duplicado;
SELECT count(*) AS consultorios_t99_esperado_1 FROM app.consultorio WHERE codigo = 'T-99';
COMMIT;
-- Limpieza: se elimina el consultorio de ensayo (esta tabla no está auditada).
DELETE FROM app.consultorio WHERE codigo = 'T-99';
SELECT count(*) AS consultorios_t99_tras_limpieza_esperado_0 FROM app.consultorio WHERE codigo = 'T-99';

\echo '=================================================================='
\echo 'PARTE 3: matriz de privilegios (S=SELECT, I=INSERT, U=UPDATE, D=DELETE)'
\echo '=================================================================='
SELECT r.rolname AS rol, n.nspname || '.' || c.relname AS objeto,
       concat_ws('',
           CASE WHEN has_table_privilege(r.oid, c.oid, 'SELECT') THEN 'S' END,
           CASE WHEN has_table_privilege(r.oid, c.oid, 'INSERT') THEN 'I' END,
           CASE WHEN has_any_column_privilege(r.oid, c.oid, 'UPDATE') THEN 'U' END,
           CASE WHEN has_table_privilege(r.oid, c.oid, 'DELETE') THEN 'D' END) AS permisos
FROM pg_roles r
CROSS JOIN pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE r.rolname IN ('rol_recepcion', 'rol_medico', 'rol_facturacion', 'rol_gerencia', 'rol_app_clinex')
  AND n.nspname IN ('app', 'reportes', 'audit')
  AND c.relkind IN ('r', 'v')
  AND (has_table_privilege(r.oid, c.oid, 'SELECT') OR has_table_privilege(r.oid, c.oid, 'INSERT')
       OR has_any_column_privilege(r.oid, c.oid, 'UPDATE') OR has_table_privilege(r.oid, c.oid, 'DELETE'))
ORDER BY r.rolname, objeto;

SELECT r.rolname AS rol,
       has_function_privilege(r.oid, 'app.pr_facturar_cita(integer, integer)', 'EXECUTE') AS puede_facturar_cita
FROM pg_roles r
WHERE r.rolname IN ('rol_recepcion', 'rol_medico', 'rol_facturacion', 'rol_gerencia', 'rol_app_clinex')
ORDER BY r.rolname;

\echo '=================================================================='
\echo 'PARTE 4: pruebas con SET ROLE. En cada rol: acciones PERMITIDAS y NEGADAS.'
\echo 'Las líneas "ERROR: permission denied..." son el resultado esperado de lo NEGADO.'
\echo '=================================================================='

\echo ''
\echo '----- rol_recepcion -----'
SET ROLE rol_recepcion;
\echo 'PERMITIDO: SELECT sobre app.paciente (esperado: 220 filas)'
SELECT count(*) AS pacientes FROM app.paciente;
\echo 'PERMITIDO: registrar un paciente (esperado: INSERT 0 1; se deshace)'
BEGIN;
INSERT INTO app.paciente (documento, nombres, apellidos, fecha_nacimiento, sexo)
VALUES ('999000111', 'Paciente', 'Ensayo', DATE '1990-01-01', 'F');
ROLLBACK;
\echo 'NEGADO: borrar pacientes (esperado: ERROR permission denied for table paciente)'
DELETE FROM app.paciente WHERE id_paciente = 1;
\echo 'NEGADO: ver facturas (esperado: ERROR permission denied for table factura)'
SELECT count(*) FROM app.factura;
\echo 'NEGADO: ver la auditoría (esperado: ERROR permission denied for schema audit)'
SELECT count(*) FROM audit.registro_auditoria;
RESET ROLE;

\echo ''
\echo '----- rol_medico -----'
SET ROLE rol_medico;
\echo 'PERMITIDO: consultar el catálogo de enfermedades (esperado: 40)'
SELECT count(*) AS enfermedades FROM app.enfermedad;
\echo 'PERMITIDO: recetar un medicamento; el trigger descuenta el stock (esperado: INSERT 0 1; se deshace)'
BEGIN;
INSERT INTO app.prescripcion (id_consulta, id_medicamento, dosis, cantidad, dias)
VALUES (1, (SELECT min(id_medicamento) FROM app.medicamento), 'Una tableta cada 8 horas', 2, 3);
ROLLBACK;
\echo 'NEGADO: cambiar el precio de un medicamento (esperado: ERROR permission denied for table medicamento)'
UPDATE app.medicamento SET precio = 1 WHERE id_medicamento = 1;
\echo 'NEGADO: ver facturas (esperado: ERROR permission denied for table factura)'
SELECT count(*) FROM app.factura;
\echo 'NEGADO: borrar una consulta (esperado: ERROR permission denied for table consulta)'
DELETE FROM app.consulta WHERE id_consulta = 1;
RESET ROLE;

\echo ''
\echo '----- rol_facturacion -----'
SET ROLE rol_facturacion;
\echo 'PERMITIDO: consultar facturas (esperado: 238)'
SELECT count(*) AS facturas FROM app.factura;
\echo 'PERMITIDO: marcar una factura EMITIDA como PAGADA (esperado: UPDATE 1; se deshace)'
BEGIN;
UPDATE app.factura SET estado = 'PAGADA' WHERE id_factura = (SELECT min(id_factura) FROM app.factura WHERE estado = 'EMITIDA');
ROLLBACK;
\echo 'NEGADO: registrar pacientes (esperado: ERROR permission denied for table paciente)'
INSERT INTO app.paciente (documento, nombres, apellidos, fecha_nacimiento, sexo)
VALUES ('999000222', 'Paciente', 'Ensayo', DATE '1990-01-01', 'M');
\echo 'NEGADO: ver consultas clínicas (esperado: ERROR permission denied for table consulta)'
SELECT count(*) FROM app.consulta;
RESET ROLE;

\echo ''
\echo '----- rol_gerencia -----'
SET ROLE rol_gerencia;
\echo 'PERMITIDO: consultar un informe (esperado: 12 meses o menos)'
SELECT count(*) AS meses_con_facturas FROM reportes.v_ingresos_mes;
\echo 'PERMITIDO: consultar la auditoría (esperado: 1 o más)'
SELECT count(*) > 0 AS hay_auditoria FROM audit.registro_auditoria;
\echo 'NEGADO: leer tablas de datos (esperado: ERROR permission denied for schema/table)'
SELECT count(*) FROM app.paciente;
\echo 'NEGADO: borrar la auditoría (esperado: ERROR permission denied for table registro_auditoria)'
DELETE FROM audit.registro_auditoria;
RESET ROLE;

\echo ''
\echo '----- rol_app_clinex (rol de la aplicación) -----'
SET ROLE rol_app_clinex;
\echo 'PERMITIDO: consultar pacientes a través de rol_recepcion (esperado: 220)'
SELECT count(*) AS pacientes FROM app.paciente;
\echo 'NEGADO: crear tablas en app (esperado: ERROR permission denied for schema app)'
CREATE TABLE app.tabla_no_permitida (x INTEGER);
\echo 'NEGADO: eliminar una tabla (esperado: ERROR must be owner of table paciente)'
DROP TABLE app.paciente;
\echo 'NEGADO: ver la auditoría (esperado: ERROR permission denied for schema audit)'
SELECT count(*) FROM audit.registro_auditoria;
RESET ROLE;

\echo ''
\echo 'Fin de las pruebas.'
