package com.mediconsult.beta.dao.impl;

import com.mediconsult.beta.dao.interfaces.IDiagnosticoDAO;
import com.mediconsult.beta.model.Diagnostico;
import com.mediconsult.beta.util.ConexionDB;

import java.sql.*;
import java.util.ArrayList;
import java.util.List;
import java.util.Optional;

/**
 * Implementación JDBC de {@link IDiagnosticoDAO}.
 *
 * <p>Los diagnósticos están en {@code clinica.diagnostico} y apuntan a las citas
 * del proyecto ({@code app.cita}).</p>
 *
 * @author MediConsult Team
 * @version 0.2 — migración JDBC
 */
public class DiagnosticoDAOImpl implements IDiagnosticoDAO {

    private final Connection conn;

    public DiagnosticoDAOImpl() {
        this.conn = ConexionDB.getInstance().getConexion();
    }

    @Override
    public void guardar(Diagnostico diagnostico) {
        String sql = "INSERT INTO clinica.diagnostico (cita_id, sintomas, respuesta_ia) VALUES (?, ?, ?)";
        try {
            PreparedStatement ps = conn.prepareStatement(sql, Statement.RETURN_GENERATED_KEYS);
            ps.setInt(1, diagnostico.getCitaId());
            ps.setString(2, diagnostico.getSintomas());
            ps.setString(3, diagnostico.getResultadoIa());
            ps.executeUpdate();

            ResultSet keys = ps.getGeneratedKeys();
            if (keys.next()) diagnostico.setId(keys.getInt(1));

        } catch (SQLException e) {
            throw new RuntimeException("Error al guardar diagnóstico: " + e.getMessage(), e);
        }
    }

    @Override
    public void actualizar(Diagnostico diagnostico) {
        String sql = "UPDATE clinica.diagnostico SET sintomas=?, respuesta_ia=?, diagnostico_final=?, tratamiento=? WHERE id=?";
        try {
            PreparedStatement ps = conn.prepareStatement(sql);
            ps.setString(1, diagnostico.getSintomas());
            ps.setString(2, diagnostico.getResultadoIa());
            ps.setString(3, null); // diagnostico_final — futuro uso
            ps.setString(4, null); // tratamiento — futuro uso
            ps.setInt(5, diagnostico.getId());
            ps.executeUpdate();
        } catch (SQLException e) {
            throw new RuntimeException("Error al actualizar diagnóstico: " + e.getMessage(), e);
        }
    }

    @Override
    public Optional<Diagnostico> buscarPorId(int id) {
        String sql = "SELECT id, cita_id, sintomas, respuesta_ia FROM clinica.diagnostico WHERE id=?";
        try {
            PreparedStatement ps = conn.prepareStatement(sql);
            ps.setInt(1, id);
            ResultSet rs = ps.executeQuery();
            if (rs.next()) return Optional.of(mapear(rs));
        } catch (SQLException e) {
            throw new RuntimeException("Error al buscar diagnóstico: " + e.getMessage(), e);
        }
        return Optional.empty();
    }

    @Override
    public Optional<Diagnostico> buscarPorCita(int citaId) {
        String sql = "SELECT id, cita_id, sintomas, respuesta_ia FROM clinica.diagnostico WHERE cita_id=? LIMIT 1";
        try {
            PreparedStatement ps = conn.prepareStatement(sql);
            ps.setInt(1, citaId);
            ResultSet rs = ps.executeQuery();
            if (rs.next()) return Optional.of(mapear(rs));
        } catch (SQLException e) {
            throw new RuntimeException("Error al buscar diagnóstico por cita: " + e.getMessage(), e);
        }
        return Optional.empty();
    }

    @Override
    public List<Diagnostico> listarPorPaciente(int pacienteId) {
        // Diagnósticos de la app unidos con las citas del proyecto (app.cita)
        String sql = "SELECT d.id, d.cita_id, d.sintomas, d.respuesta_ia " +
                     "FROM clinica.diagnostico d " +
                     "JOIN app.cita c ON d.cita_id = c.id_cita " +
                     "WHERE c.id_paciente = ? " +
                     "ORDER BY c.fecha_hora DESC";
        List<Diagnostico> lista = new ArrayList<>();
        try {
            PreparedStatement ps = conn.prepareStatement(sql);
            ps.setInt(1, pacienteId);
            ResultSet rs = ps.executeQuery();
            while (rs.next()) lista.add(mapear(rs));
        } catch (SQLException e) {
            throw new RuntimeException("Error al listar diagnósticos por paciente: " + e.getMessage(), e);
        }
        return lista;
    }

    // ── Helper de mapeo ────────────────────────────────────────────────────

    private Diagnostico mapear(ResultSet rs) throws SQLException {
        return new Diagnostico(
                rs.getInt("id"),
                rs.getInt("cita_id"),
                rs.getString("sintomas"),
                rs.getString("respuesta_ia")
        );
    }
}
