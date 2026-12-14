package com.mediconsult.beta.dao.impl;

import com.mediconsult.beta.dao.interfaces.ICitaDAO;
import com.mediconsult.beta.model.Cita;
import com.mediconsult.beta.util.ConexionDB;
import com.mediconsult.beta.util.ErrorBD;

import java.sql.*;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.LocalTime;
import java.util.ArrayList;
import java.util.List;
import java.util.Optional;

/**
 * Persistencia de citas sobre la base del proyecto (PostgreSQL).
 *
 * <p><strong>Citas agendadas</strong> → {@code app.cita}. La fecha y la hora de la app
 * se guardan juntas en {@code fecha_hora}, y el consultorio se asigna solo (el primero
 * libre a esa hora, conservando el que ya tenía si sigue libre). Los estados se
 * traducen así: PENDIENTE de la app = PROGRAMADA del proyecto; NO_ASISTIO del proyecto
 * se muestra como CANCELADA.</p>
 *
 * <p><strong>Solicitudes</strong> del portal del paciente (estado SOLICITUD) →
 * {@code clinica.solicitud_cita}, porque todavía no tienen médico, fecha ni consultorio.
 * Para que sus ids no choquen con los de las citas, la app las ve con id negativo
 * (la solicitud 7 es la cita -7). Al aprobarla se crea la cita en {@code app.cita}
 * y la solicitud se borra, en una sola transacción.</p>
 *
 * <p>Las reglas del proyecto siguen activas: un médico, un paciente o un consultorio
 * no pueden tener dos citas a la misma hora (aunque una esté cancelada), una cita
 * terminada no se reabre y una cita futura no se puede completar. Si una regla
 * rechaza la operación, el mensaje llega al formulario.</p>
 */
public class CitaDAOImpl implements ICitaDAO {

    private final Connection conn;

    public CitaDAOImpl() {
        this.conn = ConexionDB.getInstance().getConexion();
    }

    // ── Escritura ──────────────────────────────────────────────────────────

    @Override
    public void guardar(Cita cita) {
        try {
            if (Cita.ESTADO_SOLICITUD.equals(cita.getEstado())) {
                cita.setId(-insertarSolicitud(cita));
            } else {
                cita.setId(insertarCita(cita));
            }
        } catch (SQLException e) {
            throw ErrorBD.traducir("guardar cita", e);
        }
    }

    @Override
    public void actualizar(Cita cita) {
        try {
            if (cita.getId() < 0) {
                actualizarSolicitud(cita);
            } else {
                actualizarCita(cita);
            }
        } catch (SQLException e) {
            throw ErrorBD.traducir("actualizar cita", e);
        }
    }

    @Override
    public void eliminar(int id) {
        String sql = id < 0
                ? "DELETE FROM clinica.solicitud_cita WHERE id = ?"
                : "DELETE FROM app.cita WHERE id_cita = ?";
        try (PreparedStatement ps = conn.prepareStatement(sql)) {
            ps.setInt(1, Math.abs(id));
            ps.executeUpdate();
        } catch (SQLException e) {
            throw ErrorBD.traducir("eliminar cita", e);
        }
    }

    // ── Lectura ────────────────────────────────────────────────────────────

    @Override
    public Optional<Cita> buscarPorId(int id) {
        List<Cita> lista = id < 0
                ? consultar(SELECT_SOLICITUD + " WHERE s.id = ?", -id)
                : consultar(SELECT_CITA + " WHERE c.id_cita = ?", id);
        return lista.isEmpty() ? Optional.empty() : Optional.of(lista.get(0));
    }

    @Override
    public List<Cita> listarTodos() {
        return consultar("SELECT * FROM (" + SELECT_CITA + " UNION ALL " + SELECT_SOLICITUD + ") t " +
                         "ORDER BY t.fecha DESC NULLS LAST, t.hora DESC NULLS LAST");
    }

    @Override
    public List<Cita> listarPorPaciente(int pacienteId) {
        return consultar("SELECT * FROM (" + SELECT_CITA + " WHERE c.id_paciente = ? UNION ALL " +
                         SELECT_SOLICITUD + " WHERE s.paciente_id = ?) t " +
                         "ORDER BY t.fecha DESC NULLS LAST, t.hora DESC NULLS LAST",
                         pacienteId, pacienteId);
    }

    @Override
    public List<Cita> listarPorMedico(int medicoId) {
        return consultar(SELECT_CITA + " WHERE c.id_medico = ? ORDER BY c.fecha_hora", medicoId);
    }

    @Override
    public List<Cita> listarSolicitudes() {
        return consultar(SELECT_SOLICITUD + " ORDER BY s.id DESC");
    }

    @Override
    public boolean existeCitaEnFecha(int medicoId, LocalDate fecha) {
        String sql = "SELECT EXISTS (SELECT 1 FROM app.cita WHERE id_medico = ? " +
                     "AND fecha_hora::date = ? AND estado <> 'CANCELADA')";
        try (PreparedStatement ps = conn.prepareStatement(sql)) {
            ps.setInt(1, medicoId);
            ps.setDate(2, Date.valueOf(fecha));
            try (ResultSet rs = ps.executeQuery()) {
                rs.next();
                return rs.getBoolean(1);
            }
        } catch (SQLException e) {
            throw ErrorBD.traducir("verificar disponibilidad", e);
        }
    }

    /**
     * Cuenta también las citas canceladas: en la base del proyecto la regla
     * uq_cita_medico_fecha_hora no deja reutilizar esa hora.
     */
    @Override
    public boolean existeCitaEnFechaHora(int medicoId, LocalDate fecha, String hora) {
        String sql = "SELECT EXISTS (SELECT 1 FROM app.cita WHERE id_medico = ? AND fecha_hora = ?)";
        try (PreparedStatement ps = conn.prepareStatement(sql)) {
            ps.setInt(1, medicoId);
            ps.setTimestamp(2, fechaHora(fecha, hora));
            try (ResultSet rs = ps.executeQuery()) {
                rs.next();
                return rs.getBoolean(1);
            }
        } catch (SQLException e) {
            throw ErrorBD.traducir("verificar hora", e);
        }
    }

    /** Horas ya tomadas por el médico ese día (incluidas las canceladas; ver arriba). */
    @Override
    public List<String> horasOcupadasEnFecha(int medicoId, LocalDate fecha) {
        String sql = "SELECT to_char(fecha_hora, 'HH24:MI') FROM app.cita " +
                     "WHERE id_medico = ? AND fecha_hora::date = ? ORDER BY fecha_hora";
        List<String> horas = new ArrayList<>();
        try (PreparedStatement ps = conn.prepareStatement(sql)) {
            ps.setInt(1, medicoId);
            ps.setDate(2, Date.valueOf(fecha));
            try (ResultSet rs = ps.executeQuery()) {
                while (rs.next()) horas.add(rs.getString(1));
            }
        } catch (SQLException e) {
            throw ErrorBD.traducir("listar horas ocupadas", e);
        }
        return horas;
    }

    // ── Auxiliares de escritura ────────────────────────────────────────────

    private int insertarSolicitud(Cita cita) throws SQLException {
        try (PreparedStatement ps = conn.prepareStatement(
                "INSERT INTO clinica.solicitud_cita (paciente_id, motivo) VALUES (?, ?) RETURNING id")) {
            ps.setInt(1, cita.getPacienteId());
            ps.setString(2, recortar(cita.getMotivo()));
            try (ResultSet rs = ps.executeQuery()) {
                rs.next();
                return rs.getInt(1);
            }
        }
    }

    private int insertarCita(Cita cita) throws SQLException {
        validarAgendable(cita);
        Timestamp fh = fechaHora(cita.getFecha(), cita.getHora());
        int consultorio = consultorioLibre(fh, 0);
        try (PreparedStatement ps = conn.prepareStatement(
                "INSERT INTO app.cita (id_paciente, id_medico, id_consultorio, fecha_hora, estado, motivo) " +
                "VALUES (?, ?, ?, ?, ?, ?) RETURNING id_cita")) {
            ps.setInt(1, cita.getPacienteId());
            ps.setInt(2, cita.getMedicoId());
            ps.setInt(3, consultorio);
            ps.setTimestamp(4, fh);
            ps.setString(5, estadoBD(cita.getEstado()));
            ps.setString(6, motivoBD(cita.getMotivo()));
            try (ResultSet rs = ps.executeQuery()) {
                rs.next();
                return rs.getInt(1);
            }
        }
    }

    /** Una solicitud que sigue como SOLICITUD solo cambia su motivo; si ya se aprobó, pasa a app.cita. */
    private void actualizarSolicitud(Cita cita) throws SQLException {
        int solicitudId = -cita.getId();
        if (Cita.ESTADO_SOLICITUD.equals(cita.getEstado())) {
            try (PreparedStatement ps = conn.prepareStatement(
                    "UPDATE clinica.solicitud_cita SET motivo = ? WHERE id = ?")) {
                ps.setString(1, recortar(cita.getMotivo()));
                ps.setInt(2, solicitudId);
                ps.executeUpdate();
            }
            return;
        }
        try {
            conn.setAutoCommit(false);
            int nuevoId = insertarCita(cita);
            try (PreparedStatement ps = conn.prepareStatement(
                    "DELETE FROM clinica.solicitud_cita WHERE id = ?")) {
                ps.setInt(1, solicitudId);
                ps.executeUpdate();
            }
            conn.commit();
            cita.setId(nuevoId);
        } catch (SQLException e) {
            try { conn.rollback(); } catch (SQLException ignorado) { /* sin transacción */ }
            throw e;
        } finally {
            try { conn.setAutoCommit(true); } catch (SQLException ignorado) { /* conexión cerrada */ }
        }
    }

    private void actualizarCita(Cita cita) throws SQLException {
        validarAgendable(cita);
        Timestamp fh = fechaHora(cita.getFecha(), cita.getHora());
        int consultorio = consultorioLibre(fh, cita.getId());
        String estado = estadoBD(cita.getEstado());
        // Una inasistencia (NO_ASISTIO) se muestra como CANCELADA; si la app la devuelve
        // así, se conserva el estado original en lugar de cambiarlo.
        String sql = "UPDATE app.cita SET id_paciente = ?, id_medico = ?, id_consultorio = ?, fecha_hora = ?, " +
                     "estado = CASE WHEN estado = 'NO_ASISTIO' AND ? = 'CANCELADA' THEN estado ELSE ? END, " +
                     "motivo = ? WHERE id_cita = ?";
        try (PreparedStatement ps = conn.prepareStatement(sql)) {
            ps.setInt(1, cita.getPacienteId());
            ps.setInt(2, cita.getMedicoId());
            ps.setInt(3, consultorio);
            ps.setTimestamp(4, fh);
            ps.setString(5, estado);
            ps.setString(6, estado);
            ps.setString(7, motivoBD(cita.getMotivo()));
            ps.setInt(8, cita.getId());
            ps.executeUpdate();
        }
    }

    /**
     * Consultorio para una cita a esa hora: el que ya tenía la cita si sigue libre;
     * si no, el primero libre.
     */
    private int consultorioLibre(Timestamp fechaHora, int citaId) throws SQLException {
        String sql = "SELECT co.id_consultorio FROM app.consultorio co " +
                     "WHERE NOT EXISTS (SELECT 1 FROM app.cita x WHERE x.id_consultorio = co.id_consultorio " +
                     "                  AND x.fecha_hora = ? AND x.id_cita <> ?) " +
                     "ORDER BY co.id_consultorio = (SELECT id_consultorio FROM app.cita WHERE id_cita = ?) DESC NULLS LAST, " +
                     "         co.id_consultorio " +
                     "LIMIT 1";
        try (PreparedStatement ps = conn.prepareStatement(sql)) {
            ps.setTimestamp(1, fechaHora);
            ps.setInt(2, citaId);
            ps.setInt(3, citaId);
            try (ResultSet rs = ps.executeQuery()) {
                if (rs.next()) return rs.getInt(1);
            }
        }
        throw new IllegalArgumentException("No hay ningún consultorio libre a esa hora.");
    }

    private static void validarAgendable(Cita cita) {
        if (cita.getMedicoId() <= 0) throw new IllegalArgumentException("La cita necesita un médico.");
        if (cita.getFecha() == null) throw new IllegalArgumentException("La cita necesita una fecha.");
        if (cita.getHora() == null || cita.getHora().isBlank()) {
            throw new IllegalArgumentException("La cita necesita una hora.");
        }
    }

    // ── Auxiliares de lectura ──────────────────────────────────────────────

    /** Cita del proyecto con las columnas y estados que usa la app. */
    private static final String SELECT_CITA =
        "SELECT c.id_cita AS id, c.id_paciente AS paciente_id, c.id_medico AS medico_id, " +
        "       c.fecha_hora::date AS fecha, to_char(c.fecha_hora, 'HH24:MI:SS') AS hora, " +
        "       CASE c.estado WHEN 'PROGRAMADA' THEN 'PENDIENTE' WHEN 'NO_ASISTIO' THEN 'CANCELADA' " +
        "                     ELSE c.estado END AS estado, " +
        "       c.motivo " +
        "FROM app.cita c";

    /** Solicitud de la app como cita con id negativo, sin médico, fecha ni hora. */
    private static final String SELECT_SOLICITUD =
        "SELECT -s.id AS id, s.paciente_id, 0 AS medico_id, NULL::date AS fecha, NULL::text AS hora, " +
        "       'SOLICITUD' AS estado, s.motivo " +
        "FROM clinica.solicitud_cita s";

    private List<Cita> consultar(String sql, Object... params) {
        List<Cita> lista = new ArrayList<>();
        try (PreparedStatement ps = conn.prepareStatement(sql)) {
            for (int i = 0; i < params.length; i++) ps.setObject(i + 1, params[i]);
            try (ResultSet rs = ps.executeQuery()) {
                while (rs.next()) lista.add(mapear(rs));
            }
        } catch (SQLException e) {
            throw ErrorBD.traducir("consultar citas", e);
        }
        return lista;
    }

    private Cita mapear(ResultSet rs) throws SQLException {
        Date fechaBD = rs.getDate("fecha");
        String hora  = rs.getString("hora");
        return new Cita(
                rs.getInt("id"),
                rs.getInt("paciente_id"),
                rs.getInt("medico_id"),
                fechaBD != null ? fechaBD.toLocalDate() : null,
                rs.getString("estado"),
                hora != null ? hora.substring(0, 5) : null,   // "HH:mm", como en la versión MySQL
                rs.getString("motivo"));
    }

    // ── Conversiones ───────────────────────────────────────────────────────

    private static Timestamp fechaHora(LocalDate fecha, String hora) {
        LocalTime t = LocalTime.parse(hora.length() == 5 ? hora + ":00" : hora);
        return Timestamp.valueOf(LocalDateTime.of(fecha, t));
    }

    /** Estado de la app → estado del proyecto. */
    private static String estadoBD(String estadoApp) {
        if (estadoApp == null || Cita.ESTADO_PENDIENTE.equals(estadoApp)) return "PROGRAMADA";
        return estadoApp;
    }

    /** app.cita.motivo es obligatorio y de máximo 200 caracteres. */
    private static String motivoBD(String motivo) {
        String m = recortar(motivo);
        return m.isEmpty() ? "Consulta" : m;
    }

    private static String recortar(String s) {
        String t = s != null ? s.trim() : "";
        return t.length() > 200 ? t.substring(0, 200) : t;
    }
}
