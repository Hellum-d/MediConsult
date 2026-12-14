package com.mediconsult.beta.dao.impl;

import com.mediconsult.beta.dao.interfaces.IPacienteDAO;
import com.mediconsult.beta.model.Paciente;
import com.mediconsult.beta.util.ConexionDB;
import com.mediconsult.beta.util.ErrorBD;

import java.sql.*;
import java.time.LocalDate;
import java.time.Period;
import java.util.ArrayList;
import java.util.List;
import java.util.Optional;

/**
 * Persistencia de pacientes sobre la base del proyecto (PostgreSQL).
 *
 * <p>Los datos del paciente viven en {@code app.paciente}. Lo que la app guarda y el
 * proyecto no modela (historial y alergias) va en {@code clinica.paciente_ficha}, con
 * la misma llave. Dar de baja un paciente es poner {@code activo = FALSE}: la base del
 * proyecto no deja borrar pacientes con citas.</p>
 */
public class PacienteDAOImpl implements IPacienteDAO {

    private final Connection conn;

    public PacienteDAOImpl() {
        this.conn = ConexionDB.getInstance().getConexion();
    }

    // ── Escritura ──────────────────────────────────────────────────────────

    @Override
    public void guardar(Paciente paciente) {
        validarIdentificacion(paciente);
        LocalDate nacimiento = fechaNacimiento(paciente);
        String sql = "INSERT INTO app.paciente (tipo_documento, documento, nombres, apellidos, " +
                     "fecha_nacimiento, sexo, tipo_sangre, telefono, correo, direccion) " +
                     "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?) RETURNING id_paciente";
        try {
            conn.setAutoCommit(false);
            try (PreparedStatement ps = conn.prepareStatement(sql)) {
                ps.setString(1, tipoDocumento(paciente, nacimiento));
                ps.setString(2, paciente.getDocumento().trim());
                ps.setString(3, paciente.getNombre().trim());
                ps.setString(4, nvl(paciente.getApellido()).trim());
                ps.setDate(5, Date.valueOf(nacimiento));
                ps.setString(6, paciente.getSexo().trim().toUpperCase());
                ps.setString(7, vacioANull(paciente.getTipoSangre()));
                ps.setString(8, vacioANull(paciente.getTelefono()));
                ps.setString(9, vacioANull(paciente.getCorreo()));
                ps.setString(10, vacioANull(paciente.getDireccion()));
                try (ResultSet rs = ps.executeQuery()) {
                    rs.next();
                    paciente.setId(rs.getInt(1));
                }
            }
            guardarFicha(paciente.getId(), paciente.getHistorial(), paciente.getAlergias());
            conn.commit();
            paciente.setFechaNacimiento(nacimiento);
        } catch (SQLException e) {
            deshacer();
            throw ErrorBD.traducir("guardar paciente", e);
        } finally {
            autoCommit();
        }
    }

    @Override
    public void actualizar(Paciente paciente) {
        LocalDate nacimiento = fechaNacimiento(paciente);
        String sql = "UPDATE app.paciente SET nombres=?, apellidos=?, telefono=?, direccion=?, correo=?, " +
                     "tipo_sangre=?, fecha_nacimiento=?, " +
                     "documento=COALESCE(?, documento), sexo=COALESCE(?, sexo) " +
                     "WHERE id_paciente=?";
        try {
            conn.setAutoCommit(false);
            try (PreparedStatement ps = conn.prepareStatement(sql)) {
                ps.setString(1, paciente.getNombre().trim());
                ps.setString(2, nvl(paciente.getApellido()).trim());
                ps.setString(3, vacioANull(paciente.getTelefono()));
                ps.setString(4, vacioANull(paciente.getDireccion()));
                ps.setString(5, vacioANull(paciente.getCorreo()));
                ps.setString(6, vacioANull(paciente.getTipoSangre()));
                ps.setDate(7, Date.valueOf(nacimiento));
                ps.setString(8, vacioANull(paciente.getDocumento()));
                ps.setString(9, vacioANull(paciente.getSexo()));
                ps.setInt(10, paciente.getId());
                ps.executeUpdate();
            }
            guardarFicha(paciente.getId(), paciente.getHistorial(), paciente.getAlergias());
            conn.commit();
            paciente.setFechaNacimiento(nacimiento);
        } catch (SQLException e) {
            deshacer();
            throw ErrorBD.traducir("actualizar paciente", e);
        } finally {
            autoCommit();
        }
    }

    /** Baja lógica: el paciente y su usuario quedan inactivos; sus citas se conservan. */
    @Override
    public void eliminar(int id) {
        cambiarActivo(id, false, "inactivar paciente");
    }

    @Override
    public void reactivar(int id) {
        cambiarActivo(id, true, "reactivar paciente");
    }

    @Override
    public void actualizarHistorial(int id, String historial) {
        String sql = "INSERT INTO clinica.paciente_ficha (paciente_id, historial) VALUES (?, ?) " +
                     "ON CONFLICT (paciente_id) DO UPDATE SET historial = EXCLUDED.historial";
        try (PreparedStatement ps = conn.prepareStatement(sql)) {
            ps.setInt(1, id);
            ps.setString(2, nvl(historial));
            ps.executeUpdate();
        } catch (SQLException e) {
            throw ErrorBD.traducir("actualizar historial", e);
        }
    }

    // ── Lectura ────────────────────────────────────────────────────────────

    @Override
    public Optional<Paciente> buscarPorId(int id) {
        List<Paciente> lista = consultar(BASE_SELECT + " WHERE p.id_paciente = ?", id);
        return lista.isEmpty() ? Optional.empty() : Optional.of(lista.get(0));
    }

    @Override
    public List<Paciente> listarTodos() {
        return consultar(BASE_SELECT + " WHERE p.activo ORDER BY p.apellidos, p.nombres");
    }

    @Override
    public List<Paciente> listarInactivos() {
        return consultar(BASE_SELECT + " WHERE NOT p.activo ORDER BY p.apellidos, p.nombres");
    }

    @Override
    public List<Paciente> buscarPorNombre(String nombre) {
        return consultar(BASE_SELECT +
                " WHERE p.activo AND (p.nombres || ' ' || p.apellidos) ILIKE ? " +
                "ORDER BY p.apellidos, p.nombres", "%" + nombre + "%");
    }

    // ── Auxiliares ─────────────────────────────────────────────────────────

    /** Une app.paciente con la ficha de la app; la edad se calcula de la fecha de nacimiento. */
    private static final String BASE_SELECT =
        "SELECT p.id_paciente, p.nombres, p.apellidos, p.telefono, p.direccion, p.correo, " +
        "       date_part('year', age(p.fecha_nacimiento))::int AS edad, " +
        "       COALESCE(f.historial, '') AS historial, COALESCE(p.tipo_sangre, '') AS tipo_sangre, " +
        "       COALESCE(f.alergias, '') AS alergias, " +
        "       p.tipo_documento, p.documento, p.sexo, p.fecha_nacimiento " +
        "FROM app.paciente p " +
        "LEFT JOIN clinica.paciente_ficha f ON f.paciente_id = p.id_paciente";

    private List<Paciente> consultar(String sql, Object... params) {
        List<Paciente> lista = new ArrayList<>();
        try (PreparedStatement ps = conn.prepareStatement(sql)) {
            for (int i = 0; i < params.length; i++) ps.setObject(i + 1, params[i]);
            try (ResultSet rs = ps.executeQuery()) {
                while (rs.next()) lista.add(mapear(rs));
            }
        } catch (SQLException e) {
            throw ErrorBD.traducir("consultar pacientes", e);
        }
        return lista;
    }

    private Paciente mapear(ResultSet rs) throws SQLException {
        Paciente p = new Paciente(
                rs.getInt("id_paciente"),
                rs.getString("nombres"),
                rs.getString("apellidos"),
                nvl(rs.getString("telefono")),
                nvl(rs.getString("direccion")),
                nvl(rs.getString("correo")),
                rs.getInt("edad"),
                rs.getString("historial"),
                rs.getString("tipo_sangre"),
                rs.getString("alergias"));
        p.setTipoDocumento(rs.getString("tipo_documento"));
        p.setDocumento(rs.getString("documento"));
        p.setSexo(rs.getString("sexo"));
        Date nac = rs.getDate("fecha_nacimiento");
        if (nac != null) p.setFechaNacimiento(nac.toLocalDate());
        return p;
    }

    private void guardarFicha(int id, String historial, String alergias) throws SQLException {
        String sql = "INSERT INTO clinica.paciente_ficha (paciente_id, historial, alergias) VALUES (?, ?, ?) " +
                     "ON CONFLICT (paciente_id) DO UPDATE SET historial = EXCLUDED.historial, alergias = EXCLUDED.alergias";
        try (PreparedStatement ps = conn.prepareStatement(sql)) {
            ps.setInt(1, id);
            ps.setString(2, nvl(historial));
            ps.setString(3, nvl(alergias));
            ps.executeUpdate();
        }
    }

    private void cambiarActivo(int id, boolean activo, String accion) {
        try {
            conn.setAutoCommit(false);
            try (PreparedStatement ps = conn.prepareStatement(
                    "UPDATE clinica.usuario SET activo = ? WHERE paciente_id = ?")) {
                ps.setBoolean(1, activo);
                ps.setInt(2, id);
                ps.executeUpdate();
            }
            try (PreparedStatement ps = conn.prepareStatement(
                    "UPDATE app.paciente SET activo = ? WHERE id_paciente = ?")) {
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

    /** La base exige documento y sexo; se valida aquí para dar un mensaje claro. */
    private static void validarIdentificacion(Paciente p) {
        if (p.getDocumento() == null || p.getDocumento().isBlank()) {
            throw new IllegalArgumentException("El número de documento es obligatorio.");
        }
        if (p.getSexo() == null || !(p.getSexo().trim().equalsIgnoreCase("F")
                                     || p.getSexo().trim().equalsIgnoreCase("M"))) {
            throw new IllegalArgumentException("El sexo es obligatorio (F o M).");
        }
    }

    /**
     * Fecha de nacimiento a guardar: la del modelo si coincide con la edad que tiene;
     * si no hay o la edad se cambió en el formulario, se calcula hoy menos la edad.
     */
    private static LocalDate fechaNacimiento(Paciente p) {
        LocalDate fn = p.getFechaNacimiento();
        if (fn != null && Period.between(fn, LocalDate.now()).getYears() == p.getEdad()) {
            return fn;
        }
        return LocalDate.now().minusYears(Math.max(p.getEdad(), 0));
    }

    /** Si no viene tipo de documento: TI para menores de 18 años, CC para adultos. */
    private static String tipoDocumento(Paciente p, LocalDate nacimiento) {
        if (p.getTipoDocumento() != null && !p.getTipoDocumento().isBlank()) {
            return p.getTipoDocumento().trim().toUpperCase();
        }
        return Period.between(nacimiento, LocalDate.now()).getYears() < 18 ? "TI" : "CC";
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
