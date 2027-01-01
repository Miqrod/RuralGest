-- =============================================================================
-- pgTAP — registrar_reubicacion_animales
--
-- Reglas que protege (decisions.md, PRD014):
--   · destino existente, activo y que admita animales;
--   · lista no vacía, sin duplicados y con todos los animales existentes;
--   · solo animales vivos; un animal ya en el destino se rechaza;
--   · fecha no futura ni anterior al nacimiento, la entrada o el último cambio de ubicación del animal;
--   · atómica: o se mueven todos o ninguno;
--   · genera un CAMBIO_UBICACION por animal (origen → destino, rol self) y mantiene
--     animal.ubicacion_actual_id como snapshot.
--
-- Datos creados dentro del test (instalaciones propias + compras); se deshace al final.
-- =============================================================================
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;

SELECT plan(23);

-- ── Fixtures ──────────────────────────────────────────────────────────────────
CREATE TEMP TABLE fx (clave TEXT PRIMARY KEY, id UUID);

-- Instalaciones propias del test: dos válidas, una inactiva y una que no admite animales
DO $$
DECLARE v UUID;
BEGIN
  INSERT INTO instalacion (nombre, tipo, activo, admite_animales) VALUES ('TEST Cercado origen', 'cercado', true, true) RETURNING id INTO v;
  INSERT INTO fx VALUES ('i1', v);
  INSERT INTO instalacion (nombre, tipo, activo, admite_animales) VALUES ('TEST Cercado destino', 'cercado', true, true) RETURNING id INTO v;
  INSERT INTO fx VALUES ('i2', v);
  INSERT INTO instalacion (nombre, tipo, activo, admite_animales) VALUES ('TEST Inactiva', 'cercado', false, true) RETURNING id INTO v;
  INSERT INTO fx VALUES ('inactiva', v);
  INSERT INTO instalacion (nombre, tipo, activo, admite_animales) VALUES ('TEST Almacén', 'almacen', true, false) RETURNING id INTO v;
  INSERT INTO fx VALUES ('almacen', v);
END $$;

-- Macho de engorde comprado hace 50 días y ubicado en i1 (la compra genera su CAMBIO_UBICACION)
CREATE FUNCTION pg_temp.ternero(p_crotal TEXT) RETURNS UUID LANGUAGE sql AS $$
  SELECT registrar_compra_animal(p_raza_id := (SELECT id FROM raza WHERE nombre = 'Morucha'),
    p_especie            := 'vacuno',
    p_sexo               := 'macho',
    p_tipo_productivo_id := (SELECT id FROM tipo_productivo WHERE nombre = 'Engorde' AND especie = 'vacuno'),
    p_fecha_compra       := CURRENT_DATE - 50,
    p_crotal             := p_crotal,
    p_fecha_nacimiento   := CURRENT_DATE - 300,
    p_ubicacion_id       := (SELECT id FROM fx WHERE clave = 'i1'))
$$;

INSERT INTO fx VALUES ('m1', pg_temp.ternero('ES991100000001'));
INSERT INTO fx VALUES ('m2', pg_temp.ternero('ES991100000002'));
INSERT INTO fx VALUES ('muerto', pg_temp.ternero('ES991100000003'));
SELECT registrar_salida_animal((SELECT id FROM fx WHERE clave = 'muerto'), 'muerte', CURRENT_DATE - 20);

-- Animal comprado hace 50 días SIN ubicación (nacido hace 300): no tiene ningún CAMBIO_UBICACION,
-- así que solo el nacimiento y la entrada limitan la fecha de su primera ubicación.
INSERT INTO fx VALUES ('sin_ubicacion', registrar_compra_animal(p_raza_id := (SELECT id FROM raza WHERE nombre = 'Morucha'),
  p_especie := 'vacuno', p_sexo := 'macho',
  p_tipo_productivo_id := (SELECT id FROM tipo_productivo WHERE nombre = 'Engorde' AND especie = 'vacuno'),
  p_fecha_compra := CURRENT_DATE - 50, p_crotal := 'ES991100000004', p_fecha_nacimiento := CURRENT_DATE - 300,
  p_nombre := 'Moreno'));

CREATE FUNCTION pg_temp.fx(p TEXT) RETURNS UUID LANGUAGE sql AS $$ SELECT id FROM fx WHERE clave = p $$;
CREATE FUNCTION pg_temp.reubicar(p_ids UUID[], p_destino UUID, p_fecha DATE) RETURNS TEXT LANGUAGE sql AS $$
  SELECT format('SELECT registrar_reubicacion_animales(%L::UUID[], %L, %L)', p_ids, p_destino, p_fecha)
$$;

-- ── Validaciones del destino ──────────────────────────────────────────────────
SELECT throws_like(pg_temp.reubicar(ARRAY[pg_temp.fx('m1')], gen_random_uuid(), CURRENT_DATE),
  '%no encontrada%', 'Destino inexistente: se rechaza');
SELECT throws_like(pg_temp.reubicar(ARRAY[pg_temp.fx('m1')], pg_temp.fx('inactiva'), CURRENT_DATE),
  '%está inactiva%', 'Destino inactivo: se rechaza');
SELECT throws_like(pg_temp.reubicar(ARRAY[pg_temp.fx('m1')], pg_temp.fx('almacen'), CURRENT_DATE),
  '%no admite animales%', 'Destino que no admite animales: se rechaza');

-- ── Validaciones de la lista ──────────────────────────────────────────────────
SELECT throws_like(pg_temp.reubicar(ARRAY[]::UUID[], pg_temp.fx('i2'), CURRENT_DATE),
  '%no puede estar vacía%', 'Lista vacía: se rechaza');
SELECT throws_like(pg_temp.reubicar(ARRAY[pg_temp.fx('m1'), pg_temp.fx('m1')], pg_temp.fx('i2'), CURRENT_DATE),
  '%duplicados%', 'IDs duplicados: se rechazan');
SELECT throws_like(pg_temp.reubicar(ARRAY[pg_temp.fx('m1'), gen_random_uuid()], pg_temp.fx('i2'), CURRENT_DATE),
  '%no existen%', 'Un ID inexistente rechaza la operación');

-- ── Validaciones por animal y de fecha ────────────────────────────────────────
SELECT throws_like(pg_temp.reubicar(ARRAY[pg_temp.fx('m1')], pg_temp.fx('i2'), CURRENT_DATE + 1),
  '%no puede ser futura%', 'Fecha futura: se rechaza');
SELECT throws_like(pg_temp.reubicar(ARRAY[pg_temp.fx('muerto')], pg_temp.fx('i2'), CURRENT_DATE),
  'El animal ES991100000003 no está vivo%', 'Animal no vivo: se rechaza; sin nombre, el mensaje lo identifica por su crotal');
SELECT throws_like(pg_temp.reubicar(ARRAY[pg_temp.fx('m1')], pg_temp.fx('i1'), CURRENT_DATE),
  '%ya se encuentra en la instalación destino%', 'Animal ya en el destino: se rechaza');
SELECT throws_like(pg_temp.reubicar(ARRAY[pg_temp.fx('m1')], pg_temp.fx('i2'), CURRENT_DATE - 60),
  '%anterior a la fecha de entrada%', 'Fecha anterior a la entrada del animal: se rechaza');

-- ── Animal sin ubicación previa: nacimiento y entrada limitan la fecha ─────────
SELECT throws_like(pg_temp.reubicar(ARRAY[pg_temp.fx('sin_ubicacion')], pg_temp.fx('i2'), CURRENT_DATE - 400),
  '%anterior a la fecha de nacimiento%', 'Sin ubicación previa: fecha anterior al nacimiento se rechaza');
SELECT throws_like(pg_temp.reubicar(ARRAY[pg_temp.fx('sin_ubicacion')], pg_temp.fx('i2'), CURRENT_DATE - 100),
  '%anterior a la fecha de entrada del animal Moreno (ES991100000004)%',
  'Sin ubicación previa: fecha anterior a la entrada se rechaza y el mensaje lo identifica por nombre y crotal');
SELECT lives_ok(pg_temp.reubicar(ARRAY[pg_temp.fx('sin_ubicacion')], pg_temp.fx('i2'), CURRENT_DATE - 50),
  'Sin ubicación previa: el mismo día de la entrada se acepta');

-- ── Atomicidad ────────────────────────────────────────────────────────────────
SELECT throws_like(pg_temp.reubicar(ARRAY[pg_temp.fx('m1'), pg_temp.fx('muerto')], pg_temp.fx('i2'), CURRENT_DATE),
  '%no está vivo%', 'Atomicidad: un animal no válido rechaza toda la operación');
SELECT is(
  (SELECT ubicacion_actual_id FROM animal WHERE id = pg_temp.fx('m1')),
  pg_temp.fx('i1'),
  'Atomicidad: el animal válido de la operación rechazada no se ha movido');
SELECT is(
  (SELECT count(*)::INT FROM evento_animales ea JOIN eventos e ON e.id = ea.evento_id
   JOIN tipo_evento te ON te.id = e.tipo_evento_id
   WHERE ea.animal_id = pg_temp.fx('m1') AND te.codigo = 'CAMBIO_UBICACION'),
  1,
  'Atomicidad: el animal válido solo tiene el CAMBIO_UBICACION de su compra');

-- ── Reubicación de dos animales ───────────────────────────────────────────────
SELECT is(
  (registrar_reubicacion_animales(ARRAY[pg_temp.fx('m1'), pg_temp.fx('m2')], pg_temp.fx('i2'), CURRENT_DATE - 10) ->> 'procesados')::INT,
  2,
  'Reubicación de dos animales: se procesan los dos');
SELECT is(
  (SELECT count(*)::INT FROM animal WHERE id IN (pg_temp.fx('m1'), pg_temp.fx('m2')) AND ubicacion_actual_id = pg_temp.fx('i2')),
  2,
  'El snapshot ubicacion_actual_id de los dos animales apunta al destino');
SELECT is(
  (SELECT e.ubicacion_origen_id FROM eventos e JOIN evento_animales ea ON ea.evento_id = e.id
   JOIN tipo_evento te ON te.id = e.tipo_evento_id
   WHERE ea.animal_id = pg_temp.fx('m1') AND te.codigo = 'CAMBIO_UBICACION' AND e.fecha::DATE = CURRENT_DATE - 10),
  pg_temp.fx('i1'),
  'El CAMBIO_UBICACION registra la instalación de origen');
SELECT is(
  (SELECT e.ubicacion_destino_id FROM eventos e JOIN evento_animales ea ON ea.evento_id = e.id
   JOIN tipo_evento te ON te.id = e.tipo_evento_id
   WHERE ea.animal_id = pg_temp.fx('m1') AND te.codigo = 'CAMBIO_UBICACION' AND e.fecha::DATE = CURRENT_DATE - 10),
  pg_temp.fx('i2'),
  'El CAMBIO_UBICACION registra la instalación de destino');
SELECT is(
  (SELECT ea.rol::TEXT FROM eventos e JOIN evento_animales ea ON ea.evento_id = e.id
   JOIN tipo_evento te ON te.id = e.tipo_evento_id
   WHERE ea.animal_id = pg_temp.fx('m1') AND te.codigo = 'CAMBIO_UBICACION' AND e.fecha::DATE = CURRENT_DATE - 10),
  'self',
  'El CAMBIO_UBICACION se vincula al animal con rol self');
SELECT is(
  (SELECT count(*)::INT FROM eventos e JOIN evento_animales ea ON ea.evento_id = e.id
   JOIN tipo_evento te ON te.id = e.tipo_evento_id
   WHERE ea.animal_id IN (pg_temp.fx('m1'), pg_temp.fx('m2')) AND te.codigo = 'CAMBIO_UBICACION' AND e.fecha::DATE = CURRENT_DATE - 10),
  2,
  'Se genera un CAMBIO_UBICACION por animal');

-- ── Fecha anterior al último cambio de ubicación (posterior a la entrada) ───────
-- m1 entró hace 50 días y se movió al destino hace 10: volver con fecha de hace 20 es
-- posterior a su entrada pero anterior a su último cambio de ubicación.
SELECT throws_like(pg_temp.reubicar(ARRAY[pg_temp.fx('m1')], pg_temp.fx('i1'), CURRENT_DATE - 20),
  '%anterior al último cambio de ubicación%', 'Fecha anterior al último cambio de ubicación: se rechaza');

SELECT * FROM finish();
ROLLBACK;
