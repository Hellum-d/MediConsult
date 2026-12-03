-- =====================================================================
-- 07_indices.sql
-- Índices adicionales (los de llave primaria y UNIQUE ya existen).
-- Cada índice se justifica con una consulta real del proyecto.
-- Llaves foráneas: las de cita (id_paciente, id_medico, id_consultorio), consulta.id_cita
-- y factura.id_cita ya tienen índice porque son la primera columna de un UNIQUE; las que son
-- la primera columna de una llave primaria compuesta (medico_especialidad.id_medico,
-- consulta_diagnostico.id_consulta, prescripcion.id_consulta, factura_detalle.id_factura)
-- también. Las demás se indexan aquí.
-- =====================================================================

-- Consulta real: ¿cuántos médicos tiene cada especialidad? (C12) y borrado de especialidades
-- (la FK obliga a buscar en medico_especialidad por id_especialidad).
CREATE INDEX IF NOT EXISTS idx_medico_especialidad_especialidad
    ON app.medico_especialidad (id_especialidad);

-- Consulta real: agenda de citas programadas desde una fecha (filtra por estado y ordena por fecha).
CREATE INDEX IF NOT EXISTS idx_cita_estado_fecha
    ON app.cita (estado, fecha_hora);

-- Consulta real: citas de un mes (C01 y v_citas_medico_mes filtran por rango de fecha_hora).
CREATE INDEX IF NOT EXISTS idx_cita_fecha_hora
    ON app.cita (fecha_hora);

-- Consulta real: diagnósticos más frecuentes (v_diagnosticos_frecuentes, C06): une por id_enfermedad.
CREATE INDEX IF NOT EXISTS idx_consulta_diagnostico_enfermedad
    ON app.consulta_diagnostico (id_enfermedad);

-- Consulta real: medicamentos recetados y medicamentos nunca recetados (v_medicamentos_recetados, C02).
CREATE INDEX IF NOT EXISTS idx_prescripcion_medicamento
    ON app.prescripcion (id_medicamento);

-- Consulta real: facturas de un paciente (facturación atiende por paciente) y C09.
CREATE INDEX IF NOT EXISTS idx_factura_paciente
    ON app.factura (id_paciente);

-- Consulta real: cartera pendiente (facturas EMITIDAS por fecha), v_ingresos_mes y C04.
CREATE INDEX IF NOT EXISTS idx_factura_estado_fecha
    ON app.factura (estado, fecha_emision);

-- Consulta real: servicios más facturados; la FK id_servicio necesita índice para unir con servicio.
CREATE INDEX IF NOT EXISTS idx_factura_detalle_servicio
    ON app.factura_detalle (id_servicio);

-- Consulta real: recepción busca pacientes por apellido y nombre (C05, C07).
CREATE INDEX IF NOT EXISTS idx_paciente_apellidos
    ON app.paciente (apellidos, nombres);

-- Se actualizan las estadísticas para que el planificador use los índices.
ANALYZE;
