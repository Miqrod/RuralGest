-- =============================================================================
-- pgTAP — cambiar_tipo_productivo y validación de tipo en registrar_compra_animal
--
-- Reglas que protege (cambio_tipo_productivo.md, decisions.md):
--   · Reproductora solo hembras; Semental solo machos; el tipo debe ser de la especie del animal.
--   · Cría solo se asigna al nacer y una Cría solo cambia de tipo mediante el destete.
--   · Recría es la fase posterior al destete: no se elige en un cambio de tipo.
--   · No se asigna un tipo desactivado ni uno inexistente.
--   · Sin sexo no se puede pasar a un tipo ligado al sexo, ni a Engorde (vacuno: PRD016 §5.3,
--     los tipos consolidados exigen sexo, raza y crotal; lo prueba a fondo datos_minimos_tipo_productivo).
--   · Una hembra gestante no cambia de tipo.
--   · Ningún rechazo deja eventos.
--   · Reproductora → otro tipo: cierra el ciclo abierto con cierre_manual y saca de reproducción.
--   · Otro tipo → Reproductora: abre el ciclo 1 en VACÍA.
--   · Compra: las mismas reglas de sexo y especie, y no se puede comprar como Cría.
--
-- Sustituye a scripts/verify-cambiar-tipo.sql. Datos creados con las RPC reales; la transacción
-- se deshace al final.
-- =============================================================================
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;

SELECT plan(26);

-- ── Fixtures ──────────────────────────────────────────────────────────────────
CREATE FUNCTION pg_temp.tipo(p_nombre TEXT, p_especie especie_enum DEFAULT 'vacuno') RETURNS UUID LANGUAGE sql AS $$
  SELECT id FROM tipo_productivo WHERE nombre = p_nombre AND especie = p_especie
$$;

-- Animal comprado hace 400 días (nacido hace 1500) del tipo y sexo indicados
CREATE FUNCTION pg_temp.comprado(p_crotal TEXT, p_tipo TEXT, p_sexo sexo_enum) RETURNS UUID LANGUAGE sql AS $$
  SELECT registrar_compra_animal(p_raza_id := (SELECT id FROM raza WHERE nombre = 'Morucha'),
    p_especie            := 'vacuno',
    p_sexo               := p_sexo,
    p_tipo_productivo_id := pg_temp.tipo(p_tipo),
    p_fecha_compra       := CURRENT_DATE - 400,
    p_crotal             := p_crotal,
    p_fecha_nacimiento   := CURRENT_DATE - 1500)
$$;

CREATE TEMP TABLE fx (clave TEXT PRIMARY KEY, id UUID);

DO $$
DECLARE v_gestante UUID; v_madre UUID; v_ciclo UUID; v_parto JSONB;
BEGIN
  INSERT INTO fx VALUES
    ('macho',        pg_temp.comprado('ES990100000004',    'Semental',     'macho')),
    ('hembra',       pg_temp.comprado('ES990100000003',   'Engorde',      'hembra')),
    ('hembra_vacia', pg_temp.comprado('ES990100000007',    'Reproductora', 'hembra')),
    ('vacia_2',      pg_temp.comprado('ES990100000008',  'Reproductora', 'hembra')),
    ('sin_sexo',     pg_temp.comprado('ES990100000006', 'Recría',       'hembra')),
    ('a_repro',      pg_temp.comprado('ES990100000001',  'Recría',       'hembra'));

  -- Gestante: reproductora cubierta y con gestación confirmada
  v_gestante := pg_temp.comprado('ES990100000002', 'Reproductora', 'hembra');
  SELECT id INTO v_ciclo FROM ciclo_reproductivo WHERE animal_id = v_gestante;
  PERFORM registrar_cubricion(v_gestante, CURRENT_DATE - 380, v_ciclo, 'cubierta', NULL, 'natural');
  PERFORM registrar_confirmacion_gestacion(v_gestante, CURRENT_DATE - 300, v_ciclo);
  INSERT INTO fx VALUES ('gestante', v_gestante);

  -- Cría: nacida de un parto registrado con la RPC real
  v_madre := pg_temp.comprado('ES990100000005', 'Reproductora', 'hembra');
  SELECT id INTO v_ciclo FROM ciclo_reproductivo WHERE animal_id = v_madre;
  PERFORM registrar_cubricion(v_madre, CURRENT_DATE - 380, v_ciclo, 'cubierta', NULL, 'natural');
  v_parto := registrar_parto(v_madre, CURRENT_DATE - 100, v_ciclo, 1, 1, 0, 'natural');
  INSERT INTO fx VALUES ('cria', (v_parto -> 'criasIds' ->> 0)::UUID);
END $$;

CREATE FUNCTION pg_temp.fx(p TEXT) RETURNS UUID LANGUAGE sql AS $$ SELECT id FROM fx WHERE clave = p $$;

-- Cambio de tipo como SQL para throws_like / lives_ok
CREATE FUNCTION pg_temp.cambio(p_animal TEXT, p_tipo UUID) RETURNS TEXT LANGUAGE sql AS $$
  SELECT format('SELECT cambiar_tipo_productivo(%L, %L)', pg_temp.fx(p_animal), p_tipo)
$$;

SELECT is((SELECT estado_reproductivo::TEXT FROM animal WHERE id = pg_temp.fx('gestante')), 'gestante',
  'Fixture: la hembra con gestación confirmada está gestante');

-- Eventos antes de los rechazos: ningún rechazo debe dejar eventos
CREATE TEMP TABLE conteo AS SELECT count(*) AS eventos FROM eventos;

-- =============================================================================
-- Rechazos
-- =============================================================================
SELECT throws_like(pg_temp.cambio('macho', pg_temp.tipo('Reproductora')),
  '%solo puede asignarse a hembras%', 'macho → Reproductora: rechazado');
SELECT throws_like(pg_temp.cambio('hembra', pg_temp.tipo('Semental')),
  '%solo puede asignarse a machos%', 'hembra → Semental: rechazado');
SELECT throws_like(pg_temp.cambio('hembra', pg_temp.tipo('Verraco', 'porcino')),
  '%no corresponde a la especie%', 'hembra vacuno → Verraco (porcino): rechazado');
SELECT throws_like(pg_temp.cambio('macho', pg_temp.tipo('Recría', 'porcino')),
  '%no corresponde a la especie%', 'vacuno → Recría (porcino): rechazado');
SELECT throws_like(pg_temp.cambio('macho', pg_temp.tipo('Cría')),
  '%solo se asigna al nacer%', '→ Cría: rechazado');
SELECT throws_like(pg_temp.cambio('macho', gen_random_uuid()),
  '%no encontrado%', '→ tipo inexistente: rechazado');

UPDATE tipo_productivo SET activa = false WHERE id = pg_temp.tipo('Engorde');
SELECT throws_like(pg_temp.cambio('hembra_vacia', pg_temp.tipo('Engorde')),
  '%desactivado%', '→ tipo desactivado: rechazado');
UPDATE tipo_productivo SET activa = true WHERE id = pg_temp.tipo('Engorde');

SELECT throws_like(pg_temp.cambio('hembra_vacia', pg_temp.tipo('Recría')),
  '%fase posterior al destete%', '→ Recría (no se vuelve a Recría): rechazado');
SELECT throws_like(pg_temp.cambio('cria', pg_temp.tipo('Engorde')),
  '%mediante el destete%', 'Cría → cambio manual: rechazado');

UPDATE animal SET sexo = NULL WHERE id = pg_temp.fx('sin_sexo');
SELECT throws_like(pg_temp.cambio('sin_sexo', pg_temp.tipo('Reproductora')),
  '%Indica el sexo%', 'sexo desconocido → Reproductora: rechazado');
SELECT throws_like(pg_temp.cambio('sin_sexo', pg_temp.tipo('Semental')),
  '%Indica el sexo%', 'sexo desconocido → Semental: rechazado');
SELECT throws_like(pg_temp.cambio('gestante', pg_temp.tipo('Engorde')),
  '%gestante%', 'gestante → otro tipo: rechazado');

SELECT is((SELECT count(*) FROM eventos), (SELECT eventos FROM conteo),
  'Ningún rechazo ha dejado eventos');

-- =============================================================================
-- Cambios válidos
-- =============================================================================
-- Antes se aceptaba (Engorde no está ligado al sexo). Desde PRD016 §5.3 el sexo es obligatorio
-- para cualquier tipo consolidado de vacuno.
SELECT throws_like(pg_temp.cambio('sin_sexo', pg_temp.tipo('Engorde')),
  '%a Engorde falta: sexo%', 'sexo desconocido → Engorde: rechazado (dato mínimo)');
SELECT lives_ok(pg_temp.cambio('macho', pg_temp.tipo('Engorde')),
  'macho Semental → Engorde: aceptado');

SELECT lives_ok(pg_temp.cambio('vacia_2', pg_temp.tipo('Engorde')),
  'Reproductora vacía → Engorde: aceptado');
SELECT is(
  (SELECT resultado::TEXT || ' / ' || (fecha_fin IS NOT NULL)::TEXT FROM ciclo_reproductivo
   WHERE animal_id = pg_temp.fx('vacia_2') ORDER BY numero_ciclo DESC LIMIT 1),
  'cierre_manual / true',
  'Reproductora → Engorde: el ciclo abierto se cierra con cierre_manual');
SELECT is(
  (SELECT es_reproductora::TEXT || ' / ' || coalesce(estado_reproductivo::TEXT, 'NULL') FROM animal WHERE id = pg_temp.fx('vacia_2')),
  'false / NULL',
  'Reproductora → Engorde: sale de reproducción (sin estado reproductivo)');

SELECT lives_ok(pg_temp.cambio('a_repro', pg_temp.tipo('Reproductora')),
  'hembra Recría → Reproductora: aceptado');
SELECT is(
  (SELECT count(*)::TEXT || ' ciclo / ' || a.estado_reproductivo::TEXT || ' / ' || a.es_reproductora::TEXT
   FROM animal a JOIN ciclo_reproductivo c ON c.animal_id = a.id
   WHERE a.id = pg_temp.fx('a_repro') GROUP BY a.estado_reproductivo, a.es_reproductora),
  '1 ciclo / vacia / true',
  '→ Reproductora: abre el ciclo 1 en VACÍA y entra en reproducción');

-- =============================================================================
-- Compra: mismas reglas de tipo
-- =============================================================================
CREATE FUNCTION pg_temp.compra(p_sexo sexo_enum, p_tipo UUID) RETURNS TEXT LANGUAGE sql AS $$
  SELECT format($f$SELECT registrar_compra_animal(p_raza_id := (SELECT id FROM raza WHERE nombre = 'Morucha'), p_especie := 'vacuno', p_sexo := %L,
    p_tipo_productivo_id := %L, p_fecha_compra := CURRENT_DATE, p_fecha_nacimiento := CURRENT_DATE - 365)$f$,
    p_sexo, p_tipo)
$$;

SELECT throws_like(pg_temp.compra('hembra', pg_temp.tipo('Cría')),
  '%no puede entrar como Cría%', 'Compra como Cría: rechazada');
SELECT throws_like(pg_temp.compra('macho', pg_temp.tipo('Reproductora')),
  '%solo puede asignarse a hembras%', 'Compra de un macho como Reproductora: rechazada');
SELECT throws_like(pg_temp.compra('hembra', pg_temp.tipo('Semental')),
  '%solo puede asignarse a machos%', 'Compra de una hembra como Semental: rechazada');
SELECT throws_like(pg_temp.compra('hembra', pg_temp.tipo('Cebo', 'porcino')),
  '%no corresponde a la especie%', 'Compra de un vacuno con tipo porcino: rechazada');
SELECT lives_ok(pg_temp.compra('macho', pg_temp.tipo('Recría')),
  'Compra como Recría: aceptada');

SELECT * FROM finish();
ROLLBACK;
