-- =============================================================================
-- pgTAP — coherencia de fechas con el ciclo: cubrición, confirmación y aborto
--
-- Reglas que protege (reproductivo.md, decisions.md):
--   · registrar_cubricion, registrar_confirmacion_gestacion y registrar_aborto rechazan una
--     fecha anterior al inicio del ciclo.
--   · Cubrición y confirmación rechazan un ciclo que ya tiene resultado (p.ej. un ciclo de parto
--     que espera destetes): segunda línea de defensa de PRD013.
--   · Los casos válidos siguen funcionando.
--
-- Sustituye a scripts/verify-fechas-ciclo.sql. Datos creados con las RPC reales; la
-- transacción se deshace al final.
-- =============================================================================
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;

SELECT plan(10);

-- ── Fixtures ──────────────────────────────────────────────────────────────────
-- Reproductora comprada hace 400 días: ciclo 1 en VACÍA desde la fecha de compra.
CREATE FUNCTION pg_temp.vacia(p_crotal TEXT) RETURNS UUID LANGUAGE sql AS $$
  SELECT registrar_compra_animal(p_raza_id := (SELECT id FROM raza WHERE nombre = 'Morucha'),
    p_especie            := 'vacuno',
    p_sexo               := 'hembra',
    p_tipo_productivo_id := (SELECT id FROM tipo_productivo WHERE nombre = 'Reproductora' AND especie = 'vacuno'),
    p_fecha_compra       := CURRENT_DATE - 400,
    p_crotal             := p_crotal,
    p_fecha_nacimiento   := CURRENT_DATE - 1500)
$$;

CREATE FUNCTION pg_temp.ciclo(p_animal UUID) RETURNS UUID LANGUAGE sql AS $$
  SELECT id FROM ciclo_reproductivo WHERE animal_id = p_animal ORDER BY numero_ciclo LIMIT 1
$$;

-- Madre con un ciclo de parto abierto: comprada, cubierta y parida con una cría viva.
CREATE FUNCTION pg_temp.madre_con_cria(p_crotal TEXT) RETURNS UUID LANGUAGE plpgsql AS $$
DECLARE v_madre UUID;
BEGIN
  v_madre := pg_temp.vacia(p_crotal);
  PERFORM registrar_cubricion(v_madre, CURRENT_DATE - 380, pg_temp.ciclo(v_madre), 'cubierta', NULL, 'natural');
  PERFORM registrar_parto(v_madre, CURRENT_DATE - 100, pg_temp.ciclo(v_madre), 1, 1, 0, 'natural');
  RETURN v_madre;
END $$;

CREATE TEMP TABLE fx (clave TEXT PRIMARY KEY, id UUID);
INSERT INTO fx VALUES
  ('cub_ok',    pg_temp.vacia('ES990200000006')),
  ('cub_fecha', pg_temp.vacia('ES990200000005')),
  ('conf_ok',   pg_temp.vacia('ES990200000004')),
  ('conf_fecha', pg_temp.vacia('ES990200000003')),
  ('abo_ok',    pg_temp.vacia('ES990200000002')),
  ('abo_fecha', pg_temp.vacia('ES990200000001')),
  ('madre',     pg_temp.madre_con_cria('ES990200000007'));
CREATE FUNCTION pg_temp.fx(p TEXT) RETURNS UUID LANGUAGE sql AS $$ SELECT id FROM fx WHERE clave = p $$;

-- Para los casos "anterior al inicio del ciclo" se adelanta el inicio del ciclo a hace 10 días y se
-- registra la operación hace 20: así el rechazo es por el inicio del ciclo y no por otra validación.
UPDATE ciclo_reproductivo SET fecha_inicio = CURRENT_DATE - 10
WHERE animal_id IN (pg_temp.fx('cub_fecha'), pg_temp.fx('conf_fecha'), pg_temp.fx('abo_fecha'));

-- ── Cubrición ────────────────────────────────────────────────────────────────
SELECT lives_ok(
  format($$ SELECT registrar_cubricion(%L, CURRENT_DATE - 20, %L, 'cubierta', NULL, 'natural') $$,
         pg_temp.fx('cub_ok'), pg_temp.ciclo(pg_temp.fx('cub_ok'))),
  'Cubrición con fecha válida: aceptada');
SELECT throws_like(
  format($$ SELECT registrar_cubricion(%L, CURRENT_DATE - 20, %L, 'cubierta', NULL, 'natural') $$,
         pg_temp.fx('cub_fecha'), pg_temp.ciclo(pg_temp.fx('cub_fecha'))),
  '%anterior al inicio del ciclo%',
  'Cubrición anterior al inicio del ciclo: rechazada con mensaje claro');

-- ── Confirmación de gestación ────────────────────────────────────────────────
SELECT lives_ok(
  format($$ SELECT registrar_confirmacion_gestacion(%L, CURRENT_DATE - 20, %L) $$,
         pg_temp.fx('conf_ok'), pg_temp.ciclo(pg_temp.fx('conf_ok'))),
  'Confirmación con fecha válida: aceptada');
SELECT throws_like(
  format($$ SELECT registrar_confirmacion_gestacion(%L, CURRENT_DATE - 20, %L) $$,
         pg_temp.fx('conf_fecha'), pg_temp.ciclo(pg_temp.fx('conf_fecha'))),
  '%anterior al inicio del ciclo%',
  'Confirmación anterior al inicio del ciclo: rechazada con mensaje claro');

-- ── Aborto (la hembra se cubre antes, con la RPC real) ───────────────────────
SELECT lives_ok(
  format($$ SELECT registrar_cubricion(%L, CURRENT_DATE - 30, %L, 'cubierta', NULL, 'natural') $$,
         pg_temp.fx('abo_ok'), pg_temp.ciclo(pg_temp.fx('abo_ok'))),
  'Aborto: la hembra se cubre antes');
SELECT lives_ok(
  format($$ SELECT registrar_aborto(%L, CURRENT_DATE - 20) $$, pg_temp.fx('abo_ok')),
  'Aborto con fecha válida: aceptado');

-- Hembra cubierta cuyo ciclo empieza después de la fecha del aborto
UPDATE animal SET estado_reproductivo = 'cubierta' WHERE id = pg_temp.fx('abo_fecha');
SELECT throws_like(
  format($$ SELECT registrar_aborto(%L, CURRENT_DATE - 20) $$, pg_temp.fx('abo_fecha')),
  '%anterior al inicio del ciclo%',
  'Aborto anterior al inicio del ciclo: rechazado con mensaje claro (no salta chk_fechas_ciclo)');

-- ── Ciclo con resultado (parto que espera destetes) ──────────────────────────
SELECT is(
  (SELECT resultado::TEXT FROM ciclo_reproductivo WHERE id = pg_temp.ciclo(pg_temp.fx('madre'))),
  'parto',
  'Fixture: la madre tiene un ciclo con resultado parto, abierto por la cría');
SELECT throws_like(
  format($$ SELECT registrar_cubricion(%L, CURRENT_DATE, %L, 'cubierta', NULL, 'natural') $$,
         pg_temp.fx('madre'), pg_temp.ciclo(pg_temp.fx('madre'))),
  '%resultado fijado%',
  'Cubrición en un ciclo con resultado: rechazada');
SELECT throws_like(
  format($$ SELECT registrar_confirmacion_gestacion(%L, CURRENT_DATE, %L) $$,
         pg_temp.fx('madre'), pg_temp.ciclo(pg_temp.fx('madre'))),
  '%resultado fijado%',
  'Confirmación en un ciclo con resultado: rechazada');

SELECT * FROM finish();
ROLLBACK;
