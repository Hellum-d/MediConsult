package com.mediconsult.beta.dao.impl;

import com.mediconsult.beta.dao.interfaces.IUsuarioDAO;
import com.mediconsult.beta.model.Usuario;
import com.mediconsult.beta.util.ConexionDB;
import com.mediconsult.beta.util.ErrorBD;

import java.sql.*;
import java.time.LocalDateTime;
import java.util.Optional;

/**
 * Persistencia de usuarios de la aplicación en {@code clinica.usuario} (PostgreSQL).
 *
 * <p>{@code paciente_id} y {@code medico_id} apuntan a {@code app.paciente} y
 * {@code app.medico} de la base del proyecto.</p>
 */
public class UsuarioDAOImpl implements IUsuarioDAO {

    private static final String SELECT_USUARIO =
        "SELECT id, username, password_hash, rol, paciente_id, medico_id FROM clinica.usuario";

    private final Connection conn;

    public UsuarioDAOImpl() {
        this.conn = ConexionDB.getInstance().getConexion();
    }

    @Override
    public Optional<Usuario> buscarPorUsername(String username) {
        return buscarUno(SELECT_USUARIO + " WHERE username = ? AND activo", username);
    }

    @Override
    public void guardar(Usuario usuario) {
        String sql = "INSERT INTO clinica.usuario (username, password_hash, rol, paciente_id, medico_id) " +
                     "VALUES (?, ?, ?, ?, ?) RETURNING id";
        try (PreparedStatement ps = conn.prepareStatement(sql)) {
            ps.setString(1, usuario.getUsername());
            ps.setString(2, usuario.getPassword());
            ps.setString(3, usuario.getRol());
            if (usuario.getPacienteId() > 0) ps.setInt(4, usuario.getPacienteId());
            else ps.setNull(4, Types.INTEGER);
            if (usuario.getMedicoId() > 0) ps.setInt(5, usuario.getMedicoId());
            else ps.setNull(5, Types.INTEGER);
            try (ResultSet rs = ps.executeQuery()) {
                if (rs.next()) usuario.setId(rs.getInt(1));
            }
        } catch (SQLException e) {
            throw ErrorBD.traducir("guardar usuario", e);
        }
    }

    @Override
    public void actualizarPasswordHash(int userId, String nuevoHash) {
        ejecutar("UPDATE clinica.usuario SET password_hash = ? WHERE id = ?",
                 "actualizar contraseña", nuevoHash, userId);
    }

    @Override
    public void guardarResetToken(int userId, String token, LocalDateTime expires) {
        ejecutar("UPDATE clinica.usuario SET reset_token = ?, reset_expires = ? WHERE id = ?",
                 "guardar token", token, Timestamp.valueOf(expires), userId);
    }

    @Override
    public Optional<Usuario> buscarPorResetToken(String token) {
        return buscarUno(SELECT_USUARIO + " WHERE reset_token = ? AND reset_expires > LOCALTIMESTAMP", token);
    }

    @Override
    public void limpiarResetToken(int userId) {
        ejecutar("UPDATE clinica.usuario SET reset_token = NULL, reset_expires = NULL WHERE id = ?",
                 "limpiar token", userId);
    }

    @Override
    public boolean existeUsername(String username) {
        String sql = "SELECT EXISTS (SELECT 1 FROM clinica.usuario WHERE username = ?)";
        try (PreparedStatement ps = conn.prepareStatement(sql)) {
            ps.setString(1, username);
            try (ResultSet rs = ps.executeQuery()) {
                rs.next();
                return rs.getBoolean(1);
            }
        } catch (SQLException e) {
            throw ErrorBD.traducir("verificar usuario", e);
        }
    }

    @Override
    public Optional<Usuario> buscarPorPacienteId(int pacienteId) {
        return buscarUno(SELECT_USUARIO + " WHERE paciente_id = ? ORDER BY id LIMIT 1", pacienteId);
    }

    @Override
    public void actualizarMedicoId(int userId, int medicoId) {
        String sql = "UPDATE clinica.usuario SET medico_id = ? WHERE id = ?";
        try (PreparedStatement ps = conn.prepareStatement(sql)) {
            if (medicoId > 0) ps.setInt(1, medicoId);
            else ps.setNull(1, Types.INTEGER);
            ps.setInt(2, userId);
            ps.executeUpdate();
        } catch (SQLException e) {
            throw ErrorBD.traducir("actualizar médico del usuario", e);
        }
    }

    @Override
    public void inactivar(int id) {
        ejecutar("UPDATE clinica.usuario SET activo = FALSE WHERE id = ?", "inactivar usuario", id);
    }

    @Override
    public void reactivar(int id) {
        ejecutar("UPDATE clinica.usuario SET activo = TRUE WHERE id = ?", "reactivar usuario", id);
    }

    // ── Auxiliares ─────────────────────────────────────────────────────────

    private Optional<Usuario> buscarUno(String sql, Object... params) {
        try (PreparedStatement ps = conn.prepareStatement(sql)) {
            for (int i = 0; i < params.length; i++) ps.setObject(i + 1, params[i]);
            try (ResultSet rs = ps.executeQuery()) {
                if (rs.next()) return Optional.of(mapear(rs));
            }
        } catch (SQLException e) {
            throw ErrorBD.traducir("buscar usuario", e);
        }
        return Optional.empty();
    }

    private void ejecutar(String sql, String accion, Object... params) {
        try (PreparedStatement ps = conn.prepareStatement(sql)) {
            for (int i = 0; i < params.length; i++) ps.setObject(i + 1, params[i]);
            ps.executeUpdate();
        } catch (SQLException e) {
            throw ErrorBD.traducir(accion, e);
        }
    }

    private Usuario mapear(ResultSet rs) throws SQLException {
        Usuario u = new Usuario(
            rs.getInt("id"),
            rs.getString("username"),
            rs.getString("password_hash"),
            rs.getString("rol")
        );
        u.setPacienteId(rs.getInt("paciente_id")); // 0 si es NULL
        u.setMedicoId(rs.getInt("medico_id"));     // 0 si es NULL
        return u;
    }
}
