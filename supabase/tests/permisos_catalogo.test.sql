-- =============================================================================
-- pgTAP — permisos de todo el catálogo y autoría (created_by)
--
-- Reglas que protege (decisions.md › "Endurecimiento de permisos y autoría (created_by)"):
--   · anon no ejecuta ninguna función salvo las públicas por diseño (nombre_explotacion) y no
--     tiene ningún privilegio sobre las tablas.
--   · authenticated ejecuta todas las RPC públicas, pero no las auxiliares internas (_resolve_*).
--     CADA RPC NUEVA DEBE CONCEDER EXECUTE A authenticated DE FORMA EXPLÍCITA: si no, este test
--     falla (y la aplicación recibiría "permission denied").
--   · authenticated no tiene TRUNCATE, REFERENCES ni TRIGGER sobre ninguna tabla.
--   · toda tabla tiene RLS; toda función SECURITY DEFINER tiene search_path fijo.
--   · toda columna created_by tiene DEFAULT auth.uid().
--   · los eventos son inmutables: authenticated solo los lee (los crean las RPC).
--   · el histórico de modificaciones del animal (PRD016) también: solo lo escribe la RPC.
--   · animal solo se escribe mediante RPC: authenticated solo lo lee, y toda función que escribe
--     en animal es SECURITY DEFINER (si no, fallaría en la app aunque pase aquí como postgres).
--   · los objetos nuevos no heredan permisos para anon (privilegios por defecto).
--   · la aplicación sigue funcionando: una RPC llamada como usuario autenticado registra la
--     operación (incluidas las auxiliares internas) y deja created_by = usuario.
--
-- Al revisar el catálogo entero, cubre también las funciones y tablas que se creen en el futuro.
-- La transacción se deshace al final.
-- =============================================================================
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;

SELECT plan(27);

-- Funciones del esquema public que anon puede ejecutar a propósito.
CREATE TEMP TABLE publicas_anon (firma TEXT PRIMARY KEY);
INSERT INTO publicas_anon VALUES ('nombre_explotacion()');

-- Funciones del esquema public (sin las de extensiones, que no son nuestras).
CREATE TEMP VIEW funciones AS
SELECT p.oid, p.oid::regprocedure::TEXT AS firma, p.proname, p.prosecdef, p.proconfig
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public' AND p.prokind = 'f'
  AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.objid = p.oid AND d.deptype = 'e');

CREATE TEMP VIEW tablas AS
SELECT c.oid, c.relname, c.relrowsecurity
FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public' AND c.relkind = 'r';

-- =============================================================================
-- Catálogo: funciones
-- =============================================================================
SELECT is(
  (SELECT array_agg(firma ORDER BY firma) FROM funciones
   WHERE has_function_privilege('anon', oid, 'EXECUTE')
     AND firma NOT IN (SELECT firma FROM publicas_anon)),
  NULL,
  'anon no puede ejecutar ninguna función salvo las públicas por diseño');

SELECT is(
  (SELECT array_agg(firma ORDER BY firma) FROM funciones
   WHERE proname NOT LIKE '\_%' AND NOT has_function_privilege('authenticated', oid, 'EXECUTE')),
  NULL,
  'authenticated puede ejecutar todas las RPC públicas (cada RPC nueva debe conceder EXECUTE)');

SELECT is(
  (SELECT array_agg(firma ORDER BY firma) FROM funciones
   WHERE proname LIKE '\_%' AND has_function_privilege('authenticated', oid, 'EXECUTE')),
  NULL,
  'authenticated no puede ejecutar las funciones auxiliares internas (_resolve_*)');

SELECT is(
  (SELECT array_agg(firma ORDER BY firma) FROM funciones
   WHERE prosecdef
     AND NOT EXISTS (SELECT 1 FROM unnest(coalesce(proconfig, '{}')) c WHERE c LIKE 'search\_path=%')),
  NULL,
  'toda función SECURITY DEFINER tiene search_path fijo');

-- =============================================================================
-- Catálogo: tablas
-- =============================================================================
SELECT is(
  (SELECT array_agg(relname ORDER BY relname) FROM tablas WHERE NOT relrowsecurity),
  NULL,
  'todas las tablas tienen RLS');

SELECT is(
  (SELECT array_agg(relname ORDER BY relname) FROM tablas
   WHERE has_table_privilege('anon', oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')),
  NULL,
  'anon no tiene ningún privilegio sobre las tablas');

SELECT is(
  (SELECT array_agg(relname ORDER BY relname) FROM tablas
   WHERE has_table_privilege('authenticated', oid, 'TRUNCATE,REFERENCES,TRIGGER')),
  NULL,
  'authenticated no tiene TRUNCATE, REFERENCES ni TRIGGER sobre ninguna tabla');

-- Eventos inmutables: authenticated solo puede leerlos; los crean exclusivamente las RPC.
-- El administrador (postgres) conserva todos los permisos para las correcciones administrativas.
SELECT is(
  (SELECT array_agg(relname ORDER BY relname) FROM tablas
   WHERE relname IN ('eventos', 'evento_animales', 'evento_parto', 'evento_lotes')
     AND has_table_privilege('authenticated', oid, 'INSERT,UPDATE,DELETE')),
  NULL,
  'authenticated no puede crear, modificar ni borrar eventos directamente');
SELECT ok(has_table_privilege('authenticated', 'public.eventos', 'SELECT'),
  'authenticated sigue pudiendo leer los eventos');

-- Histórico de modificaciones del animal: igual que los eventos, solo lo escribe la RPC
-- editar_datos_animal y authenticated solo lo lee (PRD016 §6.1).
SELECT is(
  (SELECT array_agg(relname ORDER BY relname) FROM tablas
   WHERE relname IN ('animal_modificacion', 'animal_modificacion_campo')
     AND has_table_privilege('authenticated', oid, 'INSERT,UPDATE,DELETE')),
  NULL,
  'authenticated no puede crear, modificar ni borrar el histórico de modificaciones del animal');
SELECT ok(has_table_privilege('authenticated', 'public.animal_modificacion', 'SELECT')
      AND has_table_privilege('authenticated', 'public.animal_modificacion_campo', 'SELECT'),
  'authenticated puede leer el histórico de modificaciones del animal');

-- animal: solo lectura para authenticated; escriben las RPC (PRD016 §7.5).
SELECT ok(NOT has_table_privilege('authenticated', 'public.animal', 'INSERT')
      AND NOT has_table_privilege('authenticated', 'public.animal', 'UPDATE')
      AND NOT has_table_privilege('authenticated', 'public.animal', 'DELETE'),
  'authenticated no puede crear, modificar ni borrar animales directamente');
SELECT ok(has_table_privilege('authenticated', 'public.animal', 'SELECT'),
  'authenticated sigue pudiendo leer los animales');
-- Una función SECURITY INVOKER que escribiera en animal pasaría los tests (se ejecutan como
-- postgres) pero fallaría en la aplicación por falta de permisos.
SELECT is(
  (SELECT array_agg(p.proname::TEXT ORDER BY p.proname)
   FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND NOT p.prosecdef
     AND p.prosrc ~* '(insert\s+into|update|delete\s+from)\s+(public\.)?animal\M'),
  NULL,
  'toda función que escribe en animal es SECURITY DEFINER');

SELECT is(
  (SELECT array_agg(table_name::TEXT ORDER BY table_name) FROM information_schema.columns
   WHERE table_schema = 'public' AND column_name = 'created_by'
     AND coalesce(column_default, '') <> 'auth.uid()'),
  NULL,
  'toda columna created_by tiene DEFAULT auth.uid()');

-- =============================================================================
-- Privilegios por defecto: los objetos nuevos no heredan permisos para anon
-- =============================================================================
CREATE FUNCTION public.zz_funcion_nueva() RETURNS INT LANGUAGE sql AS 'SELECT 1';
CREATE TABLE public.zz_tabla_nueva (id INT);

SELECT ok(NOT has_function_privilege('anon', 'public.zz_funcion_nueva()', 'EXECUTE')
      AND NOT has_function_privilege('authenticated', 'public.zz_funcion_nueva()', 'EXECUTE'),
  'una función nueva no es ejecutable por anon ni authenticated hasta que se conceda');
SELECT ok(NOT has_table_privilege('anon', 'public.zz_tabla_nueva', 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE'),
  'una tabla nueva no da ningún privilegio a anon');
SELECT ok(has_table_privilege('authenticated', 'public.zz_tabla_nueva', 'SELECT,INSERT,UPDATE,DELETE')
      AND NOT has_table_privilege('authenticated', 'public.zz_tabla_nueva', 'TRUNCATE'),
  'una tabla nueva da a authenticated SELECT/INSERT/UPDATE/DELETE pero no TRUNCATE');

DROP TABLE public.zz_tabla_nueva;
DROP FUNCTION public.zz_funcion_nueva();

-- =============================================================================
-- La aplicación sigue funcionando: RPC llamada como usuario autenticado
-- =============================================================================
INSERT INTO auth.users (id, email)
VALUES ('22222222-2222-2222-2222-222222222222', 'test-permisos@example.com');

CREATE FUNCTION pg_temp.como(p_rol TEXT, p_sub TEXT DEFAULT NULL) RETURNS VOID LANGUAGE sql AS $$
  SELECT set_config('request.jwt.claims',
           CASE WHEN p_sub IS NULL THEN json_build_object('role', p_rol)::TEXT
                ELSE json_build_object('role', p_rol, 'sub', p_sub)::TEXT END, true),
         set_config('role', p_rol, true);
$$;
GRANT EXECUTE ON FUNCTION pg_temp.como(TEXT, TEXT) TO authenticated, anon;

CREATE TEMP TABLE fx (clave TEXT PRIMARY KEY, id UUID);
GRANT ALL ON fx TO authenticated, anon;
INSERT INTO fx SELECT 'reproductora', id FROM tipo_productivo WHERE nombre = 'Reproductora' AND especie = 'vacuno';

SELECT pg_temp.como('authenticated', '22222222-2222-2222-2222-222222222222');

-- registrar_compra_animal usa las auxiliares _resolve_motivo_id y _resolve_tipo_evento_id, que
-- authenticated no puede ejecutar directamente: dentro de la RPC se ejecutan como su propietario.
SELECT lives_ok($$
  INSERT INTO fx SELECT 'compra', registrar_compra_animal(p_raza_id := (SELECT id FROM raza WHERE nombre = 'Morucha'),
    p_especie            := 'vacuno',
    p_sexo               := 'hembra',
    p_tipo_productivo_id := (SELECT id FROM fx WHERE clave = 'reproductora'),
    p_fecha_compra       := CURRENT_DATE - 30,
    p_crotal             := 'ES990900000001',
    p_fecha_nacimiento   := CURRENT_DATE - 1000)
$$, 'authenticated puede registrar una compra (RPC que usa las auxiliares internas)');

SELECT is((SELECT created_by FROM animal WHERE id = (SELECT id FROM fx WHERE clave = 'compra')),
  '22222222-2222-2222-2222-222222222222'::UUID, 'animal.created_by = usuario que registra la compra');
SELECT is(
  (SELECT e.created_by FROM eventos e JOIN animal a ON a.evento_creacion_id = e.id
   WHERE a.id = (SELECT id FROM fx WHERE clave = 'compra')),
  '22222222-2222-2222-2222-222222222222'::UUID, 'eventos.created_by = usuario (evento de entrada de la compra)');
SELECT is(
  (SELECT created_by FROM ciclo_reproductivo WHERE animal_id = (SELECT id FROM fx WHERE clave = 'compra')),
  '22222222-2222-2222-2222-222222222222'::UUID, 'ciclo_reproductivo.created_by = usuario (ciclo 1 de la reproductora)');

SELECT is((SELECT count(*)::INT FROM animal WHERE crotal = 'ES990900000001'), 1,
  'authenticated sigue pudiendo leer las tablas directamente');
SELECT throws_ok($$TRUNCATE animal$$, '42501', NULL, 'authenticated no puede vaciar una tabla (TRUNCATE)');
SELECT throws_ok($$SELECT _resolve_tipo_evento_id('ENTRADA')$$, '42501', NULL,
  'authenticated no puede ejecutar directamente una auxiliar interna');

SELECT pg_temp.como('anon');
SELECT throws_ok($$
  SELECT registrar_compra_animal(p_raza_id := (SELECT id FROM raza WHERE nombre = 'Morucha'),
    p_especie := 'vacuno', p_sexo := 'hembra',
    p_tipo_productivo_id := (SELECT id FROM fx WHERE clave = 'reproductora'),
    p_fecha_compra := CURRENT_DATE - 30, p_crotal := 'ES990900000002',
    p_fecha_nacimiento := CURRENT_DATE - 1000)
$$, '42501', NULL, 'anon no puede ejecutar las RPC (error de permiso)');
SELECT throws_ok($$TRUNCATE animal$$, '42501', NULL, 'anon no puede vaciar una tabla (TRUNCATE)');

RESET ROLE;
SELECT * FROM finish();
ROLLBACK;
