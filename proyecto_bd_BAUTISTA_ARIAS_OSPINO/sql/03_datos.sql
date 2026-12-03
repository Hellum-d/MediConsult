-- =====================================================================
-- 03_datos.sql
-- Carga de datos de CLINEX. Todos los datos son ficticios.
-- Ejecutar desde la carpeta sql/ (las rutas de los CSV son relativas: ../datos/).
--
-- Proceso de carga:
--   1) Catálogos pequeños con INSERT ... VALUES o generate_series.
--   2) Tres tablas (enfermedad, medicamento, servicio) llegan desde CSV a
--      staging, se validan y se trasladan a app con INSERT ... SELECT.
--   3) Datos de movimiento (pacientes, médicos, citas...) se generan con
--      consultas deterministas (sin random()): cada instalación desde cero
--      produce exactamente los mismos conteos.
-- Orden de carga: respeta las dependencias entre tablas (padres antes que hijas).
-- Todo ocurre en una sola transacción: o se carga completo o no se carga nada.
-- =====================================================================
SET client_encoding = 'UTF8';

BEGIN;

-- 1. especialidad: catálogo base.
INSERT INTO app.especialidad (nombre, descripcion) VALUES
('Medicina general',      'Atención primaria y control de pacientes'),
('Pediatría',             'Atención de niños y adolescentes'),
('Cardiología',           'Enfermedades del corazón y la circulación'),
('Dermatología',          'Enfermedades de la piel'),
('Ginecología',           'Salud de la mujer y obstetricia'),
('Ortopedia',             'Lesiones y enfermedades del sistema musculoesquelético'),
('Neurología',            'Enfermedades del sistema nervioso'),
('Oftalmología',          'Salud visual'),
('Otorrinolaringología',  'Oído, nariz y garganta'),
('Endocrinología',        'Diabetes y enfermedades hormonales'),
('Psiquiatría',           'Salud mental'),
('Gastroenterología',     'Enfermedades del aparato digestivo');

-- 2. consultorio: 15 consultorios en 3 pisos (101-105, 201-205, 301-305).
INSERT INTO app.consultorio (codigo, piso, descripcion)
SELECT 'C-' || (100 * (1 + (n - 1) / 5) + ((n - 1) % 5) + 1),
       1 + (n - 1) / 5,
       'Consultorio ' || n || ' del piso ' || (1 + (n - 1) / 5)
FROM generate_series(1, 15) AS n
ORDER BY n;

-- 3. enfermedad: carga desde CSV -> staging -> validación -> app.
TRUNCATE staging.enfermedad_carga;
\copy staging.enfermedad_carga FROM '../datos/enfermedad.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')

DO $$
BEGIN
    IF (SELECT count(*) FROM staging.enfermedad_carga) <> 40 THEN
        RAISE EXCEPTION 'enfermedad.csv: se esperaban 40 filas y llegaron %', (SELECT count(*) FROM staging.enfermedad_carga);
    END IF;
    IF EXISTS (SELECT 1 FROM staging.enfermedad_carga
               WHERE nullif(trim(codigo), '') IS NULL OR nullif(trim(nombre), '') IS NULL OR nullif(trim(categoria), '') IS NULL) THEN
        RAISE EXCEPTION 'enfermedad.csv: hay filas con campos vacíos';
    END IF;
    IF EXISTS (SELECT 1 FROM staging.enfermedad_carga GROUP BY upper(trim(codigo)) HAVING count(*) > 1) THEN
        RAISE EXCEPTION 'enfermedad.csv: hay códigos repetidos';
    END IF;
END $$;

INSERT INTO app.enfermedad (codigo, nombre, categoria)
SELECT upper(trim(codigo)), trim(nombre), trim(categoria)
FROM staging.enfermedad_carga
ORDER BY upper(trim(codigo));

TRUNCATE staging.enfermedad_carga;

-- 4. medicamento: carga desde CSV -> staging -> validación -> app.
TRUNCATE staging.medicamento_carga;
\copy staging.medicamento_carga FROM '../datos/medicamento.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')

DO $$
BEGIN
    IF (SELECT count(*) FROM staging.medicamento_carga) <> 40 THEN
        RAISE EXCEPTION 'medicamento.csv: se esperaban 40 filas y llegaron %', (SELECT count(*) FROM staging.medicamento_carga);
    END IF;
    IF EXISTS (SELECT 1 FROM staging.medicamento_carga
               WHERE nullif(trim(nombre), '') IS NULL OR nullif(trim(presentacion), '') IS NULL
                  OR trim(precio) !~ '^[0-9]+(\.[0-9]+)?$' OR trim(stock) !~ '^[0-9]+$' OR trim(stock_minimo) !~ '^[0-9]+$') THEN
        RAISE EXCEPTION 'medicamento.csv: hay filas con campos vacíos o valores numéricos inválidos';
    END IF;
END $$;

INSERT INTO app.medicamento (nombre, presentacion, precio, stock, stock_minimo)
SELECT trim(nombre), trim(presentacion), trim(precio)::numeric, trim(stock)::integer, trim(stock_minimo)::integer
FROM staging.medicamento_carga
ORDER BY trim(nombre), trim(presentacion);

TRUNCATE staging.medicamento_carga;

-- 5. servicio: carga desde CSV -> staging -> validación -> app (el orden del CSV fija el id).
TRUNCATE staging.servicio_carga;
\copy staging.servicio_carga FROM '../datos/servicio.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')

DO $$
BEGIN
    IF (SELECT count(*) FROM staging.servicio_carga) <> 15 THEN
        RAISE EXCEPTION 'servicio.csv: se esperaban 15 filas y llegaron %', (SELECT count(*) FROM staging.servicio_carga);
    END IF;
    IF EXISTS (SELECT 1 FROM staging.servicio_carga
               WHERE trim(orden) !~ '^[0-9]+$' OR nullif(trim(nombre), '') IS NULL OR trim(precio) !~ '^[0-9]+(\.[0-9]+)?$') THEN
        RAISE EXCEPTION 'servicio.csv: hay filas con campos vacíos o valores numéricos inválidos';
    END IF;
END $$;

INSERT INTO app.servicio (nombre, precio)
SELECT trim(nombre), trim(precio)::numeric
FROM staging.servicio_carga
ORDER BY trim(orden)::integer;

TRUNCATE staging.servicio_carga;

-- 6. medico: 30 médicos con nombres y documentos ficticios y únicos.
WITH a AS (
    SELECT ARRAY['María','Laura','Valentina','Camila','Sofía','Daniela','Andrea','Paola','Juliana','Natalia',
                 'Carolina','Isabela','Luisa','Mariana','Ximena','Gabriela','Sara','Paula','Diana','Lucía'] AS nf,
           ARRAY['Juan','Carlos','Andrés','Luis','Jorge','Felipe','Sebastián','Mateo','Daniel','David',
                 'Miguel','Camilo','Julián','Esteban','Nicolás','Diego','Ricardo','Héctor','Pablo','Fernando'] AS nm,
           ARRAY['García','Rodríguez','Martínez','López','González','Pérez','Sánchez','Ramírez','Torres','Flórez',
                 'Díaz','Vargas','Castro','Romero','Rojas','Moreno','Jiménez','Ortiz','Gutiérrez','Mendoza',
                 'Peña','Cárdenas','Medina','Herrera','Acosta','Cabrera','Salazar','Guerrero','Pacheco','Quintero',
                 'Arévalo','Barrios','Cuello','Daza','Maestre','Mejía','Navarro','Ortega','Palmera','Zuleta'] AS ap
), base AS (
    SELECT n,
           CASE WHEN n % 2 = 0 THEN a.nf[((n / 2) * 3) % 20 + 1]
                ELSE a.nm[(((n - 1) / 2) * 3 + 7) % 20 + 1] END AS nom,
           a.ap[(n * 7) % 40 + 1]       AS ap1,
           a.ap[(n * 11 + 3) % 40 + 1]  AS ap2
    FROM generate_series(1, 30) AS n CROSS JOIN a
)
INSERT INTO app.medico (documento, nombres, apellidos, registro_medico, telefono, correo, fecha_ingreso)
SELECT (70000000 + n * 1311)::text,
       nom,
       ap1 || ' ' || ap2,
       'RM-' || lpad(n::text, 5, '0'),
       '31' || lpad(((n * 7919) % 100000000)::text, 8, '0'),
       'dr.' || lower(translate(nom, 'áéíóúñÁÉÍÓÚÑ', 'aeiounaeioun')) || '.'
             || lower(translate(ap1, 'áéíóúñÁÉÍÓÚÑ', 'aeiounaeioun')) || n || '@clinex-ficticio.example',
       DATE '2012-01-10' + ((n * 173) % 4000)
FROM base
ORDER BY n;

-- 7. medico_especialidad: cada médico tiene una especialidad principal y uno de cada tres una segunda.
INSERT INTO app.medico_especialidad (id_medico, id_especialidad, es_principal)
SELECT n, (n % 12) + 1, TRUE FROM generate_series(1, 30) AS n
UNION ALL
SELECT n, ((n + 5) % 12) + 1, FALSE FROM generate_series(1, 30) AS n WHERE n % 3 = 0
ORDER BY 1, 3 DESC;

-- 8. paciente: 220 pacientes; el tipo de documento depende de la edad al 2026-11-01.
WITH a AS (
    SELECT ARRAY['María','Laura','Valentina','Camila','Sofía','Daniela','Andrea','Paola','Juliana','Natalia',
                 'Carolina','Isabela','Luisa','Mariana','Ximena','Gabriela','Sara','Paula','Diana','Lucía'] AS nf,
           ARRAY['Juan','Carlos','Andrés','Luis','Jorge','Felipe','Sebastián','Mateo','Daniel','David',
                 'Miguel','Camilo','Julián','Esteban','Nicolás','Diego','Ricardo','Héctor','Pablo','Fernando'] AS nm,
           ARRAY['García','Rodríguez','Martínez','López','González','Pérez','Sánchez','Ramírez','Torres','Flórez',
                 'Díaz','Vargas','Castro','Romero','Rojas','Moreno','Jiménez','Ortiz','Gutiérrez','Mendoza',
                 'Peña','Cárdenas','Medina','Herrera','Acosta','Cabrera','Salazar','Guerrero','Pacheco','Quintero',
                 'Arévalo','Barrios','Cuello','Daza','Maestre','Mejía','Navarro','Ortega','Palmera','Zuleta'] AS ap,
           ARRAY['O+','O+','O+','O+','A+','A+','A+','B+','B+','O-','A-','B-','AB+','AB-'] AS ts
), base AS (
    SELECT n,
           CASE WHEN n % 2 = 0 THEN 'F' ELSE 'M' END AS sexo,
           CASE WHEN n % 2 = 0 THEN a.nf[((n / 2) * 3) % 20 + 1]
                ELSE a.nm[(((n - 1) / 2) * 3 + 7) % 20 + 1] END AS nom,
           a.ap[(n * 13) % 40 + 1]      AS ap1,
           a.ap[(n * 17 + 5) % 40 + 1]  AS ap2,
           a.ts[(n * 5) % 14 + 1]       AS sangre,
           DATE '1948-03-01' + ((n * 1237) % 26500) AS fnac
    FROM generate_series(1, 220) AS n CROSS JOIN a
), edades AS (
    SELECT b.*, date_part('year', age(DATE '2026-11-01', b.fnac))::integer AS edad FROM base b
)
INSERT INTO app.paciente (tipo_documento, documento, nombres, apellidos, fecha_nacimiento, sexo, tipo_sangre,
                          telefono, correo, direccion, fecha_registro)
SELECT CASE WHEN e.edad >= 18 THEN 'CC' WHEN e.edad >= 7 THEN 'TI' ELSE 'RC' END,
       (1060000000 + e.n * 7919)::text,
       e.nom,
       e.ap1 || ' ' || e.ap2,
       e.fnac,
       e.sexo,
       e.sangre,
       '3' || (10 + (e.n * 37) % 90) || lpad(((e.n * 7919) % 10000000)::text, 7, '0'),
       lower(translate(e.nom, 'áéíóúñÁÉÍÓÚÑ', 'aeiounaeioun')) || '.'
           || lower(translate(e.ap1, 'áéíóúñÁÉÍÓÚÑ', 'aeiounaeioun')) || e.n || '@correo-ficticio.example',
       'Calle ' || (10 + (e.n * 3) % 80) || ' # ' || (1 + (e.n * 7) % 45) || '-' || (10 + (e.n * 11) % 80) || ', Valledupar',
       TIMESTAMP '2025-01-02 08:00' + ((e.n * 13) % 360) * INTERVAL '1 day' + (e.n % 9) * INTERVAL '1 hour'
FROM edades e
ORDER BY e.n;

-- 9. cita: 320 citas entre 2026-01-05 y 2026-12-01.
--    Con fecha anterior al 2026-11-01 ya ocurrieron (completadas, canceladas o inasistencias);
--    desde esa fecha están programadas (algunas canceladas).
INSERT INTO app.cita (id_paciente, id_medico, id_consultorio, fecha_hora, estado, motivo)
SELECT (j * 7) % 220 + 1,
       (j * 11) % 30 + 1,
       j % 15 + 1,
       (DATE '2026-01-05' + ((j * 5) % 330)) + make_interval(hours => 8 + j % 9),
       CASE WHEN (j * 5) % 330 >= 300 THEN CASE WHEN j % 7 = 0 THEN 'CANCELADA' ELSE 'PROGRAMADA' END
            WHEN j % 10 = 0 THEN 'CANCELADA'
            WHEN j % 10 = 1 THEN 'NO_ASISTIO'
            ELSE 'COMPLETADA' END,
       (ARRAY['Control de hipertensión arterial','Dolor de cabeza persistente','Fiebre y malestar general',
              'Dolor abdominal','Tos y congestión nasal','Control de diabetes','Dolor lumbar','Revisión general',
              'Erupción en la piel','Dolor de garganta','Mareos ocasionales','Chequeo preventivo anual'])[j % 12 + 1]
FROM generate_series(1, 320) AS j
ORDER BY j;

-- 10. consulta: una por cada cita completada.
INSERT INTO app.consulta (id_cita, anamnesis, examen_fisico, tratamiento, fecha_registro)
SELECT c.id_cita,
       (ARRAY['Paciente refiere cuadro de tres días de evolución con malestar general',
              'Refiere dolor de intensidad moderada que mejora con el reposo',
              'Consulta por síntomas respiratorios de inicio reciente',
              'Control de enfermedad crónica sin síntomas nuevos',
              'Refiere fiebre intermitente y pérdida del apetito',
              'Dolor localizado que empeora con el movimiento',
              'Refiere náuseas y deposiciones líquidas desde hace dos días',
              'Consulta por lesiones en la piel con picazón',
              'Refiere cefalea frecuente asociada a estrés laboral',
              'Chequeo de rutina sin molestias referidas'])[c.id_cita % 10 + 1],
       (ARRAY['Signos vitales estables, sin hallazgos relevantes',
              'Presión arterial ligeramente elevada, resto normal',
              'Faringe congestiva, murmullo vesicular conservado',
              'Abdomen blando, doloroso a la palpación profunda',
              'Dolor a la movilización, sin déficit neurológico',
              'Lesiones eritematosas en extremidades',
              'Temperatura de 38 grados, hidratación adecuada',
              'Sin alteraciones al examen físico'])[c.id_cita % 8 + 1],
       (ARRAY['Reposo, hidratación y analgésico según indicación',
              'Manejo ambulatorio con control en ocho días',
              'Antibiótico por siete días y control',
              'Dieta blanda y suero oral',
              'Fisioterapia y antiinflamatorio',
              'Ajuste de medicación y control mensual',
              'Crema tópica dos veces al día',
              'Recomendaciones de estilo de vida saludable'])[c.id_cita % 8 + 1],
       c.fecha_hora + INTERVAL '25 minutes'
FROM app.cita c
WHERE c.estado = 'COMPLETADA'
ORDER BY c.id_cita;

-- 11. consulta_diagnostico: un diagnóstico principal por consulta y uno secundario en una de cada tres.
INSERT INTO app.consulta_diagnostico (id_consulta, id_enfermedad, tipo)
SELECT id_consulta, (id_consulta * 7) % 40 + 1, 'PRINCIPAL' FROM app.consulta
UNION ALL
SELECT id_consulta, (id_consulta * 7 + 13) % 40 + 1, 'SECUNDARIO' FROM app.consulta WHERE id_consulta % 3 = 0
ORDER BY 1, 3;

-- 12. prescripcion: la mitad de las consultas receta un medicamento y una de cada cuatro, dos.
INSERT INTO app.prescripcion (id_consulta, id_medicamento, dosis, cantidad, dias)
SELECT id_consulta, (id_consulta * 3) % 40 + 1,
       (ARRAY['Una tableta cada 8 horas','Una tableta cada 12 horas','Una tableta cada 24 horas',
              'Dos tabletas cada 8 horas','Aplicar dos veces al día','Una dosis cada 6 horas'])[id_consulta % 6 + 1],
       1 + id_consulta % 3,
       3 + (id_consulta % 4) * 2
FROM app.consulta WHERE id_consulta % 2 = 0
UNION ALL
SELECT id_consulta, (id_consulta * 3 + 7) % 40 + 1,
       (ARRAY['Una tableta cada 8 horas','Una tableta cada 12 horas','Una tableta cada 24 horas',
              'Dos tabletas cada 8 horas','Aplicar dos veces al día','Una dosis cada 6 horas'])[(id_consulta + 3) % 6 + 1],
       1 + (id_consulta + 1) % 3,
       3 + ((id_consulta + 1) % 4) * 2
FROM app.consulta WHERE id_consulta % 4 = 0
ORDER BY 1, 2;

-- 13. factura: una por cada cita completada. Las de antes de octubre están pagadas (una de cada
--     diecisiete anulada); las de octubre en adelante siguen emitidas (pendientes de pago).
INSERT INTO app.factura (numero, id_cita, id_paciente, fecha_emision, total, estado)
SELECT 'FAC-2026-' || lpad(row_number() OVER (ORDER BY c.id_cita)::text, 6, '0'),
       c.id_cita,
       c.id_paciente,
       c.fecha_hora::date,
       0,
       CASE WHEN c.fecha_hora < TIMESTAMP '2026-10-01'
            THEN CASE WHEN c.id_cita % 17 = 0 THEN 'ANULADA' ELSE 'PAGADA' END
            ELSE 'EMITIDA' END
FROM app.cita c
WHERE c.estado = 'COMPLETADA'
ORDER BY c.id_cita;

-- 14. factura_detalle: la consulta (general o de especialista) y, en una de cada cuatro facturas,
--     un servicio adicional (laboratorio, imágenes, procedimientos). El valor se copia de la tarifa.
INSERT INTO app.factura_detalle (id_factura, id_servicio, cantidad, valor_unitario)
SELECT f.id_factura, s.id_servicio, 1, s.precio
FROM app.factura f
JOIN app.servicio s ON s.id_servicio = CASE WHEN f.id_factura % 3 = 0 THEN 2 ELSE 1 END
UNION ALL
SELECT f.id_factura, s.id_servicio, 1 + f.id_factura % 2, s.precio
FROM app.factura f
JOIN app.servicio s ON s.id_servicio = 3 + f.id_factura % 12
WHERE f.id_factura % 4 = 0
ORDER BY 1, 2;

-- 15. El total de cada factura es la suma de su detalle.
UPDATE app.factura f
SET total = (SELECT sum(d.cantidad * d.valor_unitario)
             FROM app.factura_detalle d
             WHERE d.id_factura = f.id_factura);

COMMIT;
