-- =============================================================================
-- pgTAP — editar_datos_animal: edición de los datos generales del animal e histórico
--
-- Reglas que protege (PRD016 §5 y §7.1):
--   · NULL = no tocar; '' = vaciar (nombre, hierro, crotal). Valor igual al actual: sin histórico.
--   · Una edición = una cabecera de histórico con una fila por campo cambiado; autor = usuario.
--   · Todo o nada: si un campo falla, no cambia ninguno ni queda histórico.
--   · Crotal normalizado, con formato y único; no se quita en un tipo que lo exige.
--   · Raza: desconocida → valor siempre; cambio de raza informada bloqueado con descendencia.
--   · Sexo compatible con tipo productivo, ciclos, madre, padre, cubrición y confirmación.
--   · Fecha de nacimiento: solo comprados; un único valor real o estimada; no futura ni
--     posterior a la entrada.
--   · Mismas reglas para un animal vendido; estado_identificacion recalculado en las crías.
--
-- Datos creados con las RPC reales (compra, cubrición, parto, confirmación, cambio de tipo,
-- salida); las ediciones se hacen como usuario autenticado. La transacción se deshace al final.
-- =============================================================================
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;

SELECT plan(47);

-- ── Fixtures (como administrador) ────────────────────────────────────────────
CREATE FUNCTION pg_temp.tp(p TEXT) RETURNS UUID LANGUAGE sql AS $$
  SELECT id FROM tipo_productivo WHERE nombre = p AND especie = 'vacuno'
$$;
CREATE FUNCTION pg_temp.raza(p TEXT) RETURNS UUID LANGUAGE sql AS $$
  SELECT id FROM raza WHERE nombre = p
$$;
CREATE FUNCTION pg_temp.compra(p_tipo TEXT, p_sexo sexo_enum, p_crotal TEXT, p_raza TEXT DEFAULT NULL)
RETURNS UUID LANGUAGE sql AS $$
  SELECT registrar_compra_animal(
    p_especie            := 'vacuno',
    p_sexo               := p_sexo,
    p_tipo_productivo_id := pg_temp.tp(p_tipo),
    p_fecha_compra       := CURRENT_DATE - 400,
    p_crotal             := p_crotal,
    p_raza_id            := pg_temp.raza(p_raza),
    p_fecha_nacimiento   := CURRENT_DATE - 1500)
$$;
CREATE FUNCTION pg_temp.ciclo(p_animal UUID) RETURNS UUID LANGUAGE sql AS $$
  SELECT id FROM ciclo_reproductivo WHERE animal_id = p_animal ORDER BY numero_ciclo DESC LIMIT 1
$$;

CREATE TEMP TABLE fx (clave TEXT PRIMARY KEY, id UUID);
INSERT INTO fx VALUES
  ('recria',    pg_temp.compra('Recría',       NULL,     'ES999999990001')),
  ('madre',     pg_temp.compra('Reproductora', 'hembra', 'ES999999990002', 'Morucha')),
  ('semental',  pg_temp.compra('Semental',     'macho',  'ES999999990003', 'Morucha')),
  ('macho_cub', pg_temp.compra('Engorde',      'macho',  'ES999999990004', 'Morucha')),
  ('macho_conf',pg_temp.compra('Engorde',      'macho',  'ES999999990005', 'Morucha')),
  ('repro_conf',pg_temp.compra('Reproductora', 'hembra', 'ES999999990006', 'Morucha')),
  ('ex_repro',  pg_temp.compra('Reproductora', 'hembra', 'ES999999990007', 'Morucha')),
  ('vendido',   pg_temp.compra('Engorde',      'hembra', 'ES999999990008', 'Morucha'));
CREATE FUNCTION pg_temp.fx(p TEXT) RETURNS UUID LANGUAGE sql AS $$ SELECT id FROM fx WHERE clave = p $$;
-- Simula un dato anterior a la regla de datos mínimos (PRD016 §5.3): una madre sin raza, para
-- probar que una raza desconocida se puede completar aunque tenga crías. La compra ya no lo
-- permite; se deja así como administrador.
UPDATE animal SET raza_id = NULL WHERE id = pg_temp.fx('madre');

-- madre: cubierta por el semental (que también es padre de la cría) y parida → una cría.
-- macho_cub: macho de una cubrición de ex_repro, sin descendencia.
SELECT registrar_cubricion(pg_temp.fx('madre'), CURRENT_DATE - 380, pg_temp.ciclo(pg_temp.fx('madre')),
                           'cubierta', NULL, 'natural', pg_temp.fx('semental'));
SELECT registrar_parto(pg_temp.fx('madre'), CURRENT_DATE - 100, pg_temp.ciclo(pg_temp.fx('madre')),
                       1, 1, 0, 'natural');   -- padre: el macho de la cubrición
INSERT INTO fx SELECT 'cria', id FROM animal WHERE madre_id = pg_temp.fx('madre');

SELECT registrar_cubricion(pg_temp.fx('ex_repro'), CURRENT_DATE - 380, pg_temp.ciclo(pg_temp.fx('ex_repro')),
                           'cubierta', NULL, 'natural', pg_temp.fx('macho_cub'));
-- macho_conf: padre declarado en una confirmación desde vacía.
SELECT registrar_confirmacion_gestacion(pg_temp.fx('repro_conf'), CURRENT_DATE - 50,
                                        pg_temp.ciclo(pg_temp.fx('repro_conf')), NULL, NULL, pg_temp.fx('macho_conf'));
-- ex_repro deja de ser Reproductora (cubierta → cierre del ciclo): conserva sus ciclos.
SELECT cambiar_tipo_productivo(pg_temp.fx('ex_repro'), pg_temp.tp('Engorde'));
-- semental pasa a Engorde: su sexo ya no lo fija el tipo, sino su paternidad.
SELECT cambiar_tipo_productivo(pg_temp.fx('semental'), pg_temp.tp('Engorde'));
SELECT registrar_salida_animal(pg_temp.fx('vendido'), 'venta', CURRENT_DATE - 10);
-- Raza desactivada, para comprobar que no se admite.
INSERT INTO raza (nombre, especie, activa) VALUES ('Raza de prueba inactiva', 'vacuno', false);

-- ── Ediciones como usuario autenticado ───────────────────────────────────────
INSERT INTO auth.users (id, email) VALUES ('33333333-3333-3333-3333-333333333333', 'test-edicion@example.com');
GRANT SELECT ON fx TO authenticated;
GRANT EXECUTE ON FUNCTION pg_temp.fx(TEXT), pg_temp.raza(TEXT) TO authenticated;
SELECT set_config('request.jwt.claims',
         json_build_object('role', 'authenticated', 'sub', '33333333-3333-3333-3333-333333333333')::TEXT, true),
       set_config('role', 'authenticated', true);

-- Número de modificaciones (cabeceras) de un animal.
CREATE FUNCTION pg_temp.mods(p UUID) RETURNS BIGINT LANGUAGE sql AS $$
  SELECT count(*) FROM animal_modificacion WHERE animal_id = p
$$;

-- ── General: varios campos en una operación ──────────────────────────────────
SELECT is(
  editar_datos_animal(pg_temp.fx('recria'), p_nombre := '  Lucera ', p_num_hierro := 'H-12',
                      p_motivo := 'Corrección de datos del animal'),
  NULL::estado_identificacion_enum,
  'Un animal comprado no está en el flujo de identificación: devuelve NULL');
SELECT is((SELECT nombre || ' / ' || num_hierro FROM animal WHERE id = pg_temp.fx('recria')),
  'Lucera / H-12', 'Nombre (recortado) y número de hierro guardados');
SELECT is(pg_temp.mods(pg_temp.fx('recria')), 1::BIGINT, 'Varios campos: una sola modificación');
SELECT is(
  (SELECT string_agg(c.campo || ':' || coalesce(c.valor_anterior, '∅') || '→' || c.valor_nuevo, ', ' ORDER BY c.campo)
   FROM animal_modificacion m JOIN animal_modificacion_campo c ON c.modificacion_id = m.id
   WHERE m.animal_id = pg_temp.fx('recria')),
  'nombre:∅→Lucera, num_hierro:∅→H-12',
  'Una fila de detalle por campo cambiado, con valor anterior y nuevo');
SELECT is(
  (SELECT motivo || ' / ' || created_by::TEXT FROM animal_modificacion WHERE animal_id = pg_temp.fx('recria')),
  'Corrección de datos del animal / 33333333-3333-3333-3333-333333333333',
  'La cabecera guarda el motivo y el usuario autenticado');

-- ── NULL no toca; '' vacía; mismo valor no genera histórico ──────────────────
SELECT lives_ok(format($$ SELECT editar_datos_animal(%L, p_num_hierro := '') $$, pg_temp.fx('recria')),
  'Vaciar el número de hierro con cadena vacía');
SELECT is((SELECT coalesce(nombre, '∅') || ' / ' || coalesce(num_hierro, '∅') FROM animal WHERE id = pg_temp.fx('recria')),
  'Lucera / ∅', 'NULL no toca el nombre; '''' vacía el hierro');
SELECT lives_ok(format($$ SELECT editar_datos_animal(%L, p_nombre := 'Lucera') $$, pg_temp.fx('recria')),
  'Editar con el mismo valor se acepta');
SELECT is(pg_temp.mods(pg_temp.fx('recria')), 2::BIGINT,
  'Un valor igual al actual no genera modificación (solo cuenta la del vaciado)');
SELECT is(
  -- Se localiza por su contenido: dentro de la transacción del test, now() es el mismo en todas.
  (SELECT m.motivo FROM animal_modificacion m JOIN animal_modificacion_campo c ON c.modificacion_id = m.id
   WHERE m.animal_id = pg_temp.fx('recria') AND c.campo = 'num_hierro' AND c.valor_nuevo IS NULL),
  NULL, 'Motivo opcional: sin motivo se guarda NULL');

-- ── Atomicidad ───────────────────────────────────────────────────────────────
SELECT throws_ok(
  format($$ SELECT editar_datos_animal(%L, p_nombre := 'Otro', p_crotal := 'ES12') $$, pg_temp.fx('recria')),
  '22023', NULL, 'Un campo inválido rechaza la edición con código de formato');
SELECT is((SELECT nombre FROM animal WHERE id = pg_temp.fx('recria')), 'Lucera',
  'Atomicidad: el nombre no cambia si otro campo falla');
SELECT is(pg_temp.mods(pg_temp.fx('recria')), 2::BIGINT, 'Atomicidad: el rechazo no deja histórico');

-- ── Crotal ───────────────────────────────────────────────────────────────────
SELECT lives_ok(format($$ SELECT editar_datos_animal(%L, p_crotal := ' es 9999 9999 0101 ') $$, pg_temp.fx('recria')),
  'Crotal con minúsculas y espacios aceptado');
SELECT is((SELECT crotal FROM animal WHERE id = pg_temp.fx('recria')), 'ES999999990101',
  'Crotal normalizado (mayúsculas, sin espacios)');
SELECT throws_ok(
  format($$ SELECT editar_datos_animal(%L, p_crotal := 'es 999999990003') $$, pg_temp.fx('recria')),
  '23505', NULL, 'Crotal de otro animal (con otra capitalización y espacios): rechazado como duplicado');
SELECT lives_ok(format($$ SELECT editar_datos_animal(%L, p_crotal := '') $$, pg_temp.fx('recria')),
  'Quitar el crotal en Recría: permitido');
SELECT is((SELECT crotal FROM animal WHERE id = pg_temp.fx('recria')), NULL, 'Crotal vaciado');
SELECT throws_like(
  format($$ SELECT editar_datos_animal(%L, p_crotal := '') $$, pg_temp.fx('macho_cub')),
  '%obligatorio para el tipo productivo Engorde%', 'Quitar el crotal en Engorde: rechazado');

-- ── Raza ─────────────────────────────────────────────────────────────────────
SELECT lives_ok(
  format($$ SELECT editar_datos_animal(%L, p_raza_id := %L) $$, pg_temp.fx('madre'), pg_temp.raza('Morucha')),
  'Raza desconocida → valor en una madre con crías: permitido');
SELECT throws_like(
  format($$ SELECT editar_datos_animal(%L, p_raza_id := %L) $$, pg_temp.fx('madre'), pg_temp.raza('Charolesa')),
  '%raza no se puede cambiar%descendiente%', 'Cambiar una raza informada en una madre con crías: rechazado');
SELECT throws_like(
  format($$ SELECT editar_datos_animal(%L, p_raza_id := %L) $$, pg_temp.fx('semental'), pg_temp.raza('Charolesa')),
  '%raza no se puede cambiar%descendiente%', 'Cambiar una raza informada en un padre: rechazado');
SELECT lives_ok(
  format($$ SELECT editar_datos_animal(%L, p_raza_id := %L) $$, pg_temp.fx('macho_cub'), pg_temp.raza('Charolesa')),
  'Cambiar una raza informada sin descendencia: permitido');
SELECT throws_ok(
  format($$ SELECT editar_datos_animal(%L, p_raza_id := %L) $$, pg_temp.fx('recria'), pg_temp.raza('Ibérico')),
  '22023', NULL, 'Raza de otra especie: rechazada');
SELECT throws_ok(
  format($$ SELECT editar_datos_animal(%L, p_raza_id := %L) $$, pg_temp.fx('recria'), pg_temp.raza('Raza de prueba inactiva')),
  '22023', NULL, 'Raza desactivada: rechazada');

-- ── Sexo ─────────────────────────────────────────────────────────────────────
SELECT lives_ok(format($$ SELECT editar_datos_animal(%L, p_sexo := 'hembra') $$, pg_temp.fx('recria')),
  'Sexo desconocido → valor sin dependencias: permitido');
SELECT lives_ok(format($$ SELECT editar_datos_animal(%L, p_sexo := 'macho') $$, pg_temp.fx('recria')),
  'Cambio de sexo sin dependencias: permitido');
SELECT throws_like(format($$ SELECT editar_datos_animal(%L, p_sexo := 'macho') $$, pg_temp.fx('repro_conf')),
  '%tipo productivo es Reproductora%', 'A macho siendo Reproductora: rechazado');
SELECT throws_like(format($$ SELECT editar_datos_animal(%L, p_sexo := 'macho') $$, pg_temp.fx('ex_repro')),
  '%ciclos reproductivos%', 'A macho con ciclos reproductivos (ya no Reproductora): rechazado');
SELECT throws_like(format($$ SELECT editar_datos_animal(%L, p_sexo := 'hembra') $$, pg_temp.fx('semental')),
  '%es padre de 1 animal%', 'A hembra siendo padre de una cría: rechazado');
SELECT throws_like(format($$ SELECT editar_datos_animal(%L, p_sexo := 'hembra') $$, pg_temp.fx('macho_cub')),
  '%macho en 1 cubrición%', 'A hembra figurando como macho de una cubrición: rechazado');
SELECT throws_like(format($$ SELECT editar_datos_animal(%L, p_sexo := 'hembra') $$, pg_temp.fx('macho_conf')),
  '%padre en 1 confirmación%', 'A hembra figurando como padre de una confirmación: rechazado');

-- ── Identificación de la cría ────────────────────────────────────────────────
SELECT is(
  editar_datos_animal(pg_temp.fx('cria'), p_crotal := 'ES999999990009'),
  'pendiente'::estado_identificacion_enum, 'Cría con crotal pero sin sexo: identificación pendiente');
SELECT is(
  editar_datos_animal(pg_temp.fx('cria'), p_sexo := 'hembra'),
  'completa'::estado_identificacion_enum, 'Cría con crotal y sexo: identificación completa');
SELECT is((SELECT estado_identificacion FROM animal WHERE id = pg_temp.fx('cria')),
  'completa'::estado_identificacion_enum, 'estado_identificacion guardado en el animal');

-- ── Fecha de nacimiento ──────────────────────────────────────────────────────
SELECT throws_like(
  format($$ SELECT editar_datos_animal(%L, p_fecha_nacimiento := CURRENT_DATE - 200, p_fecha_nacimiento_es_estimada := false) $$,
         pg_temp.fx('cria')),
  '%nacido en la explotación%', 'Fecha de nacimiento de una cría nacida en la explotación: rechazada');
SELECT lives_ok(
  format($$ SELECT editar_datos_animal(%L, p_fecha_nacimiento := CURRENT_DATE - 1500, p_fecha_nacimiento_es_estimada := true) $$,
         pg_temp.fx('recria')),
  'Fecha real → estimada (mismo valor): permitido');
SELECT is(
  (SELECT coalesce(fecha_nacimiento::TEXT, '∅') || ' / ' || fecha_nacimiento_estimada::TEXT FROM animal WHERE id = pg_temp.fx('recria')),
  '∅ / ' || (CURRENT_DATE - 1500)::TEXT, 'La fecha queda solo en la columna estimada');
SELECT is(
  (SELECT count(*) FROM animal_modificacion m JOIN animal_modificacion_campo c ON c.modificacion_id = m.id
   WHERE m.animal_id = pg_temp.fx('recria') AND c.campo LIKE 'fecha_nacimiento%'),
  2::BIGINT, 'Cambio de tipo de fecha: dos filas de detalle (una por columna)');
SELECT lives_ok(
  format($$ SELECT editar_datos_animal(%L, p_fecha_nacimiento := CURRENT_DATE - 1490, p_fecha_nacimiento_es_estimada := false) $$,
         pg_temp.fx('recria')),
  'Estimada → real con otra fecha: permitido');
SELECT is(
  (SELECT fecha_nacimiento::TEXT || ' / ' || coalesce(fecha_nacimiento_estimada::TEXT, '∅') FROM animal WHERE id = pg_temp.fx('recria')),
  (CURRENT_DATE - 1490)::TEXT || ' / ∅', 'La fecha queda solo en la columna real');
SELECT throws_ok(
  format($$ SELECT editar_datos_animal(%L, p_fecha_nacimiento := CURRENT_DATE + 1, p_fecha_nacimiento_es_estimada := false) $$,
         pg_temp.fx('recria')),
  '22023', NULL, 'Fecha de nacimiento futura: rechazada');
SELECT throws_like(
  format($$ SELECT editar_datos_animal(%L, p_fecha_nacimiento := CURRENT_DATE - 300, p_fecha_nacimiento_es_estimada := false) $$,
         pg_temp.fx('recria')),
  '%posterior a la fecha de entrada%', 'Fecha de nacimiento posterior a la entrada: rechazada');
SELECT throws_ok(
  format($$ SELECT editar_datos_animal(%L, p_fecha_nacimiento := CURRENT_DATE - 1500) $$, pg_temp.fx('recria')),
  '22023', NULL, 'Fecha sin indicar si es real o estimada: rechazada');

-- ── Animal vendido: mismas reglas ────────────────────────────────────────────
SELECT lives_ok(format($$ SELECT editar_datos_animal(%L, p_nombre := 'Vendida') $$, pg_temp.fx('vendido')),
  'Un animal vendido se puede editar');
SELECT is(pg_temp.mods(pg_temp.fx('vendido')), 1::BIGINT, 'La edición del animal vendido queda en el histórico');

-- ── Permisos ─────────────────────────────────────────────────────────────────
SELECT throws_ok(
  format($$ INSERT INTO animal_modificacion (animal_id) VALUES (%L) $$, pg_temp.fx('recria')),
  '42501', NULL, 'authenticated no puede escribir directamente en el histórico');

SELECT * FROM finish();
ROLLBACK;
