-- =====================================================================
-- 01_esquemas.sql
-- Proyecto CLINEX - Sistema de gestión hospitalaria (PostgreSQL 18)
-- Crea los cuatro esquemas del proyecto. Se puede ejecutar varias veces:
-- elimina y vuelve a crear los esquemas (y todo lo que contienen).
-- =====================================================================

-- Se silencian los avisos "no existe, se omite" de DROP ... IF EXISTS.
SET client_min_messages = warning;

-- Se eliminan primero los esquemas que dependen de otros (reportes usa app).
DROP SCHEMA IF EXISTS reportes CASCADE;
DROP SCHEMA IF EXISTS audit    CASCADE;
DROP SCHEMA IF EXISTS staging  CASCADE;
DROP SCHEMA IF EXISTS app      CASCADE;

RESET client_min_messages;

-- app: guarda los datos oficiales del hospital (pacientes, citas, facturas...).
CREATE SCHEMA app;
COMMENT ON SCHEMA app IS 'Datos oficiales del sistema hospitalario CLINEX';

-- staging: zona temporal donde llegan las cargas desde archivos CSV antes de validarlas.
CREATE SCHEMA staging;
COMMENT ON SCHEMA staging IS 'Cargas temporales desde CSV, previas a la validación y al traslado a app';

-- audit: registro de auditoría (quién cambió qué y cuándo).
CREATE SCHEMA audit;
COMMENT ON SCHEMA audit IS 'Auditoría de operaciones sobre tablas críticas';

-- reportes: vistas de consulta para gerencia y áreas operativas.
CREATE SCHEMA reportes;
COMMENT ON SCHEMA reportes IS 'Vistas de informes (prefijo v_) sobre los datos de app';
