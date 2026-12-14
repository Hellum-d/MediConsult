package com.mediconsult.beta.util;

import java.sql.SQLException;
import java.util.Map;

/**
 * Traduce los errores de PostgreSQL a mensajes que se pueden mostrar al usuario.
 *
 * <p>La base del proyecto hace cumplir sus reglas con restricciones (UNIQUE, CHECK,
 * llaves foráneas) y triggers que lanzan {@code RAISE EXCEPTION}. Cuando una de esas
 * reglas rechaza una operación, la app recibe una {@link SQLException}. Esta clase la
 * convierte en una {@link IllegalArgumentException} con un texto claro, que es lo que
 * los formularios ya saben mostrar.</p>
 */
public final class ErrorBD {

    /** Mensaje por cada restricción que el usuario puede violar desde la app. */
    private static final Map<String, String> MENSAJES = Map.ofEntries(
        Map.entry("uq_paciente_documento",          "Ya existe un paciente con ese tipo y número de documento."),
        Map.entry("uq_medico_documento",            "Ya existe un médico con ese documento."),
        Map.entry("uq_medico_registro_medico",      "Ya existe un médico con ese registro médico."),
        Map.entry("uq_usuario_username",            "Ese nombre de usuario ya está en uso."),
        Map.entry("uq_cita_medico_fecha_hora",      "El médico ya tiene una cita a esa hora."),
        Map.entry("uq_cita_paciente_fecha_hora",    "El paciente ya tiene una cita a esa hora."),
        Map.entry("uq_cita_consultorio_fecha_hora", "No hay consultorio libre a esa hora."),
        Map.entry("ck_paciente_sexo",               "El sexo debe ser F o M."),
        Map.entry("ck_paciente_tipo_sangre",        "El tipo de sangre no es válido."),
        Map.entry("ck_paciente_fecha_nacimiento",   "La fecha de nacimiento no es válida."),
        Map.entry("ck_paciente_tipo_documento",     "El tipo de documento debe ser CC, TI, CE, RC o PA."),
        Map.entry("fk_cita_paciente",               "No se puede borrar: el paciente tiene citas."),
        Map.entry("fk_cita_medico",                 "No se puede borrar: el médico tiene citas.")
    );

    private ErrorBD() { }

    /**
     * Devuelve la excepción que debe lanzar el DAO.
     *
     * @param accion qué se intentaba hacer, por ejemplo "guardar paciente"
     * @param e      error que devolvió PostgreSQL
     * @return {@link IllegalArgumentException} si la base rechazó los datos por una regla
     *         del negocio; {@link RuntimeException} si fue otro tipo de error
     */
    public static RuntimeException traducir(String accion, SQLException e) {
        String estado = e.getSQLState() != null ? e.getSQLState() : "";
        String texto  = e.getMessage() != null ? e.getMessage() : "";

        // 23xxx = violación de integridad (UNIQUE, CHECK, FK, NOT NULL).
        if (estado.startsWith("23")) {
            for (Map.Entry<String, String> m : MENSAJES.entrySet()) {
                if (texto.contains(m.getKey())) {
                    return new IllegalArgumentException(m.getValue(), e);
                }
            }
            // RAISE EXCEPTION de los triggers del proyecto (usan ERRCODE check_violation):
            // el texto ya está escrito para el usuario.
            if (texto.startsWith("ERROR: ")) {
                String limpio = texto.substring(7);
                int corte = limpio.indexOf('\n');
                return new IllegalArgumentException(corte > 0 ? limpio.substring(0, corte) : limpio, e);
            }
        }
        // 42501 = falta de privilegios para el rol de la aplicación.
        if ("42501".equals(estado)) {
            return new IllegalArgumentException(
                "El rol de la aplicación no tiene permiso para " + accion + ".", e);
        }
        return new RuntimeException("Error al " + accion + ": " + texto, e);
    }
}
