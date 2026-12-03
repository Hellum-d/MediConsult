-- =====================================================================
-- 02_tablas.sql
-- Tablas y restricciones de CLINEX. Convención de nombres:
--   pk_<tabla>, fk_<tabla_origen>_<referencia>, uq_<tabla>_<columna>, ck_<tabla>_<regla>
-- Se puede ejecutar varias veces (DROP ... IF EXISTS al inicio).
-- No contiene datos de ejemplo (los datos están en 03_datos.sql).
--
-- Acciones referenciales (decididas):
--   * RESTRICT en las relaciones hacia datos maestros o clínicos: un paciente,
--     médico, cita, medicamento, servicio, enfermedad, consultorio o
--     especialidad con historial no se puede borrar por accidente.
--   * CASCADE solo en tablas "hijas" que no tienen sentido sin su padre:
--     medico_especialidad (enlace), consulta_diagnostico, prescripcion y
--     factura_detalle (líneas de detalle).
--   * ON UPDATE RESTRICT en todas: las llaves son identidades generadas
--     que nunca deben cambiar.
-- =====================================================================

SET client_min_messages = warning;
DROP TABLE IF EXISTS audit.registro_auditoria     CASCADE;
DROP TABLE IF EXISTS staging.servicio_carga       CASCADE;
DROP TABLE IF EXISTS staging.medicamento_carga    CASCADE;
DROP TABLE IF EXISTS staging.enfermedad_carga     CASCADE;
DROP TABLE IF EXISTS app.factura_detalle          CASCADE;
DROP TABLE IF EXISTS app.factura                  CASCADE;
DROP TABLE IF EXISTS app.servicio                 CASCADE;
DROP TABLE IF EXISTS app.prescripcion             CASCADE;
DROP TABLE IF EXISTS app.medicamento              CASCADE;
DROP TABLE IF EXISTS app.consulta_diagnostico     CASCADE;
DROP TABLE IF EXISTS app.enfermedad               CASCADE;
DROP TABLE IF EXISTS app.consulta                 CASCADE;
DROP TABLE IF EXISTS app.cita                     CASCADE;
DROP TABLE IF EXISTS app.consultorio              CASCADE;
DROP TABLE IF EXISTS app.medico_especialidad      CASCADE;
DROP TABLE IF EXISTS app.medico                   CASCADE;
DROP TABLE IF EXISTS app.paciente                 CASCADE;
DROP TABLE IF EXISTS app.especialidad             CASCADE;
RESET client_min_messages;

-- ---------------------------------------------------------------------
-- especialidad: catálogo de especialidades médicas.
-- ---------------------------------------------------------------------
CREATE TABLE app.especialidad (
    id_especialidad INTEGER GENERATED ALWAYS AS IDENTITY,   -- código interno generado
    nombre          VARCHAR(60)  NOT NULL,                  -- nombre de la especialidad
    descripcion     VARCHAR(200),                           -- explicación breve
    CONSTRAINT pk_especialidad        PRIMARY KEY (id_especialidad),  -- identifica la especialidad
    CONSTRAINT uq_especialidad_nombre UNIQUE (nombre)                 -- no se repite el nombre
);
COMMENT ON TABLE app.especialidad IS 'Catálogo de especialidades médicas que ofrece el hospital';

-- ---------------------------------------------------------------------
-- paciente: personas atendidas en el hospital.
-- ---------------------------------------------------------------------
CREATE TABLE app.paciente (
    id_paciente      INTEGER GENERATED ALWAYS AS IDENTITY,  -- código interno generado
    tipo_documento   CHAR(2)      NOT NULL DEFAULT 'CC',    -- CC, TI, CE, RC o PA
    documento        VARCHAR(15)  NOT NULL,                 -- número de documento, sin puntos
    nombres          VARCHAR(60)  NOT NULL,
    apellidos        VARCHAR(60)  NOT NULL,
    fecha_nacimiento DATE         NOT NULL,
    sexo             CHAR(1)      NOT NULL,                 -- F o M
    tipo_sangre      VARCHAR(3),                            -- grupo sanguíneo (opcional)
    telefono         VARCHAR(15),
    correo           VARCHAR(100),
    direccion        VARCHAR(120),
    fecha_registro   TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,  -- cuándo se registró
    activo           BOOLEAN      NOT NULL DEFAULT TRUE,    -- FALSE = paciente dado de baja
    CONSTRAINT pk_paciente PRIMARY KEY (id_paciente),                       -- identifica al paciente
    CONSTRAINT uq_paciente_documento UNIQUE (tipo_documento, documento),    -- un documento no se repite
    CONSTRAINT ck_paciente_tipo_documento CHECK (tipo_documento IN ('CC','TI','CE','RC','PA')),  -- lista cerrada
    CONSTRAINT ck_paciente_sexo CHECK (sexo IN ('F','M')),                                       -- lista cerrada
    CONSTRAINT ck_paciente_tipo_sangre CHECK (tipo_sangre IS NULL
        OR tipo_sangre IN ('O+','O-','A+','A-','B+','B-','AB+','AB-')),                          -- lista cerrada
    CONSTRAINT ck_paciente_fecha_nacimiento CHECK (fecha_nacimiento >= DATE '1900-01-01')       -- fecha razonable
);
COMMENT ON TABLE app.paciente IS 'Pacientes registrados en el hospital';

-- ---------------------------------------------------------------------
-- medico: profesionales que atienden las citas.
-- ---------------------------------------------------------------------
CREATE TABLE app.medico (
    id_medico       INTEGER GENERATED ALWAYS AS IDENTITY,
    documento       VARCHAR(15)  NOT NULL,
    nombres         VARCHAR(60)  NOT NULL,
    apellidos       VARCHAR(60)  NOT NULL,
    registro_medico VARCHAR(15)  NOT NULL,                  -- número de registro profesional
    telefono        VARCHAR(15),
    correo          VARCHAR(100),
    fecha_ingreso   DATE         NOT NULL,                  -- cuándo entró a trabajar al hospital
    activo          BOOLEAN      NOT NULL DEFAULT TRUE,
    CONSTRAINT pk_medico PRIMARY KEY (id_medico),
    CONSTRAINT uq_medico_documento       UNIQUE (documento),        -- un médico por documento
    CONSTRAINT uq_medico_registro_medico UNIQUE (registro_medico),  -- un registro profesional por médico
    CONSTRAINT ck_medico_fecha_ingreso CHECK (fecha_ingreso >= DATE '1990-01-01')  -- fecha razonable
);
COMMENT ON TABLE app.medico IS 'Médicos del hospital';

-- ---------------------------------------------------------------------
-- medico_especialidad: relación N:M entre médico y especialidad
-- (un médico puede tener varias especialidades y una especialidad varios médicos).
-- ---------------------------------------------------------------------
CREATE TABLE app.medico_especialidad (
    id_medico       INTEGER NOT NULL,
    id_especialidad INTEGER NOT NULL,
    es_principal    BOOLEAN NOT NULL DEFAULT FALSE,         -- TRUE = especialidad principal del médico
    CONSTRAINT pk_medico_especialidad PRIMARY KEY (id_medico, id_especialidad),  -- PK compuesta solo por FK
    CONSTRAINT fk_medico_especialidad_medico FOREIGN KEY (id_medico)
        REFERENCES app.medico (id_medico) ON DELETE CASCADE ON UPDATE RESTRICT,   -- el enlace no vive sin el médico
    CONSTRAINT fk_medico_especialidad_especialidad FOREIGN KEY (id_especialidad)
        REFERENCES app.especialidad (id_especialidad) ON DELETE RESTRICT ON UPDATE RESTRICT
);
COMMENT ON TABLE app.medico_especialidad IS 'Relación N:M: especialidades que tiene cada médico';

-- ---------------------------------------------------------------------
-- consultorio: espacios físicos donde se atiende.
-- ---------------------------------------------------------------------
CREATE TABLE app.consultorio (
    id_consultorio INTEGER GENERATED ALWAYS AS IDENTITY,
    codigo         VARCHAR(8)   NOT NULL,                   -- por ejemplo C-101
    piso           SMALLINT     NOT NULL,
    descripcion    VARCHAR(100),
    CONSTRAINT pk_consultorio PRIMARY KEY (id_consultorio),
    CONSTRAINT uq_consultorio_codigo UNIQUE (codigo),       -- un código por consultorio
    CONSTRAINT ck_consultorio_piso CHECK (piso BETWEEN 1 AND 10)  -- el edificio tiene hasta 10 pisos
);
COMMENT ON TABLE app.consultorio IS 'Consultorios donde se atienden las citas';

-- ---------------------------------------------------------------------
-- cita: encuentro programado entre un paciente y un médico.
-- ---------------------------------------------------------------------
CREATE TABLE app.cita (
    id_cita        INTEGER GENERATED ALWAYS AS IDENTITY,
    id_paciente    INTEGER      NOT NULL,
    id_medico      INTEGER      NOT NULL,
    id_consultorio INTEGER      NOT NULL,
    fecha_hora     TIMESTAMP    NOT NULL,                   -- inicio de la cita
    estado         VARCHAR(12)  NOT NULL DEFAULT 'PROGRAMADA',
    motivo         VARCHAR(200) NOT NULL,                   -- razón de la consulta
    fecha_creacion TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_cita PRIMARY KEY (id_cita),
    CONSTRAINT fk_cita_paciente FOREIGN KEY (id_paciente)
        REFERENCES app.paciente (id_paciente) ON DELETE RESTRICT ON UPDATE RESTRICT,
    CONSTRAINT fk_cita_medico FOREIGN KEY (id_medico)
        REFERENCES app.medico (id_medico) ON DELETE RESTRICT ON UPDATE RESTRICT,
    CONSTRAINT fk_cita_consultorio FOREIGN KEY (id_consultorio)
        REFERENCES app.consultorio (id_consultorio) ON DELETE RESTRICT ON UPDATE RESTRICT,
    CONSTRAINT uq_cita_medico_fecha_hora       UNIQUE (id_medico, fecha_hora),       -- un médico no atiende dos citas a la vez
    CONSTRAINT uq_cita_consultorio_fecha_hora  UNIQUE (id_consultorio, fecha_hora),  -- un consultorio no se ocupa dos veces a la vez
    CONSTRAINT uq_cita_paciente_fecha_hora     UNIQUE (id_paciente, fecha_hora),     -- un paciente no tiene dos citas a la vez
    CONSTRAINT ck_cita_estado CHECK (estado IN ('PROGRAMADA','COMPLETADA','CANCELADA','NO_ASISTIO'))  -- lista cerrada
);
COMMENT ON TABLE app.cita IS 'Citas médicas: paciente, médico, consultorio, fecha y estado';

-- ---------------------------------------------------------------------
-- consulta: resultado clínico de una cita completada (relación 1:1 con cita).
-- ---------------------------------------------------------------------
CREATE TABLE app.consulta (
    id_consulta    INTEGER GENERATED ALWAYS AS IDENTITY,
    id_cita        INTEGER      NOT NULL,
    anamnesis      VARCHAR(500) NOT NULL,                   -- relato del paciente
    examen_fisico  VARCHAR(500),
    tratamiento    VARCHAR(500),
    fecha_registro TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_consulta PRIMARY KEY (id_consulta),
    CONSTRAINT fk_consulta_cita FOREIGN KEY (id_cita)
        REFERENCES app.cita (id_cita) ON DELETE RESTRICT ON UPDATE RESTRICT,  -- la historia clínica no se pierde
    CONSTRAINT uq_consulta_cita UNIQUE (id_cita)            -- una cita tiene como máximo una consulta
);
COMMENT ON TABLE app.consulta IS 'Consulta clínica realizada en una cita completada';

-- ---------------------------------------------------------------------
-- enfermedad: catálogo de diagnósticos (códigos tipo CIE-10).
-- ---------------------------------------------------------------------
CREATE TABLE app.enfermedad (
    id_enfermedad INTEGER GENERATED ALWAYS AS IDENTITY,
    codigo        VARCHAR(8)   NOT NULL,
    nombre        VARCHAR(120) NOT NULL,
    categoria     VARCHAR(60)  NOT NULL,
    CONSTRAINT pk_enfermedad PRIMARY KEY (id_enfermedad),
    CONSTRAINT uq_enfermedad_codigo UNIQUE (codigo)         -- un código por enfermedad
);
COMMENT ON TABLE app.enfermedad IS 'Catálogo de enfermedades y diagnósticos';

-- ---------------------------------------------------------------------
-- consulta_diagnostico: relación N:M entre consulta y enfermedad.
-- ---------------------------------------------------------------------
CREATE TABLE app.consulta_diagnostico (
    id_consulta   INTEGER     NOT NULL,
    id_enfermedad INTEGER     NOT NULL,
    tipo          VARCHAR(10) NOT NULL DEFAULT 'PRINCIPAL', -- diagnóstico principal o secundario
    CONSTRAINT pk_consulta_diagnostico PRIMARY KEY (id_consulta, id_enfermedad),
    CONSTRAINT fk_consulta_diagnostico_consulta FOREIGN KEY (id_consulta)
        REFERENCES app.consulta (id_consulta) ON DELETE CASCADE ON UPDATE RESTRICT,  -- el diagnóstico es parte de la consulta
    CONSTRAINT fk_consulta_diagnostico_enfermedad FOREIGN KEY (id_enfermedad)
        REFERENCES app.enfermedad (id_enfermedad) ON DELETE RESTRICT ON UPDATE RESTRICT,
    CONSTRAINT ck_consulta_diagnostico_tipo CHECK (tipo IN ('PRINCIPAL','SECUNDARIO'))  -- lista cerrada
);
COMMENT ON TABLE app.consulta_diagnostico IS 'Relación N:M: diagnósticos asignados en cada consulta';

-- ---------------------------------------------------------------------
-- medicamento: inventario de medicamentos.
-- ---------------------------------------------------------------------
CREATE TABLE app.medicamento (
    id_medicamento INTEGER GENERATED ALWAYS AS IDENTITY,
    nombre         VARCHAR(80)   NOT NULL,
    presentacion   VARCHAR(60)   NOT NULL,                  -- tableta, jarabe, ampolla...
    precio         NUMERIC(12,2) NOT NULL,                  -- precio unitario en pesos
    stock          INTEGER       NOT NULL DEFAULT 0,        -- unidades disponibles
    stock_minimo   INTEGER       NOT NULL DEFAULT 20,       -- umbral para pedir reposición
    CONSTRAINT pk_medicamento PRIMARY KEY (id_medicamento),
    CONSTRAINT uq_medicamento_nombre_presentacion UNIQUE (nombre, presentacion),  -- no se duplica el producto
    CONSTRAINT ck_medicamento_precio       CHECK (precio > 0),         -- el precio es positivo
    CONSTRAINT ck_medicamento_stock        CHECK (stock >= 0),         -- no existe stock negativo
    CONSTRAINT ck_medicamento_stock_minimo CHECK (stock_minimo >= 0)
);
COMMENT ON TABLE app.medicamento IS 'Medicamentos con precio y existencias';

-- ---------------------------------------------------------------------
-- prescripcion: relación N:M entre consulta y medicamento, con dosis.
-- ---------------------------------------------------------------------
CREATE TABLE app.prescripcion (
    id_consulta    INTEGER      NOT NULL,
    id_medicamento INTEGER      NOT NULL,
    dosis          VARCHAR(80)  NOT NULL,                   -- cómo debe tomarlo el paciente
    cantidad       INTEGER      NOT NULL,                   -- unidades entregadas
    dias           INTEGER      NOT NULL,                   -- duración del tratamiento
    CONSTRAINT pk_prescripcion PRIMARY KEY (id_consulta, id_medicamento),
    CONSTRAINT fk_prescripcion_consulta FOREIGN KEY (id_consulta)
        REFERENCES app.consulta (id_consulta) ON DELETE CASCADE ON UPDATE RESTRICT,  -- la fórmula es parte de la consulta
    CONSTRAINT fk_prescripcion_medicamento FOREIGN KEY (id_medicamento)
        REFERENCES app.medicamento (id_medicamento) ON DELETE RESTRICT ON UPDATE RESTRICT,
    CONSTRAINT ck_prescripcion_cantidad CHECK (cantidad > 0),
    CONSTRAINT ck_prescripcion_dias     CHECK (dias BETWEEN 1 AND 365)
);
COMMENT ON TABLE app.prescripcion IS 'Relación N:M: medicamentos recetados en cada consulta';

-- ---------------------------------------------------------------------
-- servicio: catálogo de servicios facturables con su tarifa.
-- ---------------------------------------------------------------------
CREATE TABLE app.servicio (
    id_servicio INTEGER GENERATED ALWAYS AS IDENTITY,
    nombre      VARCHAR(80)   NOT NULL,
    precio      NUMERIC(12,2) NOT NULL,                     -- tarifa vigente en pesos
    CONSTRAINT pk_servicio PRIMARY KEY (id_servicio),
    CONSTRAINT uq_servicio_nombre UNIQUE (nombre),
    CONSTRAINT ck_servicio_precio CHECK (precio >= 0)
);
COMMENT ON TABLE app.servicio IS 'Servicios médicos facturables y sus tarifas';

-- ---------------------------------------------------------------------
-- factura: cobro de una cita (relación 1:1 con cita).
-- ---------------------------------------------------------------------
CREATE TABLE app.factura (
    id_factura    INTEGER GENERATED ALWAYS AS IDENTITY,
    numero        VARCHAR(20)   NOT NULL,                   -- consecutivo visible, ej. FAC-2026-000001
    id_cita       INTEGER       NOT NULL,
    id_paciente   INTEGER       NOT NULL,
    fecha_emision DATE          NOT NULL,
    total         NUMERIC(12,2) NOT NULL DEFAULT 0,         -- se recalcula con el detalle (trigger)
    estado        VARCHAR(10)   NOT NULL DEFAULT 'EMITIDA',
    CONSTRAINT pk_factura PRIMARY KEY (id_factura),
    CONSTRAINT fk_factura_cita FOREIGN KEY (id_cita)
        REFERENCES app.cita (id_cita) ON DELETE RESTRICT ON UPDATE RESTRICT,
    CONSTRAINT fk_factura_paciente FOREIGN KEY (id_paciente)
        REFERENCES app.paciente (id_paciente) ON DELETE RESTRICT ON UPDATE RESTRICT,
    CONSTRAINT uq_factura_numero UNIQUE (numero),           -- el consecutivo no se repite
    CONSTRAINT uq_factura_cita   UNIQUE (id_cita),          -- una cita se factura una sola vez
    CONSTRAINT ck_factura_total  CHECK (total >= 0),
    CONSTRAINT ck_factura_estado CHECK (estado IN ('EMITIDA','PAGADA','ANULADA'))  -- lista cerrada
);
COMMENT ON TABLE app.factura IS 'Facturas generadas por las citas atendidas';

-- ---------------------------------------------------------------------
-- factura_detalle: relación N:M entre factura y servicio (líneas de la factura).
-- ---------------------------------------------------------------------
CREATE TABLE app.factura_detalle (
    id_factura     INTEGER       NOT NULL,
    id_servicio    INTEGER       NOT NULL,
    cantidad       INTEGER       NOT NULL,
    valor_unitario NUMERIC(12,2) NOT NULL,                  -- precio al momento de facturar
    CONSTRAINT pk_factura_detalle PRIMARY KEY (id_factura, id_servicio),
    CONSTRAINT fk_factura_detalle_factura FOREIGN KEY (id_factura)
        REFERENCES app.factura (id_factura) ON DELETE CASCADE ON UPDATE RESTRICT,  -- el detalle es parte de la factura
    CONSTRAINT fk_factura_detalle_servicio FOREIGN KEY (id_servicio)
        REFERENCES app.servicio (id_servicio) ON DELETE RESTRICT ON UPDATE RESTRICT,
    CONSTRAINT ck_factura_detalle_cantidad CHECK (cantidad > 0),
    CONSTRAINT ck_factura_detalle_valor    CHECK (valor_unitario >= 0)
);
COMMENT ON TABLE app.factura_detalle IS 'Relación N:M: servicios cobrados en cada factura';

-- ---------------------------------------------------------------------
-- Tablas de staging: reciben los CSV como texto para validarlos antes de
-- convertirlos y trasladarlos a app.
-- ---------------------------------------------------------------------
CREATE TABLE staging.enfermedad_carga (
    codigo    TEXT,
    nombre    TEXT,
    categoria TEXT
);
COMMENT ON TABLE staging.enfermedad_carga IS 'Carga temporal de datos/enfermedad.csv';

CREATE TABLE staging.medicamento_carga (
    nombre       TEXT,
    presentacion TEXT,
    precio       TEXT,
    stock        TEXT,
    stock_minimo TEXT
);
COMMENT ON TABLE staging.medicamento_carga IS 'Carga temporal de datos/medicamento.csv';

CREATE TABLE staging.servicio_carga (
    orden  TEXT,
    nombre TEXT,
    precio TEXT
);
COMMENT ON TABLE staging.servicio_carga IS 'Carga temporal de datos/servicio.csv';

-- ---------------------------------------------------------------------
-- audit.registro_auditoria: bitácora de cambios (la llena un trigger, ver 06_seguridad.sql).
-- ---------------------------------------------------------------------
CREATE TABLE audit.registro_auditoria (
    id_registro     BIGINT GENERATED ALWAYS AS IDENTITY,
    tabla           VARCHAR(60)  NOT NULL,                  -- tabla afectada
    operacion       VARCHAR(6)   NOT NULL,                  -- INSERT, UPDATE o DELETE
    id_afectado     VARCHAR(40),                            -- llave primaria de la fila afectada
    usuario_sesion  VARCHAR(63)  NOT NULL,                  -- usuario con el que se conectó
    rol_activo      VARCHAR(63)  NOT NULL,                  -- rol activo (SET ROLE) o 'none'
    fecha_hora      TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,  -- cuándo ocurrió
    datos_anteriores JSONB,                                 -- fila antes del cambio (UPDATE, DELETE)
    datos_nuevos     JSONB,                                 -- fila después del cambio (INSERT, UPDATE)
    CONSTRAINT pk_registro_auditoria PRIMARY KEY (id_registro),
    CONSTRAINT ck_registro_auditoria_operacion CHECK (operacion IN ('INSERT','UPDATE','DELETE'))
);
COMMENT ON TABLE audit.registro_auditoria IS 'Quién, cuándo y qué operación se hizo sobre tablas críticas';
