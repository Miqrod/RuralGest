-- =============================================================================
-- pgTAP — datos mínimos por tipo productivo y restricciones de identificación
--
-- Reglas que protege (PRD016, entrega B; migración 20261229000000):
--   · Vacuno: Engorde, Reproductora y Semental exigen sexo, raza y crotal, tanto al cambiar de
--     tipo como al comprar. Un solo mensaje con todo lo que falta.
--   · Cría y Recría no exigen nada: la compra como Recría y el destete (Cría → Recría) nunca se
--     bloquean por datos pendientes.
--   · Un animal ya consolidado sin esos datos (anterior a la regla) no pasa a otro tipo
--     consolidado hasta completarlos.
--   · Porcino: sin exigencias de crotal ni raza (pendiente de definir).
--   · La compra guarda el crotal normalizado.
--   · Restricciones: crotal de vacuno con formato oficial; exactamente una fecha de nacimiento.
--
-- Datos creados con las RPC reales; la transacción se deshace al final.
-- =============================================================================
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;

SELECT plan(19);

-- ── Fixtures ──────────────────────────────────────────────────────────────────
CREATE FUNCTION pg_temp.tp(p_nombre TEXT, p_especie especie_enum DEFAULT 'vacuno') RETURNS UUID LANGUAGE sql AS $$
  SELECT id FROM tipo_productivo WHERE nombre = p_nombre AND especie = p_especie
$$;
CREATE FUNCTION pg_temp.morucha() RETURNS UUID LANGUAGE sql AS $$ SELECT id FROM raza WHERE nombre = 'Morucha' $$;
-- Compra con los datos que se indiquen (los no indicados quedan vacíos).
CREATE FUNCTION pg_temp.compra(p_tipo TEXT, p_sexo sexo_enum, p_crotal TEXT, p_raza UUID,
                               p_especie especie_enum DEFAULT 'vacuno')
RETURNS UUID LANGUAGE sql AS $$
  SELECT registrar_compra_animal(
    p_especie            := p_especie,
    p_sexo               := p_sexo,
    p_tipo_productivo_id := pg_temp.tp(p_tipo, p_especie),
    p_fecha_compra       := CURRENT_DATE - 400,
    p_crotal             := p_crotal,
    p_raza_id            := p_raza,
    p_fecha_nacimiento   := CURRENT_DATE - 800)
$$;
-- Texto de la llamada, para throws_like / lives_ok.
CREATE FUNCTION pg_temp.q_compra(p_tipo TEXT, p_sexo TEXT, p_crotal TEXT, p_con_raza BOOLEAN,
                                 p_especie TEXT DEFAULT 'vacuno') RETURNS TEXT LANGUAGE sql AS $$
  SELECT format($f$ SELECT pg_temp.compra(%L, %L, %L, %s, %L) $f$,
                p_tipo, p_sexo, p_crotal, CASE WHEN p_con_raza THEN 'pg_temp.morucha()' ELSE 'NULL' END, p_especie)
$$;
CREATE FUNCTION pg_temp.q_cambio(p_animal UUID, p_tipo TEXT) RETURNS TEXT LANGUAGE sql AS $$
  SELECT format($f$ SELECT cambiar_tipo_productivo(%L, %L) $f$, p_animal, pg_temp.tp(p_tipo))
$$;

CREATE TEMP TABLE fx (clave TEXT PRIMARY KEY, id UUID);
INSERT INTO fx VALUES
  ('recria_sin_datos',  pg_temp.compra('Recría', NULL,     NULL,             NULL)),
  ('recria_hembra',     pg_temp.compra('Recría', 'hembra', 'ES999700000001', pg_temp.morucha())),
  ('recria_macho',      pg_temp.compra('Recría', 'macho',  NULL,             pg_temp.morucha())),
  ('engorde_sin_raza',  pg_temp.compra('Engorde', 'hembra', 'ES999700000002', pg_temp.morucha())),
  ('normalizado',       pg_temp.compra('Engorde', 'macho', ' es 9997 0000 0003 ', pg_temp.morucha())),
  ('madre',             pg_temp.compra('Reproductora', 'hembra', 'ES999700000004', pg_temp.morucha()));
CREATE FUNCTION pg_temp.fx(p TEXT) RETURNS UUID LANGUAGE sql AS $$ SELECT id FROM fx WHERE clave = p $$;
-- Simula un dato anterior a la regla: un animal de Engorde sin raza. La compra ya no lo permite;
-- se deja así como administrador.
UPDATE animal SET raza_id = NULL WHERE id = pg_temp.fx('engorde_sin_raza');

-- ── Cambio de tipo productivo ────────────────────────────────────────────────
SELECT throws_like(pg_temp.q_cambio(pg_temp.fx('recria_sin_datos'), 'Engorde'),
  '%a Engorde falta: sexo, raza y crotal%', 'Recría sin ningún dato → Engorde: rechazado, con todo lo que falta');
SELECT throws_like(pg_temp.q_cambio(pg_temp.fx('recria_macho'), 'Semental'),
  '%a Semental falta: crotal%', 'Recría macho sin crotal → Semental: rechazado');
SELECT lives_ok(pg_temp.q_cambio(pg_temp.fx('recria_hembra'), 'Reproductora'),
  'Recría hembra con raza y crotal → Reproductora: aceptado');
SELECT throws_like(pg_temp.q_cambio(pg_temp.fx('engorde_sin_raza'), 'Reproductora'),
  '%a Reproductora falta: raza%', 'Engorde sin raza (dato anterior a la regla) → Reproductora: rechazado');
SELECT is((SELECT t.nombre FROM animal a JOIN tipo_productivo t ON t.id = a.tipo_productivo_id
           WHERE a.id = pg_temp.fx('engorde_sin_raza')),
  'Engorde', 'El dato anterior a la regla no se modifica: sigue en Engorde');

-- ── Compra ───────────────────────────────────────────────────────────────────
SELECT throws_like(pg_temp.q_compra('Reproductora', 'hembra', NULL, false),
  '%como Reproductora falta: raza y crotal%', 'Compra como Reproductora sin raza ni crotal: rechazada');
SELECT throws_like(pg_temp.q_compra('Engorde', 'macho', NULL, true),
  '%como Engorde falta: crotal%', 'Compra como Engorde sin crotal: rechazada');
SELECT throws_like(pg_temp.q_compra('Engorde', NULL, 'ES999700000005', true),
  '%como Engorde falta: sexo%', 'Compra como Engorde sin sexo: rechazada');
SELECT lives_ok(pg_temp.q_compra('Recría', NULL, NULL, false),
  'Compra como Recría sin sexo, raza ni crotal: aceptada');
SELECT is((SELECT crotal FROM animal WHERE id = pg_temp.fx('normalizado')), 'ES999700000003',
  'La compra guarda el crotal normalizado (mayúsculas, sin espacios)');

-- ── Destete: nunca se bloquea por datos pendientes ───────────────────────────
-- Parto por inseminación (sin padre): las crías nacen sin sexo, raza ni crotal.
SELECT registrar_cubricion(pg_temp.fx('madre'), CURRENT_DATE - 380,
  (SELECT id FROM ciclo_reproductivo WHERE animal_id = pg_temp.fx('madre')), 'cubierta', NULL, 'inseminacion');
INSERT INTO fx SELECT 'parto', (registrar_parto(pg_temp.fx('madre'), CURRENT_DATE - 100,
  (SELECT id FROM ciclo_reproductivo WHERE animal_id = pg_temp.fx('madre') AND resultado IS NULL), 2, 2, 0, 'natural')
  ->> 'eventoId')::UUID;
SELECT is((SELECT count(*) FROM animal WHERE madre_id = pg_temp.fx('madre')
           AND sexo IS NULL AND raza_id IS NULL AND crotal IS NULL), 2::BIGINT,
  'Fixture: dos crías sin sexo, raza ni crotal');
SELECT lives_ok(
  format($$ SELECT registrar_destete_crias(%L, CURRENT_DATE - 10) $$,
         (SELECT array_agg(id) FROM animal WHERE madre_id = pg_temp.fx('madre'))),
  'Destete de varias crías sin sexo, raza ni crotal: aceptado');
SELECT is((SELECT count(*) FROM animal a JOIN tipo_productivo t ON t.id = a.tipo_productivo_id
           WHERE a.madre_id = pg_temp.fx('madre') AND t.nombre = 'Recría'), 2::BIGINT,
  'Tras el destete, las dos crías son Recría aunque les falten datos');

-- ── Porcino: sin exigencias de crotal ni raza ────────────────────────────────
SELECT lives_ok(pg_temp.q_compra('Verraco', 'macho', NULL, false, 'porcino'),
  'Porcino: compra de un Verraco sin crotal ni raza aceptada (pendiente de definir)');
SELECT lives_ok(pg_temp.q_compra('Cebo', 'macho', 'P-0001', false, 'porcino'),
  'Porcino: un crotal con otro formato se acepta (la restricción es solo de vacuno)');

-- ── Restricciones de identificación (como administrador) ─────────────────────
SELECT throws_ok(
  format($$ UPDATE animal SET crotal = 'ES12' WHERE id = %L $$, pg_temp.fx('recria_hembra')),
  '23514', NULL, 'Vacuno: un crotal sin el formato oficial lo rechaza la base de datos');
SELECT throws_ok(
  format($$ UPDATE animal SET fecha_nacimiento_estimada = CURRENT_DATE - 900 WHERE id = %L $$, pg_temp.fx('recria_hembra')),
  '23514', NULL, 'Dos fechas de nacimiento a la vez (real y estimada): rechazado');
SELECT throws_ok(
  format($$ UPDATE animal SET fecha_nacimiento = NULL WHERE id = %L $$, pg_temp.fx('recria_hembra')),
  '23514', NULL, 'Sin ninguna fecha de nacimiento: rechazado');

SELECT ok(NOT has_function_privilege('authenticated',
  '_datos_minimos_faltantes(especie_enum, TEXT, sexo_enum, UUID, TEXT)', 'EXECUTE'),
  'authenticated no puede ejecutar la función interna _datos_minimos_faltantes');

SELECT * FROM finish();
ROLLBACK;
