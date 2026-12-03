-- =====================================================================
-- 06_seguridad.sql
-- Auditoría, roles y privilegios.
-- Contraseña del rol de aplicación: NO está escrita aquí. Se toma de la
-- variable de psql app_password:
--     psql ... -v app_password='mi_clave' -f 00_instalar.sql
-- Si no se define, se usa un valor de EJEMPLO que debe cambiarse antes de usar el rol.
-- =====================================================================

-- ---------------------------------------------------------------------
-- Auditoría: audit.fn_auditar registra quién, cuándo, qué operación y los
-- valores antes y después. SECURITY DEFINER: los usuarios finales no tienen
-- permiso sobre el esquema audit; el trigger escribe con los privilegios del
-- dueño. El nombre de la columna llave llega como argumento del trigger.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION audit.fn_auditar()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, audit
AS $$
DECLARE
    v_antes   JSONB := CASE WHEN TG_OP IN ('UPDATE', 'DELETE') THEN to_jsonb(OLD) END;
    v_despues JSONB := CASE WHEN TG_OP IN ('INSERT', 'UPDATE') THEN to_jsonb(NEW) END;
BEGIN
    INSERT INTO audit.registro_auditoria
           (tabla, operacion, id_afectado, usuario_sesion, rol_activo, datos_anteriores, datos_nuevos)
    VALUES (TG_TABLE_NAME, TG_OP,
            COALESCE(v_despues, v_antes) ->> TG_ARGV[0],
            session_user, current_setting('role'), v_antes, v_despues);
    RETURN NULL;   -- trigger AFTER: el valor de retorno se ignora
END;
$$;
COMMENT ON FUNCTION audit.fn_auditar() IS 'Trigger genérico de auditoría (recibe el nombre de la llave primaria)';

-- Triggers de auditoría sobre las tablas críticas: pacientes, citas y facturas.
DROP TRIGGER IF EXISTS trg_paciente_auditar ON app.paciente;
CREATE TRIGGER trg_paciente_auditar
    AFTER INSERT OR UPDATE OR DELETE ON app.paciente
    FOR EACH ROW EXECUTE FUNCTION audit.fn_auditar('id_paciente');

DROP TRIGGER IF EXISTS trg_cita_auditar ON app.cita;
CREATE TRIGGER trg_cita_auditar
    AFTER INSERT OR UPDATE OR DELETE ON app.cita
    FOR EACH ROW EXECUTE FUNCTION audit.fn_auditar('id_cita');

DROP TRIGGER IF EXISTS trg_factura_auditar ON app.factura;
CREATE TRIGGER trg_factura_auditar
    AFTER INSERT OR UPDATE OR DELETE ON app.factura
    FOR EACH ROW EXECUTE FUNCTION audit.fn_auditar('id_factura');

-- ---------------------------------------------------------------------
-- Roles. Los roles pertenecen al servidor, no a la base. Para poder
-- reinstalar (incluso en otra base del mismo servidor) no se eliminan: si ya
-- existen, solo se les quitan los privilegios que tuvieran en ESTA base
-- (DROP OWNED BY) y luego se vuelven a otorgar más abajo.
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_rol TEXT;
BEGIN
    FOREACH v_rol IN ARRAY ARRAY['rol_app_clinex', 'rol_recepcion', 'rol_medico', 'rol_facturacion', 'rol_gerencia'] LOOP
        IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = v_rol) THEN
            EXECUTE format('DROP OWNED BY %I', v_rol);
        END IF;
    END LOOP;
END $$;

-- Roles de grupo (NOLOGIN): representan perfiles del negocio, no personas.
--   rol_recepcion: registra pacientes y agenda citas
--   rol_medico: atiende consultas, diagnostica y receta
--   rol_facturacion: factura y registra pagos
--   rol_gerencia: consulta informes y auditoría, sin tocar datos
DO $$
DECLARE
    v_rol TEXT;
BEGIN
    FOREACH v_rol IN ARRAY ARRAY['rol_recepcion', 'rol_medico', 'rol_facturacion', 'rol_gerencia'] LOOP
        IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = v_rol) THEN
            EXECUTE format('CREATE ROLE %I NOLOGIN', v_rol);
        END IF;
    END LOOP;
END $$;
COMMENT ON ROLE rol_recepcion   IS 'Recepción: pacientes y citas';
COMMENT ON ROLE rol_medico      IS 'Médicos: consultas, diagnósticos y prescripciones';
COMMENT ON ROLE rol_facturacion IS 'Facturación: facturas y su detalle';
COMMENT ON ROLE rol_gerencia    IS 'Gerencia: informes y auditoría (solo lectura)';

-- Rol de la aplicación (LOGIN, sin superusuario): es el que usaría el programa para conectarse.
-- La contraseña viene de la variable de psql app_password (valor de ejemplo si no se define).
\if :{?app_password}
\else
\set app_password 'EJEMPLO_cambiar_esta_clave'
\endif
SELECT NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'rol_app_clinex') AS crear_app \gset
\if :crear_app
CREATE ROLE rol_app_clinex LOGIN PASSWORD :'app_password'
    NOSUPERUSER NOCREATEDB NOCREATEROLE INHERIT;   -- INHERIT: hereda los privilegios de los roles de grupo
\else
ALTER ROLE rol_app_clinex LOGIN PASSWORD :'app_password'
    NOSUPERUSER NOCREATEDB NOCREATEROLE INHERIT;
\endif
COMMENT ON ROLE rol_app_clinex IS 'Rol de conexión de la aplicación CLINEX (nunca el administrador)';

-- La aplicación es miembro de los perfiles que necesita (no de gerencia).
GRANT rol_recepcion, rol_medico, rol_facturacion TO rol_app_clinex;

-- ---------------------------------------------------------------------
-- Privilegios. Se parte de cero: nada para PUBLIC.
-- ---------------------------------------------------------------------
REVOKE ALL ON SCHEMA app, staging, audit, reportes FROM PUBLIC;
REVOKE ALL ON ALL TABLES    IN SCHEMA app, staging, audit, reportes FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA app, audit FROM PUBLIC;
REVOKE ALL ON ALL PROCEDURES IN SCHEMA app FROM PUBLIC;

-- Acceso a los esquemas (USAGE). audit solo para gerencia; staging solo para el dueño.
GRANT USAGE ON SCHEMA app, reportes TO rol_recepcion, rol_medico, rol_facturacion, rol_gerencia;
GRANT USAGE ON SCHEMA audit TO rol_gerencia;
GRANT USAGE ON SCHEMA app, reportes TO rol_app_clinex;   -- directo: la aplicación entra a los esquemas de trabajo

-- rol_recepcion: registra y modifica pacientes y citas; consulta médicos y consultorios.
GRANT SELECT, INSERT, UPDATE ON app.paciente, app.cita TO rol_recepcion;
GRANT SELECT ON app.medico, app.especialidad, app.medico_especialidad, app.consultorio TO rol_recepcion;
GRANT SELECT ON reportes.v_citas_medico_mes, reportes.v_ocupacion_consultorio TO rol_recepcion;

-- rol_medico: consulta pacientes y citas, cambia el estado de la cita, registra consulta,
-- diagnósticos y prescripciones. No toca facturación ni precios.
GRANT SELECT ON app.paciente, app.cita, app.medico, app.especialidad, app.medico_especialidad,
                app.consultorio, app.enfermedad, app.medicamento TO rol_medico;
GRANT UPDATE (estado) ON app.cita TO rol_medico;
GRANT SELECT, INSERT, UPDATE ON app.consulta, app.consulta_diagnostico, app.prescripcion TO rol_medico;
GRANT SELECT ON reportes.v_diagnosticos_frecuentes, reportes.v_medicamentos_recetados, reportes.v_stock_bajo TO rol_medico;

-- rol_facturacion: factura y registra pagos; lee pacientes, citas y tarifas.
GRANT SELECT ON app.paciente, app.cita, app.servicio TO rol_facturacion;
GRANT SELECT, INSERT, UPDATE ON app.factura, app.factura_detalle TO rol_facturacion;
GRANT SELECT ON reportes.v_ingresos_mes TO rol_facturacion;
GRANT EXECUTE ON PROCEDURE app.pr_facturar_cita(INTEGER, INTEGER) TO rol_facturacion;
GRANT EXECUTE ON FUNCTION app.fn_total_factura(INTEGER) TO rol_facturacion;   -- lo usa trg_detalle_total

-- Funciones auxiliares de lectura disponibles para los perfiles operativos.
GRANT EXECUTE ON FUNCTION app.fn_edad(DATE, DATE) TO rol_recepcion, rol_medico, rol_facturacion;

-- rol_gerencia: solo lectura de informes y auditoría.
GRANT SELECT ON ALL TABLES IN SCHEMA reportes TO rol_gerencia;
GRANT SELECT ON audit.registro_auditoria TO rol_gerencia;

-- ---------------------------------------------------------------------
-- Comprobación de la auditoría: se hace una operación real sobre una tabla
-- auditada (no cambia ningún dato) para dejar el primer registro y verificar
-- que el trigger funciona. Si no queda registro, la instalación se detiene.
-- ---------------------------------------------------------------------
UPDATE app.paciente SET activo = TRUE WHERE id_paciente = 1;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM audit.registro_auditoria) THEN
        RAISE EXCEPTION 'La auditoría no registró la operación de comprobación';
    END IF;
END $$;
