-- =============================================================================
-- pgTAP — registrar_compra_animal
--
-- Reglas que protege (decisions.md, PRD014):
--   · una hembra comprada como Reproductora entra con es_reproductora = true,
--     estado_reproductivo = 'vacia' y su ciclo 1 abierto desde la fecha de compra;
--   · cualquier otro animal entra sin estado reproductivo ni ciclo;
--   · se registra un evento ENTRADA con motivo compra vinculado al animal;
--   · si se indica ubicación: snapshot ubicacion_actual_id + CAMBIO_UBICACION
--     (origen NULL → destino, contexto compra, rol self); el destino debe existir, estar
--     activo y admitir animales;
--   · un animal comprado necesita fecha de nacimiento, real o estimada (chk_fecha_nacimiento);
--   · la fecha de compra no puede ser futura ni anterior a la de nacimiento, real o estimada;
--   · el nombre es opcional; vacío o solo espacios se guarda como NULL.
--
-- Las reglas de tipo productivo y sexo de la compra las cubre scripts/verify-cambiar-tipo.sql.
-- Datos creados dentro del test; la transacción se deshace al final.
-- =============================================================================
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;

SELECT plan(23);

-- ── Fixtures ──────────────────────────────────────────────────────────────────
CREATE TEMP TABLE fx (clave TEXT PRIMARY KEY, id UUID);

DO $$
DECLARE v UUID;
BEGIN
  INSERT INTO instalacion (nombre, tipo, activo, admite_animales) VALUES ('TEST Prado', 'prado', true, true) RETURNING id INTO v;
  INSERT INTO fx VALUES ('prado', v);
  INSERT INTO instalacion (nombre, tipo, activo, admite_animales) VALUES ('TEST Inactiva', 'prado', false, true) RETURNING id INTO v;
  INSERT INTO fx VALUES ('inactiva', v);
  INSERT INTO instalacion (nombre, tipo, activo, admite_animales) VALUES ('TEST Almacén', 'almacen', true, false) RETURNING id INTO v;
  INSERT INTO fx VALUES ('almacen', v);
END $$;

CREATE FUNCTION pg_temp.fx(p TEXT) RETURNS UUID LANGUAGE sql AS $$ SELECT id FROM fx WHERE clave = p $$;
CREATE FUNCTION pg_temp.tp(p TEXT) RETURNS UUID LANGUAGE sql AS $$
  SELECT id FROM tipo_productivo WHERE nombre = p AND especie = 'vacuno'
$$;

-- Compra de una reproductora ubicada en el prado, hace 30 días
INSERT INTO fx VALUES ('repro', registrar_compra_animal(p_raza_id := (SELECT id FROM raza WHERE nombre = 'Morucha'),
  p_especie := 'vacuno', p_sexo := 'hembra', p_tipo_productivo_id := pg_temp.tp('Reproductora'),
  p_fecha_compra := CURRENT_DATE - 30, p_crotal := 'ES990300000002',
  p_fecha_nacimiento := CURRENT_DATE - 900, p_ubicacion_id := pg_temp.fx('prado'),
  p_nombre := '  Lucera  '));

-- Compra de un macho de engorde sin ubicación, con fecha de nacimiento estimada
INSERT INTO fx VALUES ('engorde', registrar_compra_animal(p_raza_id := (SELECT id FROM raza WHERE nombre = 'Morucha'),
  p_especie := 'vacuno', p_sexo := 'macho', p_tipo_productivo_id := pg_temp.tp('Engorde'),
  p_fecha_compra := CURRENT_DATE - 30, p_crotal := 'ES990300000001',
  p_fecha_nacimiento_estimada := CURRENT_DATE - 200));

-- ── Reproductora: estado y ciclo inicial ──────────────────────────────────────
SELECT is(
  (SELECT es_reproductora::TEXT || '/' || estado_reproductivo::TEXT FROM animal WHERE id = pg_temp.fx('repro')),
  'true/vacia',
  'Reproductora: entra con es_reproductora = true y estado VACÍA');
SELECT is(
  (SELECT count(*)::INT FROM ciclo_reproductivo WHERE animal_id = pg_temp.fx('repro')),
  1,
  'Reproductora: se crea un único ciclo');
SELECT is(
  (SELECT numero_ciclo::TEXT || '/' || fecha_inicio::TEXT || '/' || COALESCE(resultado::TEXT, 'NULL') || '/' || COALESCE(fecha_fin::TEXT, 'NULL')
   FROM ciclo_reproductivo WHERE animal_id = pg_temp.fx('repro')),
  '1/' || (CURRENT_DATE - 30)::TEXT || '/NULL/NULL',
  'Reproductora: el ciclo 1 está abierto, sin resultado y empieza en la fecha de compra');

-- ── Evento de entrada ─────────────────────────────────────────────────────────
SELECT is(
  (SELECT m.nombre FROM eventos e JOIN evento_animales ea ON ea.evento_id = e.id
   JOIN tipo_evento te ON te.id = e.tipo_evento_id JOIN motivos_movimiento m ON m.id = e.motivo_id
   WHERE ea.animal_id = pg_temp.fx('repro') AND te.codigo = 'ENTRADA'),
  'compra',
  'Se registra un evento ENTRADA con motivo compra vinculado al animal');
SELECT is(
  (SELECT fecha_entrada FROM animal WHERE id = pg_temp.fx('repro')),
  CURRENT_DATE - 30,
  'fecha_entrada es la fecha de compra');
SELECT is(
  (SELECT origen::TEXT FROM animal WHERE id = pg_temp.fx('repro')),
  'compra',
  'El origen del animal es compra');

-- ── Ubicación inicial ─────────────────────────────────────────────────────────
SELECT is(
  (SELECT ubicacion_actual_id FROM animal WHERE id = pg_temp.fx('repro')),
  pg_temp.fx('prado'),
  'Con ubicación: el snapshot ubicacion_actual_id apunta a la instalación indicada');
SELECT is(
  (SELECT COALESCE(e.ubicacion_origen_id::TEXT, 'NULL') || '/' || (e.ubicacion_destino_id = pg_temp.fx('prado'))::TEXT
          || '/' || (e.metadata_json ->> 'contexto') || '/' || ea.rol::TEXT
   FROM eventos e JOIN evento_animales ea ON ea.evento_id = e.id
   JOIN tipo_evento te ON te.id = e.tipo_evento_id
   WHERE ea.animal_id = pg_temp.fx('repro') AND te.codigo = 'CAMBIO_UBICACION'),
  'NULL/true/compra/self',
  'Con ubicación: CAMBIO_UBICACION desde ninguna instalación al destino, contexto compra, rol self');

-- ── Animal no reproductor y sin ubicación ─────────────────────────────────────
SELECT is(
  (SELECT es_reproductora::TEXT || '/' || COALESCE(estado_reproductivo::TEXT, 'NULL') FROM animal WHERE id = pg_temp.fx('engorde')),
  'false/NULL',
  'No reproductor: entra sin estado reproductivo');
SELECT is(
  (SELECT count(*)::INT FROM ciclo_reproductivo WHERE animal_id = pg_temp.fx('engorde')),
  0,
  'No reproductor: no se crea ningún ciclo');
SELECT is(
  (SELECT count(*)::INT FROM evento_animales ea JOIN eventos e ON e.id = ea.evento_id
   JOIN tipo_evento te ON te.id = e.tipo_evento_id
   WHERE ea.animal_id = pg_temp.fx('engorde') AND te.codigo = 'CAMBIO_UBICACION'),
  0,
  'Sin ubicación: no se genera ningún CAMBIO_UBICACION');
SELECT ok(
  (SELECT ubicacion_actual_id IS NULL FROM animal WHERE id = pg_temp.fx('engorde')),
  'Sin ubicación: ubicacion_actual_id queda vacío');

-- ── Validaciones ──────────────────────────────────────────────────────────────
SELECT throws_like(
  format($$ SELECT registrar_compra_animal(p_raza_id := (SELECT id FROM raza WHERE nombre = 'Morucha'), p_especie := 'vacuno', p_sexo := 'macho', p_tipo_productivo_id := %L,
            p_fecha_compra := CURRENT_DATE, p_fecha_nacimiento := CURRENT_DATE - 100, p_ubicacion_id := %L) $$,
         pg_temp.tp('Recría'), gen_random_uuid()),
  '%Instalación no encontrada%',
  'Destino inexistente: se rechaza');
SELECT throws_like(
  format($$ SELECT registrar_compra_animal(p_raza_id := (SELECT id FROM raza WHERE nombre = 'Morucha'), p_especie := 'vacuno', p_sexo := 'macho', p_tipo_productivo_id := %L,
            p_fecha_compra := CURRENT_DATE, p_fecha_nacimiento := CURRENT_DATE - 100, p_ubicacion_id := %L) $$,
         pg_temp.tp('Recría'), pg_temp.fx('inactiva')),
  '%está inactiva%',
  'Destino inactivo: se rechaza');
SELECT throws_like(
  format($$ SELECT registrar_compra_animal(p_raza_id := (SELECT id FROM raza WHERE nombre = 'Morucha'), p_especie := 'vacuno', p_sexo := 'macho', p_tipo_productivo_id := %L,
            p_fecha_compra := CURRENT_DATE, p_fecha_nacimiento := CURRENT_DATE - 100, p_ubicacion_id := %L) $$,
         pg_temp.tp('Recría'), pg_temp.fx('almacen')),
  '%no admite animales%',
  'Destino que no admite animales: se rechaza');
SELECT throws_like(
  format($$ SELECT registrar_compra_animal(p_raza_id := (SELECT id FROM raza WHERE nombre = 'Morucha'), p_especie := 'vacuno', p_sexo := 'macho', p_tipo_productivo_id := %L,
            p_fecha_compra := CURRENT_DATE) $$,
         pg_temp.tp('Recría')),
  '%chk_una_fecha_nacimiento%',
  'Sin fecha de nacimiento (real ni estimada): se rechaza');

-- ── Nombre ────────────────────────────────────────────────────────────────────
SELECT is(
  (SELECT nombre FROM animal WHERE id = pg_temp.fx('repro')),
  'Lucera',
  'El nombre indicado se guarda sin espacios sobrantes');
SELECT ok(
  (SELECT nombre IS NULL FROM animal WHERE id = pg_temp.fx('engorde')),
  'Sin nombre: queda vacío');
-- Se crea primero y se consulta después: una función volátil dentro del WHERE se ejecutaría
-- una vez por fila recorrida.
INSERT INTO fx VALUES ('espacios', registrar_compra_animal(p_raza_id := (SELECT id FROM raza WHERE nombre = 'Morucha'),
  p_especie := 'vacuno', p_sexo := 'macho', p_tipo_productivo_id := pg_temp.tp('Recría'),
  p_fecha_compra := CURRENT_DATE, p_fecha_nacimiento := CURRENT_DATE - 100, p_nombre := '   '));
SELECT ok(
  (SELECT nombre IS NULL FROM animal WHERE id = pg_temp.fx('espacios')),
  'Un nombre solo con espacios se guarda como vacío');

-- ── Fecha de compra frente al nacimiento ──────────────────────────────────────
SELECT throws_like(
  format($$ SELECT registrar_compra_animal(p_raza_id := (SELECT id FROM raza WHERE nombre = 'Morucha'), p_especie := 'vacuno', p_sexo := 'macho', p_tipo_productivo_id := %L,
            p_fecha_compra := CURRENT_DATE - 10, p_fecha_nacimiento := CURRENT_DATE - 5) $$,
         pg_temp.tp('Recría')),
  '%anterior a la fecha de nacimiento del animal%',
  'Compra anterior a la fecha de nacimiento real: se rechaza');
SELECT throws_like(
  format($$ SELECT registrar_compra_animal(p_raza_id := (SELECT id FROM raza WHERE nombre = 'Morucha'), p_especie := 'vacuno', p_sexo := 'macho', p_tipo_productivo_id := %L,
            p_fecha_compra := CURRENT_DATE - 10, p_fecha_nacimiento_estimada := CURRENT_DATE - 5) $$,
         pg_temp.tp('Recría')),
  '%anterior a la fecha de nacimiento estimada%',
  'Compra anterior a la fecha de nacimiento estimada: se rechaza');
SELECT throws_like(
  format($$ SELECT registrar_compra_animal(p_raza_id := (SELECT id FROM raza WHERE nombre = 'Morucha'), p_especie := 'vacuno', p_sexo := 'macho', p_tipo_productivo_id := %L,
            p_fecha_compra := CURRENT_DATE + 1, p_fecha_nacimiento := CURRENT_DATE - 100) $$,
         pg_temp.tp('Recría')),
  '%no puede ser futura%',
  'Compra con fecha futura: se rechaza');
SELECT lives_ok(
  format($$ SELECT registrar_compra_animal(p_raza_id := (SELECT id FROM raza WHERE nombre = 'Morucha'), p_especie := 'vacuno', p_sexo := 'macho', p_tipo_productivo_id := %L,
            p_fecha_compra := CURRENT_DATE - 5, p_fecha_nacimiento := CURRENT_DATE - 5) $$,
         pg_temp.tp('Recría')),
  'Compra el mismo día del nacimiento: se acepta');

SELECT * FROM finish();
ROLLBACK;
