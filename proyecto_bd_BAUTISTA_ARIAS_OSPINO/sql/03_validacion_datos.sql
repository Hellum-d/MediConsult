-- =====================================================================
-- 03_validacion_datos.sql
-- Validaciones posteriores a la carga: conteo de filas por tabla y
-- comprobaciones de coherencia. Si alguna comprobación encuentra
-- anomalías, la instalación se detiene con un error.
-- =====================================================================
\echo '== Conteo de filas por tabla =='
SELECT 'especialidad' AS tabla, count(*) AS filas FROM app.especialidad
UNION ALL SELECT 'paciente',             count(*) FROM app.paciente
UNION ALL SELECT 'medico',               count(*) FROM app.medico
UNION ALL SELECT 'medico_especialidad',  count(*) FROM app.medico_especialidad
UNION ALL SELECT 'consultorio',          count(*) FROM app.consultorio
UNION ALL SELECT 'cita',                 count(*) FROM app.cita
UNION ALL SELECT 'consulta',             count(*) FROM app.consulta
UNION ALL SELECT 'enfermedad',           count(*) FROM app.enfermedad
UNION ALL SELECT 'consulta_diagnostico', count(*) FROM app.consulta_diagnostico
UNION ALL SELECT 'medicamento',          count(*) FROM app.medicamento
UNION ALL SELECT 'prescripcion',         count(*) FROM app.prescripcion
UNION ALL SELECT 'servicio',             count(*) FROM app.servicio
UNION ALL SELECT 'factura',              count(*) FROM app.factura
UNION ALL SELECT 'factura_detalle',      count(*) FROM app.factura_detalle
ORDER BY tabla;

\echo '== Comprobaciones de coherencia (anomalias debe ser 0) =='
SET client_min_messages = warning;
DROP TABLE IF EXISTS pg_temp.validacion;
RESET client_min_messages;

CREATE TEMP TABLE validacion AS
SELECT 'Citas completadas sin consulta' AS comprobacion,
       (SELECT count(*) FROM app.cita c
         WHERE c.estado = 'COMPLETADA'
           AND NOT EXISTS (SELECT 1 FROM app.consulta co WHERE co.id_cita = c.id_cita)) AS anomalias
UNION ALL
SELECT 'Consultas cuya cita no está completada',
       (SELECT count(*) FROM app.consulta co JOIN app.cita c ON c.id_cita = co.id_cita WHERE c.estado <> 'COMPLETADA')
UNION ALL
SELECT 'Citas completadas con fecha posterior al corte de carga (2026-11-01)',
       (SELECT count(*) FROM app.cita WHERE estado = 'COMPLETADA' AND fecha_hora >= TIMESTAMP '2026-11-01')
UNION ALL
SELECT 'Facturas cuyo total no coincide con su detalle',
       (SELECT count(*) FROM app.factura f WHERE f.total <> app.fn_total_factura(f.id_factura))
UNION ALL
SELECT 'Facturas sin detalle',
       (SELECT count(*) FROM app.factura f WHERE NOT EXISTS (SELECT 1 FROM app.factura_detalle d WHERE d.id_factura = f.id_factura))
UNION ALL
SELECT 'Facturas emitidas antes de la fecha de su cita',
       (SELECT count(*) FROM app.factura f JOIN app.cita c ON c.id_cita = f.id_cita WHERE f.fecha_emision < c.fecha_hora::date)
UNION ALL
SELECT 'Facturas cuyo paciente difiere del paciente de la cita',
       (SELECT count(*) FROM app.factura f JOIN app.cita c ON c.id_cita = f.id_cita WHERE f.id_paciente <> c.id_paciente)
UNION ALL
SELECT 'Pacientes con edad fuera de rango (0 a 120 años)',
       (SELECT count(*) FROM app.paciente p WHERE app.fn_edad(p.fecha_nacimiento, DATE '2026-11-01') NOT BETWEEN 0 AND 120)
UNION ALL
SELECT 'Pacientes registrados después de su primera cita',
       (SELECT count(*) FROM app.paciente p
         WHERE p.fecha_registro > (SELECT min(c.fecha_hora) FROM app.cita c WHERE c.id_paciente = p.id_paciente))
UNION ALL
SELECT 'Médicos sin especialidad principal',
       (SELECT count(*) FROM app.medico m
         WHERE NOT EXISTS (SELECT 1 FROM app.medico_especialidad me WHERE me.id_medico = m.id_medico AND me.es_principal))
UNION ALL
SELECT 'Consultas sin diagnóstico principal',
       (SELECT count(*) FROM app.consulta co
         WHERE NOT EXISTS (SELECT 1 FROM app.consulta_diagnostico cd WHERE cd.id_consulta = co.id_consulta AND cd.tipo = 'PRINCIPAL'));

SELECT comprobacion, anomalias, CASE WHEN anomalias = 0 THEN 'OK' ELSE 'REVISAR' END AS estado
FROM pg_temp.validacion
ORDER BY comprobacion;

-- Si hay anomalías, se detiene la instalación.
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_temp.validacion WHERE anomalias > 0) THEN
        RAISE EXCEPTION 'La validación de datos encontró anomalías; revise la tabla anterior';
    END IF;
END $$;
