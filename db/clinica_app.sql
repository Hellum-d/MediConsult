-- =====================================================================
-- clinica_app.sql
-- Tablas propias de la aplicación CLINEX (JavaFX) sobre la base del proyecto de aula.
--
-- La aplicación usa directamente las tablas del proyecto para pacientes, médicos,
-- especialidades, consultorios y citas (esquema app). Lo que el proyecto no modela
-- (usuarios y login, historia clínica de la app, remisiones, órdenes, altas,
-- autodiagnóstico, solicitudes de cita, alergias y estado del médico) va en el
-- esquema clinica, con llaves foráneas hacia app.
--
-- Requisito: la base ya tiene el proyecto instalado (00_instalar.sql).
-- Uso, desde psql o la PSQL Tool de pgAdmin, conectado a esa base:
--     \i 'C:/ruta/a/repo_mediconsult/db/clinica_app.sql'
-- Se puede ejecutar varias veces: borra y vuelve a crear el esquema clinica.
-- No modifica nada del esquema app, así que el verificador sigue en CUMPLE.
-- =====================================================================
\set ON_ERROR_STOP on
\encoding UTF8

SET client_min_messages = warning;
DROP SCHEMA IF EXISTS clinica CASCADE;
RESET client_min_messages;

CREATE SCHEMA clinica;
COMMENT ON SCHEMA clinica IS 'Datos propios de la aplicación CLINEX que no están en el modelo del proyecto';

-- ---------------------------------------------------------------------
-- Datos del paciente que usa la app y que app.paciente no tiene.
-- ---------------------------------------------------------------------
CREATE TABLE clinica.paciente_ficha (
    paciente_id INTEGER      NOT NULL,
    historial   TEXT         NOT NULL DEFAULT '',
    alergias    VARCHAR(500) NOT NULL DEFAULT '',
    CONSTRAINT pk_paciente_ficha PRIMARY KEY (paciente_id),
    CONSTRAINT fk_paciente_ficha_paciente FOREIGN KEY (paciente_id)
        REFERENCES app.paciente (id_paciente) ON DELETE CASCADE ON UPDATE RESTRICT  -- la ficha es parte del paciente
);
COMMENT ON TABLE clinica.paciente_ficha IS 'Historial y alergias del paciente que registra la aplicación';

-- ---------------------------------------------------------------------
-- Estado operativo del médico en la app (Disponible, En consulta, ...).
-- ---------------------------------------------------------------------
CREATE TABLE clinica.medico_estado (
    medico_id INTEGER     NOT NULL,
    estado    VARCHAR(30) NOT NULL DEFAULT 'Disponible',
    CONSTRAINT pk_medico_estado PRIMARY KEY (medico_id),
    CONSTRAINT fk_medico_estado_medico FOREIGN KEY (medico_id)
        REFERENCES app.medico (id_medico) ON DELETE CASCADE ON UPDATE RESTRICT,
    CONSTRAINT ck_medico_estado_estado CHECK (estado IN
        ('Disponible', 'En consulta', 'Descansando', 'Fuera de turno', 'Emergencia'))
);
COMMENT ON TABLE clinica.medico_estado IS 'Estado operativo del médico en la aplicación';

-- ---------------------------------------------------------------------
-- Usuarios de la aplicación (login).
-- ---------------------------------------------------------------------
CREATE TABLE clinica.usuario (
    id            INTEGER GENERATED ALWAYS AS IDENTITY,
    username      VARCHAR(50)  NOT NULL,
    password_hash VARCHAR(255) NOT NULL,                    -- SHA-256 en hexadecimal
    rol           VARCHAR(20)  NOT NULL,
    paciente_id   INTEGER,
    medico_id     INTEGER,
    reset_token   VARCHAR(10),
    reset_expires TIMESTAMP,
    activo        BOOLEAN      NOT NULL DEFAULT TRUE,
    CONSTRAINT pk_usuario PRIMARY KEY (id),
    CONSTRAINT uq_usuario_username UNIQUE (username),
    CONSTRAINT ck_usuario_rol CHECK (rol IN
        ('ADMIN', 'MEDICO', 'MEDICO_GENERAL', 'MEDICO_ESPECIALISTA', 'PACIENTE')),
    CONSTRAINT fk_usuario_paciente FOREIGN KEY (paciente_id)
        REFERENCES app.paciente (id_paciente) ON DELETE RESTRICT ON UPDATE RESTRICT,
    CONSTRAINT fk_usuario_medico FOREIGN KEY (medico_id)
        REFERENCES app.medico (id_medico) ON DELETE RESTRICT ON UPDATE RESTRICT
);
COMMENT ON TABLE clinica.usuario IS 'Usuarios de la aplicación y su rol';

-- ---------------------------------------------------------------------
-- Solicitudes de cita del portal del paciente. Aún no tienen médico,
-- fecha ni consultorio, por eso no caben en app.cita. Al aprobarse se
-- crea la cita en app.cita y la solicitud se borra.
-- ---------------------------------------------------------------------
CREATE TABLE clinica.solicitud_cita (
    id             INTEGER GENERATED ALWAYS AS IDENTITY,
    paciente_id    INTEGER      NOT NULL,
    motivo         VARCHAR(200) NOT NULL DEFAULT '',
    fecha_registro TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_solicitud_cita PRIMARY KEY (id),
    CONSTRAINT fk_solicitud_cita_paciente FOREIGN KEY (paciente_id)
        REFERENCES app.paciente (id_paciente) ON DELETE CASCADE ON UPDATE RESTRICT
);
COMMENT ON TABLE clinica.solicitud_cita IS 'Solicitudes de cita pendientes de aprobación';

-- ---------------------------------------------------------------------
-- Diagnóstico asistido por IA de una cita.
-- ---------------------------------------------------------------------
CREATE TABLE clinica.diagnostico (
    id                INTEGER GENERATED ALWAYS AS IDENTITY,
    cita_id           INTEGER   NOT NULL,
    sintomas          TEXT      NOT NULL,
    respuesta_ia      TEXT,
    diagnostico_final TEXT,
    tratamiento       TEXT,
    fecha_registro    TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_diagnostico PRIMARY KEY (id),
    CONSTRAINT fk_diagnostico_cita FOREIGN KEY (cita_id)
        REFERENCES app.cita (id_cita) ON DELETE CASCADE ON UPDATE RESTRICT
);
COMMENT ON TABLE clinica.diagnostico IS 'Síntomas y respuesta de la IA para una cita';

-- ---------------------------------------------------------------------
-- Historia clínica que registra el médico en la app.
-- ---------------------------------------------------------------------
CREATE TABLE clinica.historia_clinica (
    id             INTEGER GENERATED ALWAYS AS IDENTITY,
    cita_id        INTEGER   NOT NULL,
    paciente_id    INTEGER   NOT NULL,
    medico_id      INTEGER   NOT NULL,
    anamnesis      TEXT,
    examen_fisico  TEXT,
    diagnostico    TEXT,
    tratamiento    TEXT,
    observaciones  TEXT,
    fecha_registro TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_historia_clinica PRIMARY KEY (id),
    CONSTRAINT fk_historia_clinica_cita FOREIGN KEY (cita_id)
        REFERENCES app.cita (id_cita) ON DELETE CASCADE ON UPDATE RESTRICT,
    CONSTRAINT fk_historia_clinica_paciente FOREIGN KEY (paciente_id)
        REFERENCES app.paciente (id_paciente) ON DELETE CASCADE ON UPDATE RESTRICT,
    CONSTRAINT fk_historia_clinica_medico FOREIGN KEY (medico_id)
        REFERENCES app.medico (id_medico) ON DELETE CASCADE ON UPDATE RESTRICT
);
COMMENT ON TABLE clinica.historia_clinica IS 'Historia clínica registrada por el médico en la app';

-- ---------------------------------------------------------------------
-- Órdenes médicas (exámenes, medicamentos, procedimientos) de una cita.
-- ---------------------------------------------------------------------
CREATE TABLE clinica.orden_medica (
    id                  INTEGER GENERATED ALWAYS AS IDENTITY,
    cita_id             INTEGER     NOT NULL,
    paciente_id         INTEGER     NOT NULL,
    medico_id           INTEGER     NOT NULL,
    historia_clinica_id INTEGER,
    tipo                VARCHAR(30) NOT NULL,
    descripcion         TEXT        NOT NULL,
    observaciones       TEXT,
    estado              VARCHAR(20) NOT NULL DEFAULT 'ACTIVA',
    fecha_registro      TIMESTAMP   NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_orden_medica PRIMARY KEY (id),
    CONSTRAINT fk_orden_medica_cita FOREIGN KEY (cita_id)
        REFERENCES app.cita (id_cita) ON DELETE CASCADE ON UPDATE RESTRICT,
    CONSTRAINT fk_orden_medica_paciente FOREIGN KEY (paciente_id)
        REFERENCES app.paciente (id_paciente) ON DELETE CASCADE ON UPDATE RESTRICT,
    CONSTRAINT fk_orden_medica_medico FOREIGN KEY (medico_id)
        REFERENCES app.medico (id_medico) ON DELETE CASCADE ON UPDATE RESTRICT,
    CONSTRAINT fk_orden_medica_historia FOREIGN KEY (historia_clinica_id)
        REFERENCES clinica.historia_clinica (id) ON DELETE SET NULL ON UPDATE RESTRICT
);
COMMENT ON TABLE clinica.orden_medica IS 'Órdenes médicas emitidas en una cita';

-- ---------------------------------------------------------------------
-- Remisión a un especialista.
-- ---------------------------------------------------------------------
CREATE TABLE clinica.remision (
    id                     INTEGER GENERATED ALWAYS AS IDENTITY,
    cita_id                INTEGER      NOT NULL,
    paciente_id            INTEGER      NOT NULL,
    medico_remitente_id    INTEGER      NOT NULL,
    medico_especialista_id INTEGER,
    especialidad_destino   VARCHAR(100) NOT NULL,
    motivo_remision        TEXT         NOT NULL,
    observaciones          TEXT,
    estado                 VARCHAR(30)  NOT NULL DEFAULT 'PENDIENTE',
    fecha_registro         TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_remision PRIMARY KEY (id),
    CONSTRAINT fk_remision_cita FOREIGN KEY (cita_id)
        REFERENCES app.cita (id_cita) ON DELETE CASCADE ON UPDATE RESTRICT,
    CONSTRAINT fk_remision_paciente FOREIGN KEY (paciente_id)
        REFERENCES app.paciente (id_paciente) ON DELETE CASCADE ON UPDATE RESTRICT,
    CONSTRAINT fk_remision_medico_remitente FOREIGN KEY (medico_remitente_id)
        REFERENCES app.medico (id_medico) ON DELETE CASCADE ON UPDATE RESTRICT,
    CONSTRAINT fk_remision_medico_especialista FOREIGN KEY (medico_especialista_id)
        REFERENCES app.medico (id_medico) ON DELETE SET NULL ON UPDATE RESTRICT
);
COMMENT ON TABLE clinica.remision IS 'Remisiones de un paciente a otra especialidad';

-- ---------------------------------------------------------------------
-- Consulta del especialista que atiende una remisión.
-- ---------------------------------------------------------------------
CREATE TABLE clinica.consulta_especializada (
    id                     INTEGER GENERATED ALWAYS AS IDENTITY,
    remision_id            INTEGER     NOT NULL,
    paciente_id            INTEGER     NOT NULL,
    medico_especialista_id INTEGER     NOT NULL,
    motivo_consulta        TEXT,
    hallazgos              TEXT,
    diagnostico            TEXT,
    tratamiento            TEXT,
    evolucion              TEXT,
    observaciones          TEXT,
    estado                 VARCHAR(20) NOT NULL DEFAULT 'ACTIVA',
    fecha_registro         TIMESTAMP   NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_consulta_especializada PRIMARY KEY (id),
    CONSTRAINT fk_consulta_especializada_remision FOREIGN KEY (remision_id)
        REFERENCES clinica.remision (id) ON DELETE CASCADE ON UPDATE RESTRICT,
    CONSTRAINT fk_consulta_especializada_paciente FOREIGN KEY (paciente_id)
        REFERENCES app.paciente (id_paciente) ON DELETE CASCADE ON UPDATE RESTRICT,
    CONSTRAINT fk_consulta_especializada_medico FOREIGN KEY (medico_especialista_id)
        REFERENCES app.medico (id_medico) ON DELETE CASCADE ON UPDATE RESTRICT
);
COMMENT ON TABLE clinica.consulta_especializada IS 'Consulta del especialista sobre una remisión';

-- ---------------------------------------------------------------------
-- Órdenes que emite el especialista.
-- ---------------------------------------------------------------------
CREATE TABLE clinica.orden_especializada (
    id                        INTEGER GENERATED ALWAYS AS IDENTITY,
    consulta_especializada_id INTEGER     NOT NULL,
    paciente_id               INTEGER     NOT NULL,
    medico_id                 INTEGER     NOT NULL,
    tipo                      VARCHAR(30) NOT NULL,
    descripcion               TEXT        NOT NULL,
    observaciones             TEXT,
    estado                    VARCHAR(20) NOT NULL DEFAULT 'ACTIVA',
    fecha_registro            TIMESTAMP   NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_orden_especializada PRIMARY KEY (id),
    CONSTRAINT fk_orden_especializada_consulta FOREIGN KEY (consulta_especializada_id)
        REFERENCES clinica.consulta_especializada (id) ON DELETE CASCADE ON UPDATE RESTRICT,
    CONSTRAINT fk_orden_especializada_paciente FOREIGN KEY (paciente_id)
        REFERENCES app.paciente (id_paciente) ON DELETE CASCADE ON UPDATE RESTRICT,
    CONSTRAINT fk_orden_especializada_medico FOREIGN KEY (medico_id)
        REFERENCES app.medico (id_medico) ON DELETE CASCADE ON UPDATE RESTRICT
);
COMMENT ON TABLE clinica.orden_especializada IS 'Órdenes emitidas en una consulta especializada';

-- ---------------------------------------------------------------------
-- Alta médica que cierra una remisión.
-- ---------------------------------------------------------------------
CREATE TABLE clinica.alta_medica (
    id                            INTEGER GENERATED ALWAYS AS IDENTITY,
    remision_id                   INTEGER     NOT NULL,
    consulta_especializada_id     INTEGER     NOT NULL,
    paciente_id                   INTEGER     NOT NULL,
    medico_especialista_id        INTEGER     NOT NULL,
    diagnostico_final             TEXT,
    tipo_alta                     VARCHAR(30) NOT NULL,
    indicaciones_paciente         TEXT,
    indicaciones_medico_remitente TEXT,
    observaciones                 TEXT,
    fecha_alta                    DATE        NOT NULL,
    fecha_registro                TIMESTAMP   NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_alta_medica PRIMARY KEY (id),
    CONSTRAINT fk_alta_medica_remision FOREIGN KEY (remision_id)
        REFERENCES clinica.remision (id) ON DELETE CASCADE ON UPDATE RESTRICT,
    CONSTRAINT fk_alta_medica_consulta FOREIGN KEY (consulta_especializada_id)
        REFERENCES clinica.consulta_especializada (id) ON DELETE CASCADE ON UPDATE RESTRICT,
    CONSTRAINT fk_alta_medica_paciente FOREIGN KEY (paciente_id)
        REFERENCES app.paciente (id_paciente) ON DELETE CASCADE ON UPDATE RESTRICT,
    CONSTRAINT fk_alta_medica_medico FOREIGN KEY (medico_especialista_id)
        REFERENCES app.medico (id_medico) ON DELETE CASCADE ON UPDATE RESTRICT
);
COMMENT ON TABLE clinica.alta_medica IS 'Alta médica que cierra una remisión';

-- ---------------------------------------------------------------------
-- Autodiagnóstico que el paciente hace desde su portal.
-- ---------------------------------------------------------------------
CREATE TABLE clinica.autodiagnostico (
    id             INTEGER GENERATED ALWAYS AS IDENTITY,
    paciente_id    INTEGER      NOT NULL,
    sintomas       TEXT         NOT NULL,
    resultado_ia   TEXT,
    imagen_path    VARCHAR(500),
    fecha_registro TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_autodiagnostico PRIMARY KEY (id),
    CONSTRAINT fk_autodiagnostico_paciente FOREIGN KEY (paciente_id)
        REFERENCES app.paciente (id_paciente) ON DELETE CASCADE ON UPDATE RESTRICT
);
COMMENT ON TABLE clinica.autodiagnostico IS 'Autodiagnósticos del paciente con la respuesta de la IA';

-- Índices para las búsquedas que hace la app (por cita, paciente y médico).
CREATE INDEX idx_diagnostico_cita            ON clinica.diagnostico (cita_id);
CREATE INDEX idx_historia_clinica_cita       ON clinica.historia_clinica (cita_id);
CREATE INDEX idx_historia_clinica_paciente   ON clinica.historia_clinica (paciente_id);
CREATE INDEX idx_orden_medica_cita           ON clinica.orden_medica (cita_id);
CREATE INDEX idx_remision_paciente           ON clinica.remision (paciente_id);
CREATE INDEX idx_remision_especialista       ON clinica.remision (medico_especialista_id);
CREATE INDEX idx_autodiagnostico_paciente    ON clinica.autodiagnostico (paciente_id);
CREATE INDEX idx_usuario_paciente            ON clinica.usuario (paciente_id);
CREATE INDEX idx_usuario_medico              ON clinica.usuario (medico_id);

-- ---------------------------------------------------------------------
-- Usuarios iniciales (los mismos de la versión MySQL).
--   admin  / admin123   (SHA-256)
--   medico / medico123  (SHA-256)
-- ---------------------------------------------------------------------
INSERT INTO clinica.usuario (username, password_hash, rol) VALUES
('admin',  '240be518fabd2724ddb6f04eeb1da5967448d7e831c08c8fa822809f74c720a9', 'ADMIN'),
('medico', '673ab82a6530ee3bd9b04ee72a4d66afa7fa059aedc685cf44e35d29d90ebafa', 'MEDICO');

-- ---------------------------------------------------------------------
-- Privilegios del rol de la aplicación (rol_app_clinex, creado por el
-- proyecto). Ya hereda de recepción, médico y facturación lo que esos
-- perfiles hacen sobre app; aquí se agrega solo lo que la app necesita
-- además: administrar médicos y especialidades, y todo el esquema clinica.
-- ---------------------------------------------------------------------
GRANT INSERT, UPDATE ON app.medico TO rol_app_clinex;
GRANT INSERT ON app.especialidad TO rol_app_clinex;
GRANT INSERT, UPDATE, DELETE ON app.medico_especialidad TO rol_app_clinex;
GRANT UPDATE ON app.cita TO rol_app_clinex;   -- reprogramar citas (recepción ya tiene UPDATE; se deja explícito)

GRANT USAGE ON SCHEMA clinica TO rol_app_clinex;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA clinica TO rol_app_clinex;

-- Comprobación final: cuántos objetos quedaron.
SELECT 'clinica' AS esquema, count(*) AS tablas
FROM pg_tables WHERE schemaname = 'clinica';
