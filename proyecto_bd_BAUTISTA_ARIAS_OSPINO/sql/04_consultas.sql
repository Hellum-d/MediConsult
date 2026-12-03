-- =====================================================================
-- 04_consultas.sql
-- Catálogo de consultas de negocio (no se ejecuta desde 00_instalar.sql).
-- Uso: psql -U postgres -d clinex -f 04_consultas.sql
-- Cada consulta indica la pregunta de negocio que responde.
-- =====================================================================
\pset pager off
\pset null '-'

\echo '--- C01 (INNER JOIN y filtro por fechas) ---'
\echo 'Pregunta: ¿qué citas se completaron en marzo de 2026, con su paciente, médico y consultorio?'
SELECT c.id_cita, c.fecha_hora,
       p.nombres || ' ' || p.apellidos  AS paciente,
       m.nombres || ' ' || m.apellidos  AS medico,
       co.codigo                        AS consultorio
FROM app.cita c
JOIN app.paciente    p  ON p.id_paciente    = c.id_paciente
JOIN app.medico      m  ON m.id_medico      = c.id_medico
JOIN app.consultorio co ON co.id_consultorio = c.id_consultorio
WHERE c.estado = 'COMPLETADA'
  AND c.fecha_hora >= DATE '2026-03-01' AND c.fecha_hora < DATE '2026-04-01'
ORDER BY c.fecha_hora
LIMIT 10;

\echo '--- C02 (LEFT JOIN) ---'
\echo 'Pregunta: ¿qué medicamentos nunca se han recetado?'
SELECT md.id_medicamento, md.nombre, md.presentacion, md.stock
FROM app.medicamento md
LEFT JOIN app.prescripcion pr ON pr.id_medicamento = md.id_medicamento
WHERE pr.id_consulta IS NULL
ORDER BY md.nombre;

\echo '--- C03 (GROUP BY con HAVING) ---'
\echo 'Pregunta: ¿qué médicos tienen 9 o más citas completadas?'
SELECT m.id_medico, m.nombres || ' ' || m.apellidos AS medico, count(*) AS completadas
FROM app.medico m
JOIN app.cita c ON c.id_medico = m.id_medico
WHERE c.estado = 'COMPLETADA'
GROUP BY m.id_medico, m.nombres, m.apellidos
HAVING count(*) >= 9
ORDER BY completadas DESC, medico
LIMIT 10;

\echo '--- C04 (funciones de agregación) ---'
\echo 'Pregunta: ¿cuántas facturas hay por estado y cuál es su valor total, promedio, mínimo y máximo?'
SELECT f.estado, count(*) AS facturas, sum(f.total) AS valor_total,
       round(avg(f.total), 2) AS promedio, min(f.total) AS minimo, max(f.total) AS maximo
FROM app.factura f
GROUP BY f.estado
ORDER BY f.estado;

\echo '--- C05 (subconsulta escalar) ---'
\echo 'Pregunta: ¿qué pacientes tienen más citas que el promedio de citas por paciente?'
SELECT p.id_paciente, p.nombres || ' ' || p.apellidos AS paciente, count(*) AS citas
FROM app.paciente p
JOIN app.cita c ON c.id_paciente = p.id_paciente
GROUP BY p.id_paciente, p.nombres, p.apellidos
HAVING count(*) > (SELECT avg(t.n) FROM (SELECT count(*) AS n FROM app.cita GROUP BY id_paciente) AS t)
ORDER BY citas DESC, p.id_paciente
LIMIT 10;

\echo '--- C06 (subconsulta correlacionada con EXISTS) ---'
\echo 'Pregunta: ¿qué médicos han diagnosticado enfermedades de la categoría Respiratorio?'
SELECT m.id_medico, m.nombres || ' ' || m.apellidos AS medico
FROM app.medico m
WHERE EXISTS (SELECT 1
              FROM app.cita c
              JOIN app.consulta co ON co.id_cita = c.id_cita
              JOIN app.consulta_diagnostico cd ON cd.id_consulta = co.id_consulta
              JOIN app.enfermedad e ON e.id_enfermedad = cd.id_enfermedad
              WHERE c.id_medico = m.id_medico AND e.categoria = 'Respiratorio')
ORDER BY medico
LIMIT 10;

\echo '--- C07 (UNION y filtro por cadena) ---'
\echo 'Pregunta: ¿qué pacientes y médicos tienen un apellido que empieza por G?'
SELECT 'PACIENTE' AS tipo, nombres, apellidos FROM app.paciente WHERE apellidos LIKE 'G%'
UNION
SELECT 'MEDICO', nombres, apellidos FROM app.medico WHERE apellidos LIKE 'G%'
ORDER BY 1, 3, 2
LIMIT 10;

\echo '--- C08 (INTERSECT) ---'
\echo 'Pregunta: ¿qué pacientes fueron atendidos tanto en el primer trimestre como en el segundo trimestre de 2026?'
SELECT id_paciente FROM app.cita
WHERE estado = 'COMPLETADA' AND fecha_hora >= DATE '2026-01-01' AND fecha_hora < DATE '2026-04-01'
INTERSECT
SELECT id_paciente FROM app.cita
WHERE estado = 'COMPLETADA' AND fecha_hora >= DATE '2026-04-01' AND fecha_hora < DATE '2026-07-01'
ORDER BY 1
LIMIT 10;

\echo '--- C09 (EXCEPT) ---'
\echo 'Pregunta: ¿qué pacientes tienen citas completadas pero ninguna factura pagada?'
SELECT id_paciente FROM app.cita WHERE estado = 'COMPLETADA'
EXCEPT
SELECT id_paciente FROM app.factura WHERE estado = 'PAGADA'
ORDER BY 1
LIMIT 10;

\echo '--- C10 (filtro por cadena con ILIKE) ---'
\echo 'Pregunta: ¿qué antibióticos del catálogo terminan en cilina o micina?'
SELECT id_medicamento, nombre, presentacion, precio
FROM app.medicamento
WHERE nombre ILIKE '%cilina' OR nombre ILIKE '%micina'
ORDER BY nombre;

\echo '--- C11 (función de ventana RANK) ---'
\echo 'Pregunta: ¿cómo se clasifican los médicos por el valor facturado en sus citas (sin anuladas)?'
SELECT m.id_medico, m.nombres || ' ' || m.apellidos AS medico, sum(f.total) AS facturado,
       RANK() OVER (ORDER BY sum(f.total) DESC) AS posicion
FROM app.factura f
JOIN app.cita c ON c.id_cita = f.id_cita
JOIN app.medico m ON m.id_medico = c.id_medico
WHERE f.estado <> 'ANULADA'
GROUP BY m.id_medico, m.nombres, m.apellidos
ORDER BY posicion, medico
LIMIT 10;

\echo '--- C12 (LEFT JOIN con agregación) ---'
\echo 'Pregunta: ¿cuántos médicos tiene cada especialidad (incluidas las que no tienen ninguno)?'
SELECT e.nombre AS especialidad, count(me.id_medico) AS medicos
FROM app.especialidad e
LEFT JOIN app.medico_especialidad me ON me.id_especialidad = e.id_especialidad
GROUP BY e.id_especialidad, e.nombre
ORDER BY medicos DESC, e.nombre;

\echo '--- C13 (vista de reportes) ---'
\echo 'Pregunta: ¿cuánto se facturó por mes y cuánto está pendiente de pago?'
SELECT mes, facturas, total_facturado, total_pagado, total_pendiente, total_anulado
FROM reportes.v_ingresos_mes
ORDER BY mes;
