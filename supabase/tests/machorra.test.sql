-- =============================================================================
-- pgTAP — registrar_machorra y registrar_machorra_animales
--
-- Reglas que protege (machorra.md, decisions.md):
--   · solo reproductoras, solo desde VACÍA o CUBIERTA (nunca GESTANTE);
--   · cierra el ciclo actual con resultado 'machorra' y la fecha de hoy;
--   · abre siempre un ciclo nuevo en VACÍA con la misma fecha y limpia la fecha prevista;
--   · el resultado de un ciclo nunca se sobrescribe (PRD013);
--   · varias hembras en una sola operación: atómica (o todas o ninguna).
--
-- Cubre los escenarios marcados como it.todo de integración en tests/machorra.test.ts.
-- Datos creados dentro del test con las RPC reales; la transacción se deshace al final.
-- =============================================================================
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;

SELECT plan(19);

-- ── Fixtures ──────────────────────────────────────────────────────────────────
-- Hembra comprada hace 300 días con el tipo indicado; con Reproductora nace su ciclo 1 en VACÍA.
CREATE FUNCTION pg_temp.hembra(p_crotal TEXT, p_tipo TEXT) RETURNS UUID LANGUAGE sql AS $$
  SELECT registrar_compra_animal(p_raza_id := (SELECT id FROM raza WHERE nombre = 'Morucha'),
    p_especie            := 'vacuno',
    p_sexo               := 'hembra',
    p_tipo_productivo_id := (SELECT id FROM tipo_productivo WHERE nombre = p_tipo AND especie = 'vacuno'),
    p_fecha_compra       := CURRENT_DATE - 300,
    p_crotal             := p_crotal,
    p_fecha_nacimiento   := CURRENT_DATE - 1500)
$$;

CREATE FUNCTION pg_temp.ciclo_actual(p_animal UUID) RETURNS UUID LANGUAGE sql AS $$
  SELECT id FROM ciclo_reproductivo
  WHERE animal_id = p_animal AND fecha_fin IS NULL AND resultado IS NULL
  ORDER BY numero_ciclo DESC LIMIT 1
$$;

CREATE TEMP TABLE fx (clave TEXT PRIMARY KEY, id UUID);

DO $$
DECLARE v UUID;
BEGIN
  -- VACÍA
  INSERT INTO fx VALUES ('v1', pg_temp.hembra('ES990800000004', 'Reproductora'));
  INSERT INTO fx VALUES ('v2', pg_temp.hembra('ES990800000005', 'Reproductora'));
  INSERT INTO fx VALUES ('v3', pg_temp.hembra('ES990800000006', 'Reproductora'));
  -- CUBIERTA (con fecha prevista de parto calculada)
  v := pg_temp.hembra('ES990800000001', 'Reproductora');
  PERFORM registrar_cubricion(v, CURRENT_DATE - 200, pg_temp.ciclo_actual(v), 'cubierta', CURRENT_DATE + 83, 'natural');
  INSERT INTO fx VALUES ('c1', v);
  -- GESTANTE
  v := pg_temp.hembra('ES990800000003', 'Reproductora');
  PERFORM registrar_confirmacion_gestacion(v, CURRENT_DATE - 100, pg_temp.ciclo_actual(v), CURRENT_DATE + 90);
  INSERT INTO fx VALUES ('g1', v);
  -- Hembra no reproductora
  INSERT INTO fx VALUES ('e1', pg_temp.hembra('ES990800000002', 'Engorde'));
  -- Ciclo 1 de v1, para comprobarlo después de la Machorra
  INSERT INTO fx VALUES ('ciclo_v1', pg_temp.ciclo_actual((SELECT id FROM fx WHERE clave = 'v1')));
END $$;

CREATE FUNCTION pg_temp.fx(p TEXT) RETURNS UUID LANGUAGE sql AS $$ SELECT id FROM fx WHERE clave = p $$;

-- ── registrar_machorra: desde VACÍA ───────────────────────────────────────────
SELECT lives_ok(
  format($$ SELECT registrar_machorra(%L) $$, pg_temp.fx('v1')),
  'Machorra desde VACÍA: se registra');

SELECT is(
  (SELECT resultado::TEXT || '/' || fecha_fin::TEXT FROM ciclo_reproductivo WHERE id = pg_temp.fx('ciclo_v1')),
  'machorra/' || CURRENT_DATE::TEXT,
  'El ciclo actual se cierra con resultado machorra y la fecha de hoy');

SELECT is(
  (SELECT numero_ciclo::TEXT || '/' || fecha_inicio::TEXT FROM ciclo_reproductivo
   WHERE id = pg_temp.ciclo_actual(pg_temp.fx('v1'))),
  '2/' || CURRENT_DATE::TEXT,
  'Se abre siempre un ciclo nuevo (número 2) con la misma fecha');

SELECT is(
  (SELECT estado_reproductivo::TEXT FROM animal WHERE id = pg_temp.fx('v1')),
  'vacia',
  'La hembra queda en VACÍA');

SELECT is(
  (SELECT e.ciclo_id FROM eventos e JOIN evento_animales ea ON ea.evento_id = e.id
   JOIN tipo_evento te ON te.id = e.tipo_evento_id
   WHERE ea.animal_id = pg_temp.fx('v1') AND ea.rol = 'madre' AND te.codigo = 'MACHORRA'),
  pg_temp.fx('ciclo_v1'),
  'El evento MACHORRA queda en el ciclo que se cierra, vinculado con rol madre');

-- ── registrar_machorra: desde CUBIERTA ────────────────────────────────────────
SELECT lives_ok(
  format($$ SELECT registrar_machorra(%L) $$, pg_temp.fx('c1')),
  'Machorra desde CUBIERTA: se registra');

SELECT is(
  (SELECT estado_reproductivo::TEXT || '/' || COALESCE(fecha_prevista_parto::TEXT, 'NULL') FROM animal WHERE id = pg_temp.fx('c1')),
  'vacia/NULL',
  'Desde CUBIERTA: queda en VACÍA y se elimina la fecha prevista de parto');

-- ── registrar_machorra: rechazos ──────────────────────────────────────────────
SELECT throws_like(
  format($$ SELECT registrar_machorra(%L) $$, pg_temp.fx('g1')),
  '%Estado reproductivo inválido para machorra%',
  'Desde GESTANTE: se rechaza (el hecho que corresponde es un Aborto)');

SELECT throws_like(
  format($$ SELECT registrar_machorra(%L) $$, pg_temp.fx('e1')),
  '%no es reproductora%',
  'Hembra no reproductora: se rechaza');

-- ── registrar_machorra_animales: validaciones de la lista ─────────────────────
SELECT throws_like(
  $$ SELECT registrar_machorra_animales(ARRAY[]::UUID[]) $$,
  '%no puede estar vacía%',
  'Varias hembras: lista vacía se rechaza');

SELECT throws_like(
  format($$ SELECT registrar_machorra_animales(ARRAY[%L, %L]::UUID[]) $$, pg_temp.fx('v2'), pg_temp.fx('v2')),
  '%duplicados%',
  'Varias hembras: IDs duplicados se rechazan');

SELECT throws_like(
  format($$ SELECT registrar_machorra_animales(ARRAY[%L, %L]::UUID[]) $$, pg_temp.fx('v2'), gen_random_uuid()),
  '%no existen%',
  'Varias hembras: un ID inexistente rechaza la operación');

-- ── registrar_machorra_animales: atomicidad ───────────────────────────────────
SELECT throws_like(
  format($$ SELECT registrar_machorra_animales(ARRAY[%L, %L]::UUID[]) $$, pg_temp.fx('v2'), pg_temp.fx('g1')),
  '%Estado reproductivo inválido para machorra%',
  'Atomicidad: una hembra GESTANTE en la lista rechaza toda la operación');

SELECT is(
  (SELECT count(*)::INT FROM ciclo_reproductivo WHERE animal_id = pg_temp.fx('v2') AND resultado = 'machorra'),
  0,
  'Atomicidad: la hembra válida de la operación rechazada no queda marcada');

SELECT is(
  (SELECT count(*)::INT FROM evento_animales ea JOIN eventos e ON e.id = ea.evento_id
   JOIN tipo_evento te ON te.id = e.tipo_evento_id
   WHERE ea.animal_id = pg_temp.fx('v2') AND te.codigo = 'MACHORRA'),
  0,
  'Atomicidad: la operación rechazada no deja ningún evento MACHORRA');

-- ── registrar_machorra_animales: dos hembras ──────────────────────────────────
SELECT is(
  (registrar_machorra_animales(ARRAY[pg_temp.fx('v2'), pg_temp.fx('v3')]) ->> 'procesados')::INT,
  2,
  'Varias hembras: se procesan las dos');

SELECT is(
  (SELECT count(*)::INT FROM ciclo_reproductivo
   WHERE animal_id IN (pg_temp.fx('v2'), pg_temp.fx('v3')) AND resultado = 'machorra' AND fecha_fin = CURRENT_DATE),
  2,
  'Varias hembras: cada una cierra su ciclo con resultado machorra');

SELECT is(
  (SELECT count(*)::INT FROM ciclo_reproductivo
   WHERE animal_id IN (pg_temp.fx('v2'), pg_temp.fx('v3')) AND fecha_fin IS NULL AND resultado IS NULL AND fecha_inicio = CURRENT_DATE),
  2,
  'Varias hembras: cada una tiene un ciclo nuevo abierto con la fecha de hoy');

-- ── Inmutabilidad del resultado ───────────────────────────────────────────────
SELECT is(
  (SELECT resultado::TEXT FROM ciclo_reproductivo WHERE id = pg_temp.fx('ciclo_v1')),
  'machorra',
  'El ciclo cerrado conserva su resultado (no se sobrescribe con operaciones posteriores)');

SELECT * FROM finish();
ROLLBACK;
