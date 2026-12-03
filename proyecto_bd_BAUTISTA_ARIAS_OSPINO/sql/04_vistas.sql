-- =====================================================================
-- 04_vistas.sql
-- Vistas del esquema reportes (prefijo v_). Cada una responde una pregunta
-- de negocio y lista sus columnas (no usa SELECT *).
-- =====================================================================

-- Pregunta: ¿cuántas citas atendió cada médico por mes y con qué resultado?
CREATE OR REPLACE VIEW reportes.v_citas_medico_mes AS
SELECT date_trunc('month', c.fecha_hora)::date              AS mes,
       m.id_medico                                          AS id_medico,
       m.nombres || ' ' || m.apellidos                      AS medico,
       count(*)                                             AS total_citas,
       count(*) FILTER (WHERE c.estado = 'COMPLETADA')      AS completadas,
       count(*) FILTER (WHERE c.estado = 'CANCELADA')       AS canceladas,
       count(*) FILTER (WHERE c.estado = 'NO_ASISTIO')      AS no_asistio,
       count(*) FILTER (WHERE c.estado = 'PROGRAMADA')      AS programadas
FROM app.cita c
JOIN app.medico m ON m.id_medico = c.id_medico
GROUP BY 1, 2, 3;
COMMENT ON VIEW reportes.v_citas_medico_mes IS 'Citas por médico y mes, separadas por estado';

-- Pregunta: ¿cuánto se facturó cada mes y cuánto está pagado, pendiente o anulado?
CREATE OR REPLACE VIEW reportes.v_ingresos_mes AS
SELECT date_trunc('month', f.fecha_emision)::date                    AS mes,
       count(*)                                                      AS facturas,
       sum(f.total) FILTER (WHERE f.estado <> 'ANULADA')             AS total_facturado,
       sum(f.total) FILTER (WHERE f.estado = 'PAGADA')               AS total_pagado,
       sum(f.total) FILTER (WHERE f.estado = 'EMITIDA')              AS total_pendiente,
       sum(f.total) FILTER (WHERE f.estado = 'ANULADA')              AS total_anulado
FROM app.factura f
GROUP BY 1;
COMMENT ON VIEW reportes.v_ingresos_mes IS 'Ingresos mensuales por estado de la factura';

-- Pregunta: ¿qué pacientes vienen con más frecuencia (dos o más citas completadas)?
CREATE OR REPLACE VIEW reportes.v_pacientes_frecuentes AS
SELECT p.id_paciente                      AS id_paciente,
       p.nombres || ' ' || p.apellidos    AS paciente,
       count(*)                           AS citas_completadas,
       min(c.fecha_hora)                  AS primera_cita,
       max(c.fecha_hora)                  AS ultima_cita
FROM app.paciente p
JOIN app.cita c ON c.id_paciente = p.id_paciente
WHERE c.estado = 'COMPLETADA'
GROUP BY p.id_paciente, p.nombres, p.apellidos
HAVING count(*) >= 2;
COMMENT ON VIEW reportes.v_pacientes_frecuentes IS 'Pacientes con dos o más citas completadas';

-- Pregunta: ¿qué medicamentos se recetan más y cuántas unidades salen?
CREATE OR REPLACE VIEW reportes.v_medicamentos_recetados AS
SELECT md.id_medicamento                  AS id_medicamento,
       md.nombre                          AS medicamento,
       md.presentacion                    AS presentacion,
       count(*)                           AS veces_recetado,
       sum(pr.cantidad)                   AS unidades_recetadas
FROM app.medicamento md
JOIN app.prescripcion pr ON pr.id_medicamento = md.id_medicamento
GROUP BY md.id_medicamento, md.nombre, md.presentacion;
COMMENT ON VIEW reportes.v_medicamentos_recetados IS 'Frecuencia de prescripción por medicamento';

-- Pregunta: ¿cuáles son los diagnósticos más frecuentes por categoría?
CREATE OR REPLACE VIEW reportes.v_diagnosticos_frecuentes AS
SELECT e.codigo                           AS codigo,
       e.nombre                           AS enfermedad,
       e.categoria                        AS categoria,
       count(*)                           AS casos
FROM app.enfermedad e
JOIN app.consulta_diagnostico cd ON cd.id_enfermedad = e.id_enfermedad
GROUP BY e.codigo, e.nombre, e.categoria;
COMMENT ON VIEW reportes.v_diagnosticos_frecuentes IS 'Número de casos diagnosticados por enfermedad';

-- Pregunta: ¿qué medicamentos están en o por debajo del stock mínimo y cuánto falta?
CREATE OR REPLACE VIEW reportes.v_stock_bajo AS
SELECT md.id_medicamento                  AS id_medicamento,
       md.nombre                          AS medicamento,
       md.presentacion                    AS presentacion,
       md.stock                           AS stock,
       md.stock_minimo                    AS stock_minimo,
       md.stock_minimo - md.stock         AS faltante
FROM app.medicamento md
WHERE md.stock <= md.stock_minimo;
COMMENT ON VIEW reportes.v_stock_bajo IS 'Medicamentos que requieren reposición';

-- Pregunta: ¿cómo se usan los consultorios (citas completadas frente al total)?
CREATE OR REPLACE VIEW reportes.v_ocupacion_consultorio AS
SELECT co.id_consultorio                                   AS id_consultorio,
       co.codigo                                           AS consultorio,
       co.piso                                             AS piso,
       count(c.id_cita)                                    AS total_citas,
       count(c.id_cita) FILTER (WHERE c.estado = 'COMPLETADA') AS citas_completadas
FROM app.consultorio co
LEFT JOIN app.cita c ON c.id_consultorio = co.id_consultorio
GROUP BY co.id_consultorio, co.codigo, co.piso;
COMMENT ON VIEW reportes.v_ocupacion_consultorio IS 'Uso de cada consultorio';
