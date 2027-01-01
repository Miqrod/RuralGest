-- =============================================================================
-- pgTAP — macho y padre en cubrición, confirmación y parto; raza de las crías
--
-- Reglas que protege (PRD016, entrega C; migración 20261228000000):
--   · El macho de la cubrición y el padre de la confirmación, si se indican, existen, son de la
--     misma especie y son machos (_bloquear_macho). No se exige que estén vivos ni que sean
--     Semental.
--   · El parto deduce el padre de los eventos del ciclo: el macho de la última cubrición y, si no
--     hay, el padre de la confirmación. Lo valida igual. Ya no admite p_padre_id ni p_raza_cria_id.
--   · Raza de las crías (vivas y muertas), calculada en el parto: misma raza de ambos → esa;
--     distinta → Cruzada de la especie; falta alguna → NULL.
--
-- El bloqueo FOR SHARE del macho no se puede probar en pgTAP (una sola sesión): se revisa en el
-- código. Datos creados con las RPC reales; la transacción se deshace al final.
-- =============================================================================
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;

SELECT plan(22);

-- ── Fixtures ──────────────────────────────────────────────────────────────────
CREATE FUNCTION pg_temp.tp(p_nombre TEXT, p_especie especie_enum DEFAULT 'vacuno') RETURNS UUID LANGUAGE sql AS $$
  SELECT id FROM tipo_productivo WHERE nombre = p_nombre AND especie = p_especie
$$;
CREATE FUNCTION pg_temp.raza(p TEXT) RETURNS UUID LANGUAGE sql AS $$ SELECT id FROM raza WHERE nombre = p $$;
-- Crotal válido y único para cada compra (los tipos consolidados de vacuno lo exigen).
CREATE TEMP SEQUENCE crotal_prueba;
CREATE FUNCTION pg_temp.compra(p_tipo TEXT, p_sexo sexo_enum, p_raza TEXT DEFAULT NULL,
                               p_especie especie_enum DEFAULT 'vacuno')
RETURNS UUID LANGUAGE sql AS $$
  SELECT registrar_compra_animal(
    p_especie            := p_especie,
    p_sexo               := p_sexo,
    p_tipo_productivo_id := pg_temp.tp(p_tipo, p_especie),
    p_fecha_compra       := CURRENT_DATE - 400,
    p_crotal             := 'ES98' || lpad(nextval('crotal_prueba')::TEXT, 10, '0'),
    p_raza_id            := pg_temp.raza(p_raza),
    p_fecha_nacimiento   := CURRENT_DATE - 1500)
$$;
CREATE FUNCTION pg_temp.ciclo(p_animal UUID) RETURNS UUID LANGUAGE sql AS $$
  SELECT id FROM ciclo_reproductivo WHERE animal_id = p_animal ORDER BY numero_ciclo DESC LIMIT 1
$$;

CREATE TEMP TABLE fx (clave TEXT PRIMARY KEY, id UUID);
INSERT INTO fx VALUES
  -- Machos
  ('sem_morucha',   pg_temp.compra('Semental', 'macho', 'Morucha')),
  ('sem_charolesa', pg_temp.compra('Semental', 'macho', 'Charolesa')),
  ('sin_sexo',      pg_temp.compra('Recría',   NULL)),
  ('verraco',       pg_temp.compra('Verraco',  'macho', NULL, 'porcino')),
  -- Hembras
  ('h_validacion',  pg_temp.compra('Reproductora', 'hembra', 'Morucha')),
  ('h_conf',        pg_temp.compra('Reproductora', 'hembra', 'Morucha')),
  ('madre_misma',   pg_temp.compra('Reproductora', 'hembra', 'Morucha')),
  ('madre_cruce',   pg_temp.compra('Reproductora', 'hembra', 'Morucha')),
  ('madre_sinraza', pg_temp.compra('Reproductora', 'hembra', 'Morucha')),
  ('madre_ia',      pg_temp.compra('Reproductora', 'hembra', 'Morucha')),
  ('madre_conf',    pg_temp.compra('Reproductora', 'hembra', 'Morucha')),
  ('madre_recub',   pg_temp.compra('Reproductora', 'hembra', 'Morucha')),
  ('madre_legado',  pg_temp.compra('Reproductora', 'hembra', 'Morucha'));
CREATE FUNCTION pg_temp.fx(p TEXT) RETURNS UUID LANGUAGE sql AS $$ SELECT id FROM fx WHERE clave = p $$;
-- Simula un dato anterior a la regla de datos mínimos (PRD016 §5.3): una Reproductora sin raza.
-- La compra ya no lo permite; se deja así como administrador.
UPDATE animal SET raza_id = NULL WHERE id = pg_temp.fx('madre_sinraza');

-- Cubrición natural con macho, o inseminación (sin macho).
CREATE FUNCTION pg_temp.cubrir(p_hembra TEXT, p_macho TEXT, p_dias INT DEFAULT 380) RETURNS UUID LANGUAGE sql AS $$
  SELECT registrar_cubricion(pg_temp.fx(p_hembra), CURRENT_DATE - p_dias, pg_temp.ciclo(pg_temp.fx(p_hembra)),
                             'cubierta', NULL, CASE WHEN p_macho IS NULL THEN 'inseminacion' ELSE 'natural' END,
                             pg_temp.fx(p_macho))
$$;
-- Parto con 1 cría viva y 1 muerta.
CREATE FUNCTION pg_temp.parir(p_madre TEXT) RETURNS JSONB LANGUAGE sql AS $$
  SELECT registrar_parto(pg_temp.fx(p_madre), CURRENT_DATE - 100, pg_temp.ciclo(pg_temp.fx(p_madre)), 2, 1, 1, 'natural')
$$;
-- "padre / raza" de las crías de una madre (todas iguales), con nombres legibles.
CREATE FUNCTION pg_temp.crias(p_madre TEXT) RETURNS TEXT LANGUAGE sql AS $$
  SELECT string_agg(DISTINCT coalesce((SELECT clave FROM fx WHERE id = a.padre_id), '∅') || ' / ' ||
                             coalesce((SELECT nombre FROM raza WHERE id = a.raza_id), '∅'), ', ')
  FROM animal a WHERE a.madre_id = pg_temp.fx(p_madre)
$$;

-- ── Cubrición: macho validado ────────────────────────────────────────────────
SELECT throws_like(
  format($$ SELECT registrar_cubricion(%L, CURRENT_DATE - 380, %L, 'cubierta', NULL, 'natural', %L) $$,
         pg_temp.fx('h_validacion'), pg_temp.ciclo(pg_temp.fx('h_validacion')), gen_random_uuid()),
  '%macho de la cubrición indicado no existe%', 'Cubrición con un macho inexistente: rechazada');
SELECT throws_like($$ SELECT pg_temp.cubrir('h_validacion', 'h_conf') $$,
  '%no es un macho (sexo: hembra)%', 'Cubrición con una hembra como macho: rechazada');
SELECT throws_like($$ SELECT pg_temp.cubrir('h_validacion', 'sin_sexo') $$,
  '%no es un macho (sexo: sin determinar)%', 'Cubrición con un macho sin sexo: rechazada');
SELECT throws_like($$ SELECT pg_temp.cubrir('h_validacion', 'verraco') $$,
  '%otra especie%', 'Cubrición con un macho de otra especie: rechazada');
SELECT lives_ok($$ SELECT pg_temp.cubrir('h_validacion', 'sem_morucha') $$,
  'Cubrición con un semental de la misma especie: aceptada');
SELECT lives_ok($$ SELECT pg_temp.cubrir('h_validacion', NULL, 370) $$,
  'Cubrición sin macho (inseminación): aceptada');

-- ── Confirmación: padre validado ─────────────────────────────────────────────
SELECT throws_like(
  format($$ SELECT registrar_confirmacion_gestacion(%L, CURRENT_DATE - 200, %L, NULL, NULL, %L) $$,
         pg_temp.fx('h_conf'), pg_temp.ciclo(pg_temp.fx('h_conf')), pg_temp.fx('h_validacion')),
  '%padre indicado no es un macho%', 'Confirmación con una hembra como padre: rechazada');
SELECT throws_like(
  format($$ SELECT registrar_confirmacion_gestacion(%L, CURRENT_DATE - 200, %L, NULL, NULL, %L) $$,
         pg_temp.fx('h_conf'), pg_temp.ciclo(pg_temp.fx('h_conf')), pg_temp.fx('verraco')),
  '%otra especie%', 'Confirmación con un padre de otra especie: rechazada');
SELECT lives_ok(
  format($$ SELECT registrar_confirmacion_gestacion(%L, CURRENT_DATE - 200, %L, NULL, NULL, %L) $$,
         pg_temp.fx('h_conf'), pg_temp.ciclo(pg_temp.fx('h_conf')), pg_temp.fx('sem_charolesa')),
  'Confirmación con un semental como padre: aceptada');

-- ── Parto: padre deducido del ciclo y raza de las crías ──────────────────────
SELECT pg_temp.cubrir('madre_misma', 'sem_morucha');
SELECT pg_temp.parir('madre_misma');
SELECT is(pg_temp.crias('madre_misma'), 'sem_morucha / Morucha',
  'Misma raza de madre y padre: las crías (viva y muerta) la heredan; padre = macho de la cubrición');

SELECT pg_temp.cubrir('madre_cruce', 'sem_charolesa');
SELECT pg_temp.parir('madre_cruce');
SELECT is(pg_temp.crias('madre_cruce'), 'sem_charolesa / Cruzada', 'Razas distintas: las crías son Cruzada');

SELECT pg_temp.cubrir('madre_sinraza', 'sem_morucha');
SELECT pg_temp.parir('madre_sinraza');
SELECT is(pg_temp.crias('madre_sinraza'), 'sem_morucha / ∅', 'Madre sin raza: las crías sin raza');

SELECT pg_temp.cubrir('madre_ia', NULL);
SELECT pg_temp.parir('madre_ia');
SELECT is(pg_temp.crias('madre_ia'), '∅ / ∅', 'Sin macho registrado (inseminación): crías sin padre ni raza');

-- Sin cubrición: el padre es el declarado en la confirmación (desde vacía).
SELECT registrar_confirmacion_gestacion(pg_temp.fx('madre_conf'), CURRENT_DATE - 200,
                                        pg_temp.ciclo(pg_temp.fx('madre_conf')), NULL, NULL, pg_temp.fx('sem_morucha'));
SELECT pg_temp.parir('madre_conf');
SELECT is(pg_temp.crias('madre_conf'), 'sem_morucha / Morucha', 'Sin cubrición: padre = el de la confirmación');

-- Recubrición: cuenta la última cubrición.
SELECT pg_temp.cubrir('madre_recub', 'sem_morucha', 380);
SELECT pg_temp.cubrir('madre_recub', 'sem_charolesa', 360);
SELECT pg_temp.parir('madre_recub');
SELECT is(pg_temp.crias('madre_recub'), 'sem_charolesa / Cruzada', 'Recubrición: padre = el macho de la última cubrición');

-- Dato antiguo incoherente (cubrición registrada antes de la validación con una hembra como macho):
-- el parto no lo copia a las crías, lo rechaza.
SELECT pg_temp.cubrir('madre_legado', 'sem_morucha');
UPDATE eventos e SET metadata_json = jsonb_set(e.metadata_json, '{macho_id}', to_jsonb(pg_temp.fx('h_validacion')::TEXT))
FROM tipo_evento t
WHERE t.id = e.tipo_evento_id AND t.codigo = 'CUBRICION' AND e.ciclo_id = pg_temp.ciclo(pg_temp.fx('madre_legado'));
SELECT throws_like($$ SELECT pg_temp.parir('madre_legado') $$,
  '%padre indicado no es un macho%', 'Parto con un macho de cubrición que no es macho: rechazado');

-- ── Firma de registrar_parto ─────────────────────────────────────────────────
SELECT is(
  (SELECT count(*) FROM pg_proc WHERE proname = 'registrar_parto'), 1::BIGINT,
  'registrar_parto tiene una sola versión (la anterior se eliminó)');
SELECT ok(
  NOT EXISTS (SELECT 1 FROM pg_proc WHERE proname = 'registrar_parto'
              AND (proargnames @> ARRAY['p_padre_id'] OR proargnames @> ARRAY['p_raza_cria_id'])),
  'registrar_parto ya no admite p_padre_id ni p_raza_cria_id');
SELECT ok(has_function_privilege('authenticated',
  'registrar_parto(UUID, DATE, UUID, INTEGER, INTEGER, INTEGER, tipo_parto_enum, TEXT)', 'EXECUTE'),
  'authenticated puede ejecutar la nueva registrar_parto');
SELECT ok(NOT has_function_privilege('anon',
  'registrar_parto(UUID, DATE, UUID, INTEGER, INTEGER, INTEGER, tipo_parto_enum, TEXT)', 'EXECUTE'),
  'anon no puede ejecutar la nueva registrar_parto');
SELECT ok(NOT has_function_privilege('authenticated', '_bloquear_macho(UUID, especie_enum, TEXT)', 'EXECUTE'),
  'authenticated no puede ejecutar la función interna _bloquear_macho');
SELECT ok(
  (SELECT bool_and(proconfig @> ARRAY['search_path=public, pg_temp']) FROM pg_proc
   WHERE proname IN ('registrar_parto', 'registrar_cubricion', 'registrar_confirmacion_gestacion', '_bloquear_macho')),
  'Las cuatro funciones conservan search_path fijo');

SELECT * FROM finish();
ROLLBACK;
