-- =============================================================================
-- pgTAP — registrar_destete_crias
--
-- Decisiones que protege (decisions.md):
--   · PRD013-fix: destete de varias crías en un único RPC, atómico (o todas o ninguna).
--   · ciclo_id histórico: el DESTETE se asocia al ciclo del Parto de la cría, no al ciclo
--     actual de la madre.
--   · el cierre del ciclo del Parto se evalúa al final, tras procesar todas las crías.
--   · Cría → Recría en el destete (única transición automática de tipo productivo).
--
-- Los datos se crean dentro del test con las RPC reales (compra → cubrición → parto) y la
-- transacción se deshace al final: no depende del seed ni deja datos.
-- Ejecutar: supabase test db   (o ./scripts/verify-all.sh)
-- =============================================================================
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;

SELECT plan(19);

-- ── Fixtures ──────────────────────────────────────────────────────────────────
-- Madre reproductora comprada hace 400 días, cubierta hace 380 y parida hace 100.
-- Devuelve la madre, el ciclo del parto y las crías vivas.
CREATE FUNCTION pg_temp.madre_con_crias(p_crotal TEXT, p_vivos INT) RETURNS JSONB
LANGUAGE plpgsql AS $$
DECLARE
  v_madre UUID;
  v_ciclo UUID;
  v_parto JSONB;
BEGIN
  -- chk_fecha_nacimiento exige fecha de nacimiento (real o estimada) en un animal comprado
  v_madre := registrar_compra_animal(p_raza_id := (SELECT id FROM raza WHERE nombre = 'Morucha'),
    p_especie            := 'vacuno',
    p_sexo               := 'hembra',
    p_tipo_productivo_id := (SELECT id FROM tipo_productivo WHERE nombre = 'Reproductora' AND especie = 'vacuno'),
    p_fecha_compra       := CURRENT_DATE - 400,
    p_crotal             := p_crotal,
    p_fecha_nacimiento   := CURRENT_DATE - 1500);
  SELECT id INTO v_ciclo FROM ciclo_reproductivo WHERE animal_id = v_madre;
  PERFORM registrar_cubricion(v_madre, CURRENT_DATE - 380, v_ciclo, 'cubierta', NULL, 'natural');
  v_parto := registrar_parto(v_madre, CURRENT_DATE - 100, v_ciclo, p_vivos, p_vivos, 0, 'natural');
  RETURN jsonb_build_object('madre', v_madre, 'ciclo', v_ciclo, 'crias', v_parto -> 'criasIds');
END;
$$;

CREATE TEMP TABLE fx (clave TEXT PRIMARY KEY, id UUID);

DO $$
DECLARE a JSONB; b JSONB;
BEGIN
  a := pg_temp.madre_con_crias('ES990400000001', 2);
  b := pg_temp.madre_con_crias('ES990400000002', 2);
  INSERT INTO fx VALUES
    ('madre_a', (a->>'madre')::UUID), ('ciclo_a', (a->>'ciclo')::UUID),
    ('a1', (a->'crias'->>0)::UUID),   ('a2', (a->'crias'->>1)::UUID),
    ('madre_b', (b->>'madre')::UUID), ('ciclo_b', (b->>'ciclo')::UUID),
    ('b1', (b->'crias'->>0)::UUID),   ('b2', (b->'crias'->>1)::UUID);
END $$;

CREATE FUNCTION pg_temp.fx(p TEXT) RETURNS UUID LANGUAGE sql AS $$ SELECT id FROM fx WHERE clave = p $$;

-- ── Validaciones previas ──────────────────────────────────────────────────────
SELECT throws_like(
  $$ SELECT registrar_destete_crias(ARRAY[]::UUID[], CURRENT_DATE) $$,
  '%al menos una cría%',
  'Lista vacía: se rechaza');

SELECT throws_like(
  format($$ SELECT registrar_destete_crias(ARRAY[%L]::UUID[], CURRENT_DATE + 1) $$, pg_temp.fx('a1')),
  '%no puede ser futura%',
  'Fecha futura: se rechaza');

SELECT throws_like(
  format($$ SELECT registrar_destete_crias(ARRAY[%L]::UUID[], CURRENT_DATE - 101) $$, pg_temp.fx('a1')),
  '%anterior a la fecha de nacimiento%',
  'Fecha anterior al nacimiento de la cría: se rechaza');

-- ── Atomicidad: una cría no elegible revierte toda la operación ───────────────
SELECT throws_like(
  format($$ SELECT registrar_destete_crias(ARRAY[%L, %L]::UUID[], CURRENT_DATE) $$, pg_temp.fx('a1'), pg_temp.fx('madre_a')),
  '%no está en etapa "Cría"%',
  'Atomicidad: incluir un animal que no es Cría rechaza la operación');

SELECT is(
  (SELECT a.estado_vinculo_materno::TEXT || '/' || tp.nombre
   FROM animal a JOIN tipo_productivo tp ON tp.id = a.tipo_productivo_id WHERE a.id = pg_temp.fx('a1')),
  'activo/Cría',
  'Atomicidad: la cría válida de la operación rechazada sigue siendo Cría con vínculo activo');

SELECT is(
  (SELECT count(*)::INT FROM evento_animales ea JOIN eventos e ON e.id = ea.evento_id
   JOIN tipo_evento te ON te.id = e.tipo_evento_id
   WHERE ea.animal_id = pg_temp.fx('a1') AND te.codigo = 'DESTETE'),
  0,
  'Atomicidad: la operación rechazada no deja ningún evento DESTETE');

-- ── Destete parcial (una de dos crías) ────────────────────────────────────────
SELECT lives_ok(
  format($$ SELECT registrar_destete_crias(ARRAY[%L]::UUID[], CURRENT_DATE - 10) $$, pg_temp.fx('a1')),
  'Destete parcial de la primera cría: se registra');

SELECT is(
  (SELECT a.estado_vinculo_materno::TEXT || '/' || tp.nombre
   FROM animal a JOIN tipo_productivo tp ON tp.id = a.tipo_productivo_id WHERE a.id = pg_temp.fx('a1')),
  'finalizado/Recría',
  'La cría destetada pasa a Recría con el vínculo finalizado');

SELECT is(
  (SELECT e.ciclo_id FROM eventos e JOIN evento_animales ea ON ea.evento_id = e.id
   JOIN tipo_evento te ON te.id = e.tipo_evento_id
   WHERE ea.animal_id = pg_temp.fx('a1') AND ea.rol = 'cria' AND te.codigo = 'DESTETE'),
  pg_temp.fx('ciclo_a'),
  'ciclo_id histórico: el DESTETE va al ciclo del Parto de la cría');

SELECT isnt(
  pg_temp.fx('ciclo_a'),
  (SELECT id FROM ciclo_reproductivo WHERE animal_id = pg_temp.fx('madre_a') AND fecha_fin IS NULL AND resultado IS NULL),
  'ciclo_id histórico: el ciclo del Parto no es el ciclo actual de la madre');

SELECT is(
  (SELECT string_agg(ea.rol::TEXT, ',' ORDER BY ea.rol::TEXT) FROM eventos e JOIN evento_animales ea ON ea.evento_id = e.id
   WHERE e.id = (SELECT ea2.evento_id FROM evento_animales ea2 JOIN eventos e2 ON e2.id = ea2.evento_id
                 JOIN tipo_evento te ON te.id = e2.tipo_evento_id
                 WHERE ea2.animal_id = pg_temp.fx('a1') AND te.codigo = 'DESTETE')),
  'cria,madre',
  'El DESTETE se vincula a la cría y a la madre');

SELECT ok(
  (SELECT fecha_fin IS NULL FROM ciclo_reproductivo WHERE id = pg_temp.fx('ciclo_a')),
  'Destete parcial: el ciclo del Parto sigue abierto (queda otra cría dependiente)');

-- ── Destete de la última cría: cierra el ciclo del Parto ──────────────────────
SELECT lives_ok(
  format($$ SELECT registrar_destete_crias(ARRAY[%L]::UUID[], CURRENT_DATE - 5) $$, pg_temp.fx('a2')),
  'Destete de la última cría: se registra');

SELECT is(
  (SELECT fecha_fin::TEXT || '/' || resultado::TEXT FROM ciclo_reproductivo WHERE id = pg_temp.fx('ciclo_a')),
  (CURRENT_DATE - 5)::TEXT || '/parto',
  'Última cría: el ciclo del Parto se cierra con la fecha del destete y conserva el resultado parto');

SELECT is(
  (SELECT estado_reproductivo::TEXT FROM animal WHERE id = pg_temp.fx('madre_a')),
  'vacia',
  'El cierre del ciclo histórico no cambia el estado reproductivo actual de la madre');

SELECT throws_like(
  format($$ SELECT registrar_destete_crias(ARRAY[%L]::UUID[], CURRENT_DATE) $$, pg_temp.fx('a1')),
  '%no está en etapa "Cría"%',
  'Una cría ya destetada no puede destetarse de nuevo');

-- ── Dos crías del mismo Parto en una sola operación ───────────────────────────
SELECT is(
  (registrar_destete_crias(ARRAY[pg_temp.fx('b1'), pg_temp.fx('b2')], CURRENT_DATE - 3) ->> 'cicloCerrado')::BOOLEAN,
  true,
  'Dos crías en una operación: el cierre se evalúa al final y el ciclo se cierra');

SELECT is(
  (SELECT count(*)::INT FROM animal a JOIN tipo_productivo tp ON tp.id = a.tipo_productivo_id
   WHERE a.id IN (pg_temp.fx('b1'), pg_temp.fx('b2')) AND tp.nombre = 'Recría' AND a.estado_vinculo_materno = 'finalizado'),
  2,
  'Dos crías en una operación: las dos pasan a Recría con el vínculo finalizado');

SELECT is(
  (SELECT fecha_fin FROM ciclo_reproductivo WHERE id = pg_temp.fx('ciclo_b')),
  CURRENT_DATE - 3,
  'Dos crías en una operación: el ciclo del Parto queda cerrado con la fecha del destete');

SELECT * FROM finish();
ROLLBACK;
