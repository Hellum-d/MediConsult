package com.mediconsult.beta.dao.impl;

import com.mediconsult.beta.dao.interfaces.IMedicoDAO;
import com.mediconsult.beta.model.Medico;
import com.mediconsult.beta.util.ConexionDB;
import com.mediconsult.beta.util.ErrorBD;

import java.sql.*;
import java.util.ArrayList;
import java.util.List;
import java.util.Optional;

/**
 * Persistencia de médicos sobre la base del proyecto (PostgreSQL).
 *
 * <p>El médico vive en {@code app.medico}. Su especialidad es la especialidad
 * principal ({@code es_principal = TRUE}) en {@code app.medico_especialidad}; si la
 * especialidad que se escribe en la app no existe en {@code app.especialidad}, se crea.
 * El estado operativo (Disponible, En consulta, ...) va en {@code clinica.medico_estado};
 * un médico sin fila ahí se considera Disponible.</p>
 */
public class MedicoDAOImpl implements IMedicoDAO {

    private final Connection conn;

    public MedicoDAOImpl() {
        this.conn = ConexionDB.getInstance().getConexion();
    }

    // ── Escritura ──────────────────────────────────────────────────────────

    @Override
    public void guardar(Medico medico) {
        validarIdentificacion(medico);
        String sql = "INSERT INTO app.medico (documento, nombres, apellidos, registro_medico, " +
                     "telefono, correo, fecha_ingreso) VALUES (?, ?, ?, ?, ?, ?, CURRENT_DATE) " +
                     "RETURNING id_medico";
        try {
            conn.setAutoCommit(false);
            try (PreparedStatement ps = conn.prepareStatement(sql)) {
                ps.setString(1, medico.getDocumento().trim());
                ps.setString(2, medico.getNombre().trim());
                ps.setString(3, nvl(medico.getApellido()).trim());
                ps.setString(4, medico.getRegistroMedico().trim());
                ps.setString(5, vacioANull(medico.getTelefono()));
                ps.setString(6, vacioANull(medico.getCorreo()));
                try (ResultSet rs = ps.executeQuery()) {
                    rs.next();
                    medico.setId(rs.getInt(1));
                }
            }
            asignarEspecialidadPrincipal(medico.getId(), medico.getEspecialidadDisplay());
            guardarEstado(medico.getId(), medico.getEstado());
            conn.commit();
        } catch (SQLException e) {
            deshacer();
            throw ErrorBD.traducir("guardar médico", e);
        } finally {
            autoCommit();
        }
    }

    @Override
    public void actualizar(Medico medico) {
        String sql = "UPDATE app.medico SET nombres=?, apellidos=?, telefono=?, correo=?, " +
                     "documento=COALESCE(?, documento), registro_medico=COALESCE(?, registro_medico) " +
                     "WHERE id_medico=?";
        try {
            conn.setAutoCommit(false);
            try (PreparedStatement ps = conn.prepareStatement(sql)) {
                ps.setString(1, medico.getNombre().trim());
                ps.setString(2, nvl(medico.getApellido()).trim());
                ps.setString(3, vacioANull(medico.getTelefono()));
                ps.setString(4, vacioANull(medico.getCorreo()));
                ps.setString(5, vacioANull(medico.getDocumento()));
                ps.setString(6, vacioANull(medico.getRegistroMedico()));
                ps.setInt(7, medico.getId());
                ps.executeUpdate();
            }
            asignarEspecialidadPrincipal(medico.getId(), medico.getEspecialidadDisplay());
            guardarEstado(medico.getId(), medico.getEstado());
            conn.commit();
        } catch (SQLException e) {
            deshacer();
            throw ErrorBD.traducir("actualizar médico", e);
        } finally {
            autoCommit();
        }
    }

    /** Baja lógica: el médico y su usuario quedan inactivos; sus citas se conservan. */
    @Override
    public void eliminar(int id) {
        cambiarActivo(id, false, "inactivar médico");
    }

    @Override
    public void reactivar(int id) {
        cambiarActivo(id, true, "reactivar médico");
    }

    // ── Lectura ────────────────────────────────────────────────────────────

    @Override
    public Optional<Medico> buscarPorId(int id) {
        List<Medico> lista = consultar(BASE_SELECT + " WHERE m.id_medico = ?", id);
        return lista.isEmpty() ? Optional.empty() : Optional.of(lista.get(0));
    }

    @Override
    public List<Medico> listarTodos() {
        return consultar(BASE_SELECT + " WHERE m.activo ORDER BY m.apellidos, m.nombres");
    }

    @Override
    public List<Medico> listarInactivos() {
        return consultar(BASE_SELECT + " WHERE NOT m.activo ORDER BY m.apellidos, m.nombres");
    }

    @Override
    public List<Medico> listarDisponibles() {
        return consultar(BASE_SELECT +
                " WHERE m.activo AND COALESCE(st.estado, 'Disponible') = 'Disponible' " +
                "ORDER BY m.apellidos, m.nombres");
    }

    @Override
    public List<Medico> buscarPorEspecialidad(String especialidad) {
        return consultar(BASE_SELECT +
                " WHERE m.activo AND COALESCE(e.nombre, ?) ILIKE ? ORDER BY m.apellidos, m.nombres",
                Medico.ESPECIALIDAD_GENERAL, "%" + especialidad + "%");
    }

    // ── Auxiliares ─────────────────────────────────────────────────────────

    private static final String BASE_SELECT =
        "SELECT m.id_medico, m.nombres, m.apellidos, m.telefono, m.correo, " +
        "       m.documento, m.registro_medico, e.nombre AS especialidad, " +
        "       COALESCE(st.estado, 'Disponible') AS estado " +
        "FROM app.medico m " +
        "LEFT JOIN app.medico_especialidad me ON me.id_medico = m.id_medico AND me.es_principal " +
        "LEFT JOIN app.especialidad e ON e.id_especialidad = me.id_especialidad " +
        "LEFT JOIN clinica.medico_estado st ON st.medico_id = m.id_medico";

    private List<Medico> consultar(String sql, Object... params) {
        List<Medico> lista = new ArrayList<>();
        try (PreparedStatement ps = conn.prepareStatement(sql)) {
            for (int i = 0; i < params.length; i++) ps.setObject(i + 1, params[i]);
            try (ResultSet rs = ps.executeQuery()) {
                while (rs.next()) lista.add(mapear(rs));
            }
        } catch (SQLException e) {
            throw ErrorBD.traducir("consultar médicos", e);
        }
        return lista;
    }

    private Medico mapear(ResultSet rs) throws SQLException {
        String especialidad = rs.getString("especialidad");
        String estado       = rs.getString("estado");
        Medico m = new Medico(
                rs.getInt("id_medico"),
                rs.getString("nombres"),
                rs.getString("apellidos"),
                nvl(rs.getString("telefono")),
                "",                                   // app.medico no guarda dirección
                nvl(rs.getString("correo")),
                especialidad != null ? especialidad : Medico.ESPECIALIDAD_GENERAL,
                Medico.ESTADO_DISPONIBLE.equals(estado),
                estado);
        m.setDocumento(rs.getString("documento"));
        m.setRegistroMedico(rs.getString("registro_medico"));
        return m;
    }

    /**
     * Deja {@code nombre} como especialidad principal del médico. Si la especialidad
     * no existe en el catálogo del proyecto, se agrega.
     */
    private void asignarEspecialidadPrincipal(int medicoId, String nombre) throws SQLException {
        try (PreparedStatement ps = conn.prepareStatement(
                "INSERT INTO app.especialidad (nombre) VALUES (?) ON CONFLICT (nombre) DO NOTHING")) {
            ps.setString(1, nombre.trim());
            ps.executeUpdate();
        }
        int especialidadId;
        try (PreparedStatement ps = conn.prepareStatement(
                "SELECT id_especialidad FROM app.especialidad WHERE nombre = ?")) {
            ps.setString(1, nombre.trim());
            try (ResultSet rs = ps.executeQuery()) {
                rs.next();
                especialidadId = rs.getInt(1);
            }
        }
        // La anterior principal deja de serlo (se conserva como secundaria).
        try (PreparedStatement ps = conn.prepareStatement(
                "UPDATE app.medico_especialidad SET es_principal = FALSE " +
                "WHERE id_medico = ? AND es_principal AND id_especialidad <> ?")) {
            ps.setInt(1, medicoId);
            ps.setInt(2, especialidadId);
            ps.executeUpdate();
        }
        try (PreparedStatement ps = conn.prepareStatement(
                "INSERT INTO app.medico_especialidad (id_medico, id_especialidad, es_principal) " +
                "VALUES (?, ?, TRUE) " +
                "ON CONFLICT (id_medico, id_especialidad) DO UPDATE SET es_principal = TRUE")) {
            ps.setInt(1, medicoId);
            ps.setInt(2, especialidadId);
            ps.executeUpdate();
        }
    }

    private void guardarEstado(int medicoId, String estado) throws SQLException {
        try (PreparedStatement ps = conn.prepareStatement(
                "INSERT INTO clinica.medico_estado (medico_id, estado) VALUES (?, ?) " +
                "ON CONFLICT (medico_id) DO UPDATE SET estado = EXCLUDED.estado")) {
            ps.setInt(1, medicoId);
            ps.setString(2, estado != null ? estado : Medico.ESTADO_DISPONIBLE);
            ps.executeUpdate();
        }
    }

    private void cambiarActivo(int id, boolean activo, String accion) {
        try {
            conn.setAutoCommit(false);
            try (PreparedStatement ps = conn.prepareStatement(
                    "UPDATE clinica.usuario SET activo = ? WHERE medico_id = ?")) {
                ps.setBoolean(1, activo);
                ps.setInt(2, id);
                ps.executeUpdate();
            }
            try (PreparedStatement ps = conn.prepareStatement(
                    "UPDATE app.medico SET activo = ? WHERE id_medico = ?")) {
                ps.setBoolean(1, activo);
                ps.setInt(2, id);
                ps.executeUpdate();
            }
            conn.commit();
        } catch (SQLException e) {
            deshacer();
            throw ErrorBD.traducir(accion, e);
        } finally {
            autoCommit();
        }
    }

    /** La base exige documento y registro médico; se valida aquí para dar un mensaje claro. */
    private static void validarIdentificacion(Medico m) {
        if (m.getDocumento() == null || m.getDocumento().isBlank()) {
            throw new IllegalArgumentException("El documento del médico es obligatorio.");
        }
        if (m.getRegistroMedico() == null || m.getRegistroMedico().isBlank()) {
            throw new IllegalArgumentException("El registro médico es obligatorio.");
        }
    }

    private void deshacer() {
        try { conn.rollback(); } catch (SQLException ignorado) { /* sin transacción abierta */ }
    }

    private void autoCommit() {
        try { conn.setAutoCommit(true); } catch (SQLException ignorado) { /* conexión cerrada */ }
    }

    private static String nvl(String s) {
        return s != null ? s : "";
    }

    private static String vacioANull(String s) {
        return (s == null || s.isBlank()) ? null : s.trim();
    }
}
