-- =====================================================================
-- 05_programacion.sql
-- Funciones, procedimientos y triggers de reglas de negocio.
-- Convención: fn_ (funciones, incluidas las de trigger), pr_ (procedimientos), trg_ (triggers).
-- La auditoría (audit.fn_auditar y sus triggers) está en 06_seguridad.sql.
-- =====================================================================

-- ---------------------------------------------------------------------
-- fn_edad: calcula los años cumplidos entre una fecha de nacimiento y una
-- fecha de referencia (por defecto, hoy).
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.fn_edad(p_fecha_nacimiento DATE, p_referencia DATE DEFAULT CURRENT_DATE)
RETURNS INTEGER
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT date_part('year', age(p_referencia, p_fecha_nacimiento))::integer;
$$;
COMMENT ON FUNCTION app.fn_edad(DATE, DATE) IS 'Años cumplidos a una fecha de referencia';

-- ---------------------------------------------------------------------
-- fn_total_factura: suma el detalle de una factura (cantidad x valor unitario).
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.fn_total_factura(p_id_factura INTEGER)
RETURNS NUMERIC
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_total NUMERIC(12,2);
BEGIN
    -- Si la factura no tiene detalle, el total es cero (COALESCE evita devolver NULL).
    SELECT COALESCE(SUM(d.cantidad * d.valor_unitario), 0)
      INTO v_total
      FROM app.factura_detalle d
     WHERE d.id_factura = p_id_factura;
    RETURN v_total;
END;
$$;
COMMENT ON FUNCTION app.fn_total_factura(INTEGER) IS 'Total de una factura calculado desde su detalle';

-- ---------------------------------------------------------------------
-- Regla: una cita que ya terminó (COMPLETADA, CANCELADA o NO_ASISTIO) no se
-- reabre, y una cita futura no puede marcarse como COMPLETADA.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.fn_trg_cita_estado()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.estado IN ('COMPLETADA', 'CANCELADA', 'NO_ASISTIO') AND NEW.estado <> OLD.estado THEN
        RAISE EXCEPTION 'La cita % ya está en estado final (%) y no puede pasar a %',
            OLD.id_cita, OLD.estado, NEW.estado
            USING ERRCODE = 'check_violation';
    END IF;
    IF NEW.estado = 'COMPLETADA' AND NEW.fecha_hora > CURRENT_TIMESTAMP THEN
        RAISE EXCEPTION 'No se puede completar la cita % porque su fecha es futura (%)',
            NEW.id_cita, NEW.fecha_hora
            USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_cita_estado ON app.cita;
CREATE TRIGGER trg_cita_estado
    BEFORE UPDATE OF estado ON app.cita
    FOR EACH ROW EXECUTE FUNCTION app.fn_trg_cita_estado();

-- ---------------------------------------------------------------------
-- Regla: una factura PAGADA o ANULADA no se modifica, y solo se puede
-- eliminar una factura EMITIDA.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.fn_trg_factura_bloquear()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        IF OLD.estado <> 'EMITIDA' THEN
            RAISE EXCEPTION 'No se puede eliminar la factura % en estado %', OLD.id_factura, OLD.estado
                USING ERRCODE = 'check_violation';
        END IF;
        RETURN OLD;
    END IF;
    -- UPDATE: solo se permite cambiar una factura que sigue EMITIDA.
    IF OLD.estado IN ('PAGADA', 'ANULADA') THEN
        RAISE EXCEPTION 'La factura % está % y no se modifica', OLD.id_factura, OLD.estado
            USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_factura_bloquear ON app.factura;
CREATE TRIGGER trg_factura_bloquear
    BEFORE UPDATE OR DELETE ON app.factura
    FOR EACH ROW EXECUTE FUNCTION app.fn_trg_factura_bloquear();

-- ---------------------------------------------------------------------
-- Dato derivado: el total de la factura se recalcula cada vez que cambia su
-- detalle. El UPDATE sobre factura dispara trg_factura_bloquear, así que el
-- detalle de una factura pagada o anulada tampoco se puede cambiar.
-- No hay recursión: este trigger está en factura_detalle y escribe en factura.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.fn_trg_detalle_total()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_id INTEGER := COALESCE(NEW.id_factura, OLD.id_factura);
BEGIN
    UPDATE app.factura SET total = app.fn_total_factura(v_id) WHERE id_factura = v_id;
    -- Si el detalle cambió de factura, también se recalcula la factura anterior.
    IF TG_OP = 'UPDATE' AND OLD.id_factura <> NEW.id_factura THEN
        UPDATE app.factura SET total = app.fn_total_factura(OLD.id_factura) WHERE id_factura = OLD.id_factura;
    END IF;
    RETURN NULL;   -- trigger AFTER: el valor de retorno se ignora
END;
$$;

DROP TRIGGER IF EXISTS trg_detalle_total ON app.factura_detalle;
CREATE TRIGGER trg_detalle_total
    AFTER INSERT OR UPDATE OR DELETE ON app.factura_detalle
    FOR EACH ROW EXECUTE FUNCTION app.fn_trg_detalle_total();

-- ---------------------------------------------------------------------
-- Dato derivado: al recetar un medicamento se descuenta del inventario.
-- Si no hay existencias suficientes se rechaza la prescripción.
-- SECURITY DEFINER: el médico no necesita permiso directo para modificar el
-- stock; solo puede hacerlo recetando.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.fn_trg_prescripcion_stock()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, app
AS $$
BEGIN
    -- El UPDATE condicionado es atómico: si dos médicos recetan a la vez, no se vende lo que no hay.
    UPDATE app.medicamento
       SET stock = stock - NEW.cantidad
     WHERE id_medicamento = NEW.id_medicamento
       AND stock >= NEW.cantidad;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Stock insuficiente del medicamento % para entregar % unidades',
            NEW.id_medicamento, NEW.cantidad
            USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_prescripcion_stock ON app.prescripcion;
CREATE TRIGGER trg_prescripcion_stock
    BEFORE INSERT ON app.prescripcion
    FOR EACH ROW EXECUTE FUNCTION app.fn_trg_prescripcion_stock();

-- ---------------------------------------------------------------------
-- pr_facturar_cita: genera la factura de una cita completada con un servicio.
-- Es atómico: si cualquier validación falla, RAISE EXCEPTION deshace todo lo
-- que el procedimiento hizo. El bloque BEGIN ... EXCEPTION interno actúa como
-- un SAVEPOINT implícito para dar un mensaje claro si falla el detalle.
-- La transacción (BEGIN/COMMIT) la controla quien llama (ver 99_pruebas.sql).
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE app.pr_facturar_cita(p_id_cita INTEGER, p_id_servicio INTEGER DEFAULT 1)
LANGUAGE plpgsql
AS $$
DECLARE
    v_cita       app.cita%ROWTYPE;
    v_precio     NUMERIC(12,2);
    v_id_factura INTEGER;
    v_numero     VARCHAR(20);
BEGIN
    SELECT * INTO v_cita FROM app.cita WHERE id_cita = p_id_cita;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'La cita % no existe', p_id_cita;
    END IF;
    IF v_cita.estado <> 'COMPLETADA' THEN
        RAISE EXCEPTION 'Solo se facturan citas COMPLETADAS (la cita % está %)', p_id_cita, v_cita.estado;
    END IF;
    IF EXISTS (SELECT 1 FROM app.factura WHERE id_cita = p_id_cita) THEN
        RAISE EXCEPTION 'La cita % ya fue facturada', p_id_cita;
    END IF;
    SELECT precio INTO v_precio FROM app.servicio WHERE id_servicio = p_id_servicio;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'El servicio % no existe', p_id_servicio;
    END IF;

    -- Consecutivo: FAC-AAAA- seguido del siguiente número de seis dígitos.
    v_numero := 'FAC-' || to_char(CURRENT_DATE, 'YYYY') || '-' ||
                lpad((COALESCE((SELECT max(substr(numero, 10)::integer) FROM app.factura
                                 WHERE numero ~ '^FAC-[0-9]{4}-[0-9]+$'), 0) + 1)::text, 6, '0');

    INSERT INTO app.factura (numero, id_cita, id_paciente, fecha_emision)
    VALUES (v_numero, p_id_cita, v_cita.id_paciente, CURRENT_DATE)
    RETURNING id_factura INTO v_id_factura;

    BEGIN
        INSERT INTO app.factura_detalle (id_factura, id_servicio, cantidad, valor_unitario)
        VALUES (v_id_factura, p_id_servicio, 1, v_precio);   -- trg_detalle_total calcula el total
    EXCEPTION WHEN OTHERS THEN
        RAISE EXCEPTION 'No se pudo registrar el detalle de la factura de la cita %: %', p_id_cita, SQLERRM;
    END;
END;
$$;
COMMENT ON PROCEDURE app.pr_facturar_cita(INTEGER, INTEGER) IS 'Factura una cita completada con el servicio indicado';
