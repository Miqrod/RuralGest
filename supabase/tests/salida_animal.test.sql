-- =============================================================================
-- pgTAP — registrar_salida_animal: coherencia de fechas y DESTETE implícito
--
-- Reglas que protege (salida-animal.md, decisions.md):
--   Fechas. La salida no puede ser:
--     · futura;
--     · anterior a la fecha de nacimiento ni a la de entrada;
--     · anterior al último hecho registrado del animal;
--     · anterior al inicio de un ciclo reproductivo abierto.
--     Una fecha igual al último hecho registrado se acepta.
--   DESTETE implícito (la venta o muerte rompe la dependencia materna):
--     · sale la cría → DESTETE con metadata cierre_por_salida_cria = muerte|venta;
--     · sale la madre → un DESTETE por cría con cierre_por_salida_madre, y las crías pasan a Recría;
--     · ningún DESTETE lleva las claves antiguas (cierre_por_salida / cierre_por_cria).
--
-- Sustituye a scripts/verify-salida-fechas.sql y scripts/verify-destete-implicito.sql. Datos
-- creados con las RPC reales; la transacción se deshace al final.
-- =============================================================================
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;

SELECT plan(13);

-- ── Fixtures ──────────────────────────────────────────────────────────────────
-- Animal comprado hace 500 días (nacido hace 1000), del tipo indicado.
CREATE FUNCTION pg_temp.comprado(p_crotal TEXT, p_tipo TEXT, p_sexo sexo_enum) RETURNS UUID LANGUAGE sql AS $$
  SELECT registrar_compra_animal(p_raza_id := (SELECT id FROM raza WHERE nombre = 'Morucha'),
    p_especie            := 'vacuno',
    p_sexo               := p_sexo,
    p_tipo_productivo_id := (SELECT id FROM tipo_productivo WHERE nombre = p_tipo AND especie = 'vacuno'),
    p_fecha_compra       := CURRENT_DATE - 500,
    p_crotal             := p_crotal,
    p_fecha_nacimiento   := CURRENT_DATE - 1000)
$$;

-- Madre comprada, cubierta y parida hace 100 días con p_vivos crías. Devuelve madre y crías.
CREATE FUNCTION pg_temp.madre_con_crias(p_crotal TEXT, p_vivos INT) RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE v_madre UUID; v_ciclo UUID; v_parto JSONB;
BEGIN
  v_madre := pg_temp.comprado(p_crotal, 'Reproductora', 'hembra');
  SELECT id INTO v_ciclo FROM ciclo_reproductivo WHERE animal_id = v_madre;
  PERFORM registrar_cubricion(v_madre, CURRENT_DATE - 380, v_ciclo, 'cubierta', NULL, 'natural');
  v_parto := registrar_parto(v_madre, CURRENT_DATE - 100, v_ciclo, p_vivos, p_vivos, 0, 'natural');
  RETURN jsonb_build_object('madre', v_madre, 'crias', v_parto -> 'criasIds');
END $$;

CREATE TEMP TABLE fx (clave TEXT PRIMARY KEY, id UUID);

DO $$
DECLARE v_inst UUID; v_animal UUID; a JSONB; b JSONB;
BEGIN
  -- Instalación de prueba para registrar un hecho posterior a la entrada (reubicación hace 100 días)
  INSERT INTO instalacion (nombre, tipo) VALUES ('ES991200000002', 'corral') RETURNING id INTO v_inst;

  v_animal := pg_temp.comprado('ES991200000003', 'Engorde', 'macho');
  PERFORM registrar_reubicacion_animales(ARRAY[v_animal], v_inst, CURRENT_DATE - 100);
  INSERT INTO fx VALUES ('fechas', v_animal);

  INSERT INTO fx VALUES ('ciclo', pg_temp.comprado('ES991200000001', 'Reproductora', 'hembra'));

  a := pg_temp.madre_con_crias('ES991200000004', 1);  -- sale la cría
  b := pg_temp.madre_con_crias('ES991200000005', 2);  -- sale la madre
  INSERT INTO fx VALUES
    ('cria_a',  (a->'crias'->>0)::UUID),
    ('madre_b', (b->>'madre')::UUID),
    ('b1',      (b->'crias'->>0)::UUID),
    ('b2',      (b->'crias'->>1)::UUID);
END $$;

CREATE FUNCTION pg_temp.fx(p TEXT) RETURNS UUID LANGUAGE sql AS $$ SELECT id FROM fx WHERE clave = p $$;

-- DESTETE de un animal con un rol dado (madre o cría), con su metadata
CREATE FUNCTION pg_temp.destetes(p_animal UUID, p_rol TEXT) RETURNS SETOF JSONB LANGUAGE sql AS $$
  SELECT e.metadata_json FROM eventos e
  JOIN tipo_evento te ON te.id = e.tipo_evento_id AND te.codigo = 'DESTETE'
  JOIN evento_animales ea ON ea.evento_id = e.id AND ea.animal_id = p_animal AND ea.rol::TEXT = p_rol
$$;

-- =============================================================================
-- Fechas
-- =============================================================================
SELECT throws_like(
  format($$ SELECT registrar_salida_animal(%L, 'venta', CURRENT_DATE + 1) $$, pg_temp.fx('fechas')),
  '%no puede ser futura%', 'Fecha futura: rechazada');
SELECT throws_like(
  format($$ SELECT registrar_salida_animal(%L, 'muerte', CURRENT_DATE - 1001) $$, pg_temp.fx('fechas')),
  '%anterior a la fecha de nacimiento%', 'Anterior al nacimiento: rechazada con mensaje claro');
SELECT throws_like(
  format($$ SELECT registrar_salida_animal(%L, 'venta', CURRENT_DATE - 600) $$, pg_temp.fx('fechas')),
  '%anterior a la fecha de entrada%', 'Anterior a la entrada: rechazada con mensaje claro');
SELECT throws_like(
  format($$ SELECT registrar_salida_animal(%L, 'venta', CURRENT_DATE - 200) $$, pg_temp.fx('fechas')),
  '%anterior al último hecho registrado%', 'Anterior al último hecho registrado: rechazada con mensaje claro');

-- Ciclo abierto que empieza después de la entrada (se adelanta su inicio): la salida el día de la
-- entrada es anterior al inicio del ciclo y debe rechazarse por ese motivo, no por chk_fechas_ciclo.
UPDATE ciclo_reproductivo SET fecha_inicio = CURRENT_DATE - 499 WHERE animal_id = pg_temp.fx('ciclo');
SELECT throws_like(
  format($$ SELECT registrar_salida_animal(%L, 'venta', CURRENT_DATE - 500) $$, pg_temp.fx('ciclo')),
  '%anterior al inicio del ciclo reproductivo abierto%',
  'Anterior al inicio del ciclo abierto: rechazada con mensaje claro (no salta chk_fechas_ciclo)');

SELECT lives_ok(
  format($$ SELECT registrar_salida_animal(%L, 'venta', CURRENT_DATE - 100) $$, pg_temp.fx('fechas')),
  'Mismo día que el último hecho registrado: aceptada');

-- =============================================================================
-- DESTETE implícito
-- =============================================================================
SELECT lives_ok(
  format($$ SELECT registrar_salida_animal(%L, 'muerte', CURRENT_DATE) $$, pg_temp.fx('cria_a')),
  'Sale la cría: la salida se registra');
SELECT is(
  (SELECT m FROM pg_temp.destetes(pg_temp.fx('cria_a'), 'cria') m),
  '{"cierre_por_salida_cria": "muerte"}'::JSONB,
  'Sale la cría: DESTETE implícito con cierre_por_salida_cria = muerte');

SELECT lives_ok(
  format($$ SELECT registrar_salida_animal(%L, 'venta', CURRENT_DATE) $$, pg_temp.fx('madre_b')),
  'Sale la madre: la salida se registra');
SELECT is(
  (SELECT count(*)::INT FROM pg_temp.destetes(pg_temp.fx('madre_b'), 'madre') m
   WHERE m = '{"cierre_por_salida_madre": "venta"}'::JSONB),
  2,
  'Sale la madre: un DESTETE implícito por cría, con cierre_por_salida_madre = venta');
SELECT is(
  (SELECT string_agg(tp.nombre, ',' ORDER BY a.id) FROM animal a JOIN tipo_productivo tp ON tp.id = a.tipo_productivo_id
   WHERE a.id IN (pg_temp.fx('b1'), pg_temp.fx('b2'))),
  'Recría,Recría',
  'Sale la madre: sus crías pasan a Recría');
SELECT is(
  (SELECT string_agg(estado_vinculo_materno::TEXT, ',') FROM animal WHERE id IN (pg_temp.fx('b1'), pg_temp.fx('b2'))),
  'finalizado,finalizado',
  'Sale la madre: el vínculo materno de sus crías queda finalizado');

SELECT is(
  (SELECT count(*)::INT FROM eventos WHERE metadata_json ?| ARRAY['cierre_por_salida', 'cierre_por_cria']),
  0,
  'Ningún evento lleva las claves antiguas del destete implícito');

SELECT * FROM finish();
ROLLBACK;
