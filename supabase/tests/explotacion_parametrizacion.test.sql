-- =============================================================================
-- pgTAP — explotacion (singleton) y parametrizacion (solo valor, vía RPC)
--
-- Garantías que protege (decisions.md › "Explotación y parametrización: garantías"):
--
-- Base de datos
--   · explotacion tiene exactamente una fila: nadie puede insertar una segunda, ni el administrador.
--   · asegurar_explotacion() restaura la fila si falta (vacía) y no hace nada si existe.
--   · actualizar_valor_parametrizacion() valida el valor contra tipo_valor, fija
--     updated_by = auth.uid() y updated_at = now(), y no toca la definición del parámetro.
-- Permisos / RLS (roles técnicos de Supabase)
--   · authenticated: explotacion SELECT + UPDATE; nada de INSERT, DELETE ni TRUNCATE.
--   · authenticated: parametrizacion solo SELECT directo; ninguna escritura directa.
--   · anon: sin acceso a las tablas ni a las funciones, salvo nombre_explotacion(), que expone
--     solo el nombre para la pantalla de login.
--   · Las funciones rechazan llamadas sin usuario autenticado (auth.uid() nulo).
--
-- Los roles se simulan como lo hace PostgREST: role = authenticated/anon y request.jwt.claims.
-- La transacción se deshace al final.
-- =============================================================================
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;

SELECT plan(46);

-- ── Fixtures (como administrador) ────────────────────────────────────────────
-- Usuario real: updated_by referencia auth.users.
INSERT INTO auth.users (id, email)
VALUES ('11111111-1111-1111-1111-111111111111', 'test-parametrizacion@example.com');

-- Parámetros de prueba para los tipos que aún no usa ningún parámetro real.
INSERT INTO parametrizacion (codigo, descripcion, valor, especie, categoria, tipo_valor, unidad) VALUES
  ('test_decimal', 'Test decimal', '1.5',        NULL, 'OPERATIVO', 'DECIMAL', NULL),
  ('test_boolean', 'Test boolean', 'true',       NULL, 'OPERATIVO', 'BOOLEAN', NULL),
  ('test_date',    'Test fecha',   '2026-01-01', NULL, 'OPERATIVO', 'DATE',    NULL);

CREATE TEMP TABLE fx (clave TEXT PRIMARY KEY, id UUID, definicion TEXT);
GRANT ALL ON fx TO authenticated, anon;
INSERT INTO fx (clave, id, definicion)
SELECT codigo, id, concat_ws('|', codigo, descripcion, especie, categoria, tipo_valor, unidad)
FROM parametrizacion;

-- Cambio de rol como PostgREST: con usuario (sub) o sin él.
CREATE FUNCTION pg_temp.como(p_rol TEXT, p_sub TEXT DEFAULT NULL) RETURNS VOID LANGUAGE sql AS $$
  SELECT set_config('request.jwt.claims',
           CASE WHEN p_sub IS NULL THEN json_build_object('role', p_rol)::TEXT
                ELSE json_build_object('role', p_rol, 'sub', p_sub)::TEXT END, true),
         set_config('role', p_rol, true);
$$;
GRANT EXECUTE ON FUNCTION pg_temp.como(TEXT, TEXT) TO authenticated, anon;

CREATE FUNCTION pg_temp.param(p_codigo TEXT) RETURNS UUID LANGUAGE sql AS $$
  SELECT id FROM fx WHERE clave = p_codigo
$$;
GRANT EXECUTE ON FUNCTION pg_temp.param(TEXT) TO authenticated, anon;

-- =============================================================================
-- explotacion — base de datos (administrador)
-- =============================================================================
SELECT is((SELECT count(*)::INT FROM explotacion), 1, 'explotacion tiene exactamente una fila');

SELECT throws_ok(
  $$INSERT INTO explotacion (nombre) VALUES ('Otra explotación')$$,
  '23505', NULL,
  'ni el administrador puede insertar una segunda explotación (índice singleton)');

-- =============================================================================
-- explotacion — permisos de authenticated
-- =============================================================================
SELECT pg_temp.como('authenticated', '11111111-1111-1111-1111-111111111111');

SELECT is((SELECT count(*)::INT FROM explotacion), 1, 'authenticated puede leer la explotación');

SELECT lives_ok(
  $$UPDATE explotacion SET telefono = '600000000'$$,
  'authenticated puede actualizar la explotación');
SELECT is((SELECT telefono FROM explotacion), '600000000', 'la actualización se ha guardado');

SELECT throws_ok($$INSERT INTO explotacion (nombre) VALUES ('Otra')$$, '42501', NULL,
  'authenticated no puede insertar en explotacion');
SELECT throws_ok($$DELETE FROM explotacion$$, '42501', NULL,
  'authenticated no puede borrar la explotación');
SELECT throws_ok($$TRUNCATE explotacion$$, '42501', NULL,
  'authenticated no puede vaciar explotacion (TRUNCATE se saltaría RLS)');

SELECT is(asegurar_explotacion(), false, 'asegurar_explotacion no hace nada si la fila existe');

-- =============================================================================
-- explotacion — restauración si la fila desaparece
-- =============================================================================
RESET ROLE;
DELETE FROM explotacion;  -- simula un borrado directo con acceso de administrador

SELECT pg_temp.como('authenticated', '11111111-1111-1111-1111-111111111111');
SELECT is(asegurar_explotacion(), true, 'asegurar_explotacion restaura la fila si falta');
SELECT is((SELECT count(*)::INT FROM explotacion), 1, 'tras restaurar hay exactamente una fila');
SELECT ok((SELECT nombre IS NULL AND latitud IS NULL FROM explotacion),
  'la fila restaurada está vacía (el usuario debe completarla)');
SELECT is(asegurar_explotacion(), false, 'una segunda llamada ya no crea otra fila');

-- nombre_explotacion(): NULL si no hay nombre (la interfaz muestra "RuralGest")
SELECT is(nombre_explotacion(), NULL, 'nombre_explotacion devuelve NULL si la explotación no tiene nombre');
UPDATE explotacion SET nombre = '  Finca de prueba  ';
SELECT is(nombre_explotacion(), 'Finca de prueba', 'nombre_explotacion devuelve el nombre configurado, sin espacios');

-- =============================================================================
-- parametrizacion — escritura directa prohibida para authenticated
-- =============================================================================
SELECT is((SELECT count(*)::INT FROM parametrizacion WHERE codigo = 'umbral_revision_reproductiva_dias'),
  1, 'authenticated puede leer los parámetros');

SELECT throws_ok($$UPDATE parametrizacion SET valor = '100'$$, '42501', NULL,
  'authenticated no puede modificar el valor directamente en la tabla');
SELECT throws_ok($$UPDATE parametrizacion SET updated_by = NULL, updated_at = '2000-01-01'$$, '42501', NULL,
  'authenticated no puede falsear updated_by ni updated_at directamente');
SELECT throws_ok($$UPDATE parametrizacion SET codigo = 'otro', tipo_valor = 'TEXT'$$, '42501', NULL,
  'authenticated no puede modificar la definición de un parámetro');
SELECT throws_ok(
  $$INSERT INTO parametrizacion (codigo, descripcion, valor, categoria, tipo_valor)
    VALUES ('nuevo', 'Nuevo', '1', 'OPERATIVO', 'INTEGER')$$,
  '42501', NULL, 'authenticated no puede crear parámetros');
SELECT throws_ok($$DELETE FROM parametrizacion$$, '42501', NULL,
  'authenticated no puede borrar parámetros');
SELECT throws_ok($$TRUNCATE parametrizacion$$, '42501', NULL,
  'authenticated no puede vaciar parametrizacion');

-- =============================================================================
-- parametrizacion — actualizar_valor_parametrizacion
-- =============================================================================
SELECT lives_ok(
  $$SELECT actualizar_valor_parametrizacion(pg_temp.param('umbral_revision_reproductiva_dias'), ' 200 ')$$,
  'authenticated puede modificar un valor válido mediante la RPC');
SELECT is((SELECT valor FROM parametrizacion WHERE codigo = 'umbral_revision_reproductiva_dias'),
  '200', 'el valor se guarda sin espacios');
SELECT is((SELECT updated_by FROM parametrizacion WHERE codigo = 'umbral_revision_reproductiva_dias'),
  '11111111-1111-1111-1111-111111111111'::UUID, 'updated_by es el usuario autenticado (auth.uid())');
SELECT is((SELECT updated_at FROM parametrizacion WHERE codigo = 'umbral_revision_reproductiva_dias'),
  now(), 'updated_at lo fija PostgreSQL (now())');
SELECT is(
  (SELECT concat_ws('|', codigo, descripcion, especie, categoria, tipo_valor, unidad)
   FROM parametrizacion WHERE codigo = 'umbral_revision_reproductiva_dias'),
  (SELECT definicion FROM fx WHERE clave = 'umbral_revision_reproductiva_dias'),
  'la RPC no modifica la definición del parámetro');

-- Validación por tipo_valor
SELECT throws_like(
  $$SELECT actualizar_valor_parametrizacion(pg_temp.param('umbral_revision_reproductiva_dias'), 'abc')$$,
  'El valor debe ser un número entero', 'INTEGER: rechaza texto');
SELECT throws_like(
  $$SELECT actualizar_valor_parametrizacion(pg_temp.param('umbral_revision_reproductiva_dias'), '1.5')$$,
  'El valor debe ser un número entero', 'INTEGER: rechaza decimales');
SELECT throws_like(
  $$SELECT actualizar_valor_parametrizacion(pg_temp.param('umbral_revision_reproductiva_dias'), '  ')$$,
  'El valor no puede estar vacío', 'rechaza un valor vacío');
SELECT throws_like(
  $$SELECT actualizar_valor_parametrizacion(pg_temp.param('test_decimal'), '1,5')$$,
  'El valor debe ser un número', 'DECIMAL: rechaza la coma decimal');
SELECT lives_ok(
  $$SELECT actualizar_valor_parametrizacion(pg_temp.param('test_decimal'), '-2.75')$$,
  'DECIMAL: acepta un número con decimales');
SELECT throws_like(
  $$SELECT actualizar_valor_parametrizacion(pg_temp.param('test_boolean'), 'si')$$,
  'El valor debe ser "true" o "false"', 'BOOLEAN: solo true/false');
SELECT throws_like(
  $$SELECT actualizar_valor_parametrizacion(pg_temp.param('test_date'), '2026-02-30')$$,
  'El valor debe ser una fecha válida%', 'DATE: rechaza una fecha imposible');
SELECT lives_ok(
  $$SELECT actualizar_valor_parametrizacion(pg_temp.param('test_date'), '2028-02-29')$$,
  'DATE: acepta una fecha válida (bisiesto)');
SELECT throws_like(
  $$SELECT actualizar_valor_parametrizacion('00000000-0000-0000-0000-000000000000', '1')$$,
  'Parámetro no encontrado', 'rechaza un parámetro inexistente');

-- =============================================================================
-- Sin usuario autenticado
-- =============================================================================
SELECT pg_temp.como('authenticated');  -- rol authenticated pero sin usuario (sub)
SELECT throws_like($$SELECT asegurar_explotacion()$$,
  'Se requiere un usuario autenticado', 'asegurar_explotacion rechaza llamadas sin usuario');
SELECT throws_like(
  $$SELECT actualizar_valor_parametrizacion(pg_temp.param('umbral_revision_reproductiva_dias'), '100')$$,
  'Se requiere un usuario autenticado', 'actualizar_valor_parametrizacion rechaza llamadas sin usuario');

SELECT pg_temp.como('anon');
SELECT throws_ok($$SELECT count(*) FROM explotacion$$, '42501', NULL, 'anon no puede leer explotacion');
SELECT throws_ok($$SELECT count(*) FROM parametrizacion$$, '42501', NULL, 'anon no puede leer parametrizacion');
SELECT is(nombre_explotacion(), 'Finca de prueba',
  'anon puede leer el nombre de la explotación (pantalla de login) mediante nombre_explotacion');

-- Llamada real como anon: debe devolver el error de permiso (42501). Requiere una imagen de
-- Postgres de Supabase reciente: en 17.6.1.104, supautils tumbaba el servidor en este caso
-- (ver mistakes.md › "Denegar EXECUTE de una función tumba Postgres (supautils)").
SELECT throws_ok($$SELECT asegurar_explotacion()$$, '42501', NULL,
  'anon no puede ejecutar asegurar_explotacion (error de permiso, sin caída del servidor)');
SELECT throws_ok(
  $$SELECT actualizar_valor_parametrizacion(pg_temp.param('umbral_revision_reproductiva_dias'), '100')$$,
  '42501', NULL, 'anon no puede ejecutar actualizar_valor_parametrizacion (error de permiso)');
RESET ROLE;

-- Además, en el catálogo: anon no tiene EXECUTE, ni directo ni heredado de PUBLIC.
SELECT ok(NOT has_function_privilege('anon', 'asegurar_explotacion()', 'EXECUTE'),
  'anon no puede ejecutar asegurar_explotacion');
SELECT ok(NOT has_function_privilege('anon', 'actualizar_valor_parametrizacion(uuid, text)', 'EXECUTE'),
  'anon no puede ejecutar actualizar_valor_parametrizacion');
SELECT ok(has_function_privilege('anon', 'nombre_explotacion()', 'EXECUTE'),
  'anon tiene EXECUTE sobre nombre_explotacion');
SELECT * FROM finish();
ROLLBACK;
