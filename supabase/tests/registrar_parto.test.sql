-- =============================================================================
-- pgTAP — registrar_parto: cierre del ciclo y coherencia de fechas
--
-- Reglas que protege (parto.md, decisions.md):
--   · Parto con 0 crías vivas: el ciclo se cierra con fecha_fin = fecha del parto.
--   · Parto con crías vivas: el ciclo queda con resultado 'parto' pero abierto (espera al
--     cierre de los vínculos maternos).
--   · La fecha del parto no puede ser anterior al inicio del ciclo.
--   · El resultado de un ciclo nunca se sobrescribe (PRD013).
--
-- Sustituye a scripts/verify-registrar-parto.sql. Datos creados con las RPC reales
-- (compra → cubrición); la transacción se deshace al final.
-- =============================================================================
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;

SELECT plan(6);

-- ── Fixtures ──────────────────────────────────────────────────────────────────
-- Reproductora comprada hace 400 días (ciclo 1 en VACÍA) y cubierta hace 380.
CREATE FUNCTION pg_temp.cubierta(p_crotal TEXT) RETURNS UUID LANGUAGE plpgsql AS $$
DECLARE v_animal UUID; v_ciclo UUID;
BEGIN
  v_animal := registrar_compra_animal(p_raza_id := (SELECT id FROM raza WHERE nombre = 'Morucha'),
    p_especie            := 'vacuno',
    p_sexo               := 'hembra',
    p_tipo_productivo_id := (SELECT id FROM tipo_productivo WHERE nombre = 'Reproductora' AND especie = 'vacuno'),
    p_fecha_compra       := CURRENT_DATE - 400,
    p_crotal             := p_crotal,
    p_fecha_nacimiento   := CURRENT_DATE - 1500);
  SELECT id INTO v_ciclo FROM ciclo_reproductivo WHERE animal_id = v_animal;
  PERFORM registrar_cubricion(v_animal, CURRENT_DATE - 380, v_ciclo, 'cubierta', NULL, 'natural');
  RETURN v_animal;
END $$;

CREATE FUNCTION pg_temp.ciclo(p_animal UUID) RETURNS UUID LANGUAGE sql AS $$
  SELECT id FROM ciclo_reproductivo WHERE animal_id = p_animal ORDER BY numero_ciclo LIMIT 1
$$;

CREATE TEMP TABLE fx (clave TEXT PRIMARY KEY, id UUID);
INSERT INTO fx VALUES
  ('sin_vivos', pg_temp.cubierta('ES991000000001')),
  ('con_vivos', pg_temp.cubierta('ES991000000002')),
  ('fecha',     pg_temp.cubierta('ES991000000003')),
  ('resultado', pg_temp.cubierta('ES991000000004'));
CREATE FUNCTION pg_temp.fx(p TEXT) RETURNS UUID LANGUAGE sql AS $$ SELECT id FROM fx WHERE clave = p $$;

-- ── 0 crías vivas: ciclo cerrado en la fecha del parto ────────────────────────
SELECT lives_ok(
  format($$ SELECT registrar_parto(%L, CURRENT_DATE - 100, %L, 1, 0, 1, 'natural') $$,
         pg_temp.fx('sin_vivos'), pg_temp.ciclo(pg_temp.fx('sin_vivos'))),
  '0 vivos: el parto se registra');
SELECT is(
  (SELECT resultado::TEXT || ' / ' || fecha_fin::TEXT FROM ciclo_reproductivo WHERE id = pg_temp.ciclo(pg_temp.fx('sin_vivos'))),
  'parto / ' || (CURRENT_DATE - 100)::TEXT,
  '0 vivos: ciclo cerrado con resultado parto y fecha_fin = fecha del parto');

-- ── Con crías vivas: resultado parto, ciclo abierto ───────────────────────────
SELECT lives_ok(
  format($$ SELECT registrar_parto(%L, CURRENT_DATE - 100, %L, 2, 1, 1, 'natural') $$,
         pg_temp.fx('con_vivos'), pg_temp.ciclo(pg_temp.fx('con_vivos'))),
  '1 vivo: el parto se registra');
SELECT is(
  (SELECT resultado::TEXT || ' / ' || coalesce(fecha_fin::TEXT, 'abierto') FROM ciclo_reproductivo WHERE id = pg_temp.ciclo(pg_temp.fx('con_vivos'))),
  'parto / abierto',
  '1 vivo: ciclo con resultado parto y abierto (espera al cierre del vínculo)');

-- ── Fecha anterior al inicio del ciclo ───────────────────────────────────────
-- Se adelanta el inicio del ciclo a después de la cubrición, para que la validación "anterior al
-- último evento" no salte antes y el rechazo sea por el motivo que se prueba.
UPDATE ciclo_reproductivo SET fecha_inicio = CURRENT_DATE - 379 WHERE id = pg_temp.ciclo(pg_temp.fx('fecha'));
SELECT throws_like(
  format($$ SELECT registrar_parto(%L, CURRENT_DATE - 380, %L, 1, 0, 1, 'natural') $$,
         pg_temp.fx('fecha'), pg_temp.ciclo(pg_temp.fx('fecha'))),
  '%anterior al inicio del ciclo%',
  'Fecha anterior al inicio del ciclo: rechazada con mensaje claro');

-- ── Ciclo con resultado: no admite otro parto ────────────────────────────────
UPDATE ciclo_reproductivo SET resultado = 'aborto' WHERE id = pg_temp.ciclo(pg_temp.fx('resultado'));
SELECT throws_like(
  format($$ SELECT registrar_parto(%L, CURRENT_DATE - 100, %L, 1, 0, 1, 'natural') $$,
         pg_temp.fx('resultado'), pg_temp.ciclo(pg_temp.fx('resultado'))),
  '%resultado fijado%',
  'Ciclo con resultado: rechazado, el resultado no se sobrescribe');

SELECT * FROM finish();
ROLLBACK;
