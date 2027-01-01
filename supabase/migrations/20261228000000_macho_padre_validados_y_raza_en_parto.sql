-- =============================================================================
-- Dependencias reproductivas: macho y padre validados y bloqueados (PRD016, entrega C)
--
-- Hasta ahora registrar_cubricion (macho_id), registrar_confirmacion_gestacion (padre_id) y
-- registrar_parto (p_padre_id) guardaban el macho o padre sin comprobar nada: por la API se podía
-- registrar una hembra, un animal de otra especie o un id inexistente. Y como no lo bloqueaban,
-- no se coordinaban con la edición de su sexo (editar_datos_animal, 20261227000001).
--
-- 1. _bloquear_macho: función interna única. Si se indica macho, lo bloquea con FOR SHARE y
--    comprueba que existe, que es de la misma especie y que es macho. Solo impide lo imposible:
--    no exige que esté vivo ni que sea Semental (eso lo filtra el selector de la aplicación;
--    otros casos, por la vía administrativa — decisión del usuario).
--
-- 2. registrar_cubricion y registrar_confirmacion_gestacion: llaman a la validación tras
--    bloquear la hembra y su ciclo. Misma firma (CREATE OR REPLACE).
--
-- 3. registrar_parto: nueva firma, sin p_padre_id ni p_raza_cria_id.
--    · El padre se deduce en la RPC de los eventos del ciclo (antes lo hacía la aplicación con
--      getPadreIdFromCiclo): no se puede indicar un padre distinto del registrado.
--    · La raza de las crías se calcula en la RPC con madre y padre bloqueados (antes la calculaba
--      la aplicación con calcularRazaCria, fuera de la transacción). "Cruzada" se busca en la
--      especie de la madre (la aplicación no filtraba por especie).
--    Al cambiar la firma: DROP de la anterior y CREATE de la nueva, con search_path y permisos.
--    La migración es una única transacción: nadie ve la función ausente entre ambos pasos.
--
-- Orden de bloqueo: hembra (FOR UPDATE) → ciclo (FOR UPDATE) → macho (FOR SHARE). La edición
-- bloquea solo su animal. registrar_reubicacion_animales bloquea varios animales en orden de id:
-- si coincidiera en el mismo instante con un parto de esa madre y ese padre, PostgreSQL detecta
-- la espera cruzada y cancela una de las dos operaciones con un error (basta con repetirla; no
-- se corrompe ningún dato). Caso muy improbable: se acepta (decisión del usuario).
--
-- Bases (scripts/check-rpc.sh):
--   registrar_cubricion, registrar_confirmacion_gestacion → 20261212000000
--   registrar_parto                                       → 20261112000000
-- Cambio mínimo sobre cada una: solo lo indicado arriba. search_path repetido (lo fijó
-- 20261219000001 con ALTER FUNCTION y CREATE OR REPLACE lo perdería).
-- =============================================================================

-- ── 1. Validación y bloqueo del macho o padre ───────────────────────────────
-- p_papel completa los mensajes ("macho de la cubrición", "padre").
-- Devuelve la raza del macho (la usa registrar_parto); NULL si no se indica macho.
-- SECURITY INVOKER: solo se llama desde RPC SECURITY DEFINER y no la ejecuta authenticated.
CREATE FUNCTION _bloquear_macho(p_macho_id UUID, p_especie especie_enum, p_papel TEXT)
RETURNS UUID LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
DECLARE
  v_especie especie_enum;
  v_sexo    sexo_enum;
  v_raza_id UUID;
BEGIN
  IF p_macho_id IS NULL THEN
    RETURN NULL;   -- sin macho registrado (p. ej. inseminación): nada que validar
  END IF;

  SELECT especie, sexo, raza_id INTO v_especie, v_sexo, v_raza_id
  FROM animal WHERE id = p_macho_id
  FOR SHARE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'El % indicado no existe.', p_papel;
  END IF;
  IF v_especie <> p_especie THEN
    RAISE EXCEPTION 'El % indicado es de otra especie (%).', p_papel, v_especie;
  END IF;
  IF v_sexo IS DISTINCT FROM 'macho' THEN
    RAISE EXCEPTION 'El % indicado no es un macho (sexo: %).', p_papel, COALESCE(v_sexo::TEXT, 'sin determinar');
  END IF;

  RETURN v_raza_id;
END;
$$;

REVOKE ALL ON FUNCTION _bloquear_macho(UUID, especie_enum, TEXT) FROM PUBLIC, anon, authenticated;

-- ── 2. registrar_cubricion (base 20261212000000) ────────────────────────────
CREATE OR REPLACE FUNCTION registrar_cubricion(
  p_animal_id            UUID,
  p_fecha                DATE,
  p_ciclo_id             UUID,
  p_estado_reproductivo  estado_reproductivo_enum DEFAULT 'cubierta',
  p_fecha_prevista_parto DATE    DEFAULT NULL,
  p_tipo_cubricion       TEXT    DEFAULT NULL,
  p_macho_id             UUID    DEFAULT NULL,
  p_observaciones        TEXT    DEFAULT NULL
) RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_animal          RECORD;
  v_tipo_evento_id  UUID;
  v_evento_id       UUID;
  v_ciclo_animal_id UUID;
  v_ciclo_fecha_inicio DATE;
BEGIN
  -- ── 1. Cargar y bloquear el animal ────────────────────────────────────────
  SELECT id, estado_vital, especie, crotal, estado_reproductivo
  INTO v_animal
  FROM animal
  WHERE id = p_animal_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Animal no encontrado: %', p_animal_id;
  END IF;

  -- ── 2. Validar estado vital ───────────────────────────────────────────────
  IF v_animal.estado_vital != 'vivo' THEN
    RAISE EXCEPTION 'El animal% no puede recibir eventos: estado_vital es "%"',
      CASE WHEN v_animal.crotal IS NOT NULL THEN ' (crotal: ' || v_animal.crotal || ')' ELSE '' END,
      v_animal.estado_vital;
  END IF;

  -- ── 3. Revalidar estado reproductivo ─────────────────────────────────────
  -- La cubrición solo es válida desde vacía o cubierta (re-cubrición permitida).
  -- Este check protege contra el caso TOCTOU: el estado podría haber cambiado
  -- entre la lectura del Use Case y la ejecución del RPC.
  IF v_animal.estado_reproductivo IS NULL OR
     v_animal.estado_reproductivo NOT IN ('vacia', 'cubierta') THEN
    RAISE EXCEPTION 'Estado reproductivo inválido para cubrición: %. Solo se permite desde vacia o cubierta.',
      COALESCE(v_animal.estado_reproductivo::text, 'NULL');
  END IF;

  -- ── 4. Validar fecha ──────────────────────────────────────────────────────
  IF p_fecha > CURRENT_DATE THEN
    RAISE EXCEPTION 'La fecha de la cubrición no puede ser futura: %', p_fecha;
  END IF;

  -- ── 5. Validar que el ciclo pertenece al animal y está abierto ────────────
  -- resultado IS NULL (PRD013, segunda línea de defensa): un ciclo con resultado
  -- 'parto' y fecha_fin NULL espera destetes y no admite nuevos eventos reproductivos.
  -- Alinea la definición de ciclo activo con getCicloAbierto (TS) y con parto/aborto/machorra.
  SELECT animal_id, fecha_inicio INTO v_ciclo_animal_id, v_ciclo_fecha_inicio
  FROM ciclo_reproductivo
  WHERE id = p_ciclo_id
    AND fecha_fin IS NULL
    AND resultado IS NULL
  FOR UPDATE;

  IF v_ciclo_animal_id IS NULL THEN
    RAISE EXCEPTION 'El ciclo % no existe, no está abierto, o ya tiene resultado fijado', p_ciclo_id;
  END IF;

  IF v_ciclo_animal_id != p_animal_id THEN
    RAISE EXCEPTION 'El ciclo % no pertenece al animal %', p_ciclo_id, p_animal_id;
  END IF;

  -- ── 6. Validar coherencia temporal ────────────────────────────────────────
  -- La cubrición no puede ser anterior a ningún evento ya registrado en el ciclo.
  IF EXISTS (
    SELECT 1
    FROM eventos
    WHERE ciclo_id = p_ciclo_id
      AND fecha > p_fecha
  ) THEN
    RAISE EXCEPTION 'La fecha de la cubrición (%) es anterior al último evento del ciclo', p_fecha;
  END IF;

  -- El evento pertenece a este ciclo: no puede ser anterior a su apertura.
  -- Solo puede tratarse de un error de entrada (p.ej. una cubrición anterior a la
  -- compra de la hembra, que no se registra: ese caso se cubre con la Confirmación
  -- de Gestación desde VACÍA). Se rechaza para que el usuario corrija la fecha.
  IF p_fecha < v_ciclo_fecha_inicio THEN
    RAISE EXCEPTION 'La fecha de la cubrición (%) es anterior al inicio del ciclo reproductivo actual (%). Revisa la fecha.',
      p_fecha, v_ciclo_fecha_inicio;
  END IF;

  -- ── 6b. Macho (PRD016, entrega C) ─────────────────────────────────────────
  -- Si se indica, debe existir, ser de la misma especie y ser macho. Se bloquea (FOR SHARE)
  -- después de la hembra y el ciclo, para coordinarse con la edición de su sexo.
  PERFORM _bloquear_macho(p_macho_id, v_animal.especie, 'macho de la cubrición');

  -- ── 7. Crear evento CUBRICION ─────────────────────────────────────────────
  v_tipo_evento_id := _resolve_tipo_evento_id('CUBRICION');

  INSERT INTO eventos (tipo_evento_id, especie, fecha, ciclo_id, metadata_json)
  VALUES (
    v_tipo_evento_id,
    v_animal.especie,
    p_fecha,
    p_ciclo_id,
    jsonb_build_object(
      'tipo_cubricion', p_tipo_cubricion,
      'macho_id',       p_macho_id,
      'observaciones',  p_observaciones
    )
  )
  RETURNING id INTO v_evento_id;

  INSERT INTO evento_animales (evento_id, animal_id, rol)
  VALUES (v_evento_id, p_animal_id, 'madre');

  -- ── 8. Proyectar estado del animal ────────────────────────────────────────
  -- p_estado_reproductivo es siempre 'cubierta' desde el Use Case;
  -- se acepta como parámetro para mantener compatibilidad hacia atrás.
  UPDATE animal
  SET estado_reproductivo  = p_estado_reproductivo,
      fecha_prevista_parto = p_fecha_prevista_parto
  WHERE id = p_animal_id;

  RETURN v_evento_id;
END;
$$;

-- ── 3. registrar_confirmacion_gestacion (base 20261212000000) ───────────────
CREATE OR REPLACE FUNCTION registrar_confirmacion_gestacion(
  p_animal_id            UUID,
  p_fecha                DATE,
  p_ciclo_id             UUID,
  p_fecha_prevista_parto DATE    DEFAULT NULL,
  p_observaciones        TEXT    DEFAULT NULL,
  p_padre_id             UUID    DEFAULT NULL
) RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_animal          RECORD;
  v_tipo_evento_id  UUID;
  v_evento_id       UUID;
  v_ciclo_animal_id UUID;
  v_ciclo_fecha_inicio DATE;
  v_metadata        JSONB;
BEGIN
  -- ── 1. Cargar y bloquear el animal ────────────────────────────────────────
  SELECT id, estado_vital, especie, crotal, estado_reproductivo
  INTO v_animal
  FROM animal
  WHERE id = p_animal_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Animal no encontrado: %', p_animal_id;
  END IF;

  -- ── 2. Validar estado vital ───────────────────────────────────────────────
  IF v_animal.estado_vital != 'vivo' THEN
    RAISE EXCEPTION 'El animal% no puede recibir eventos: estado_vital es "%"',
      CASE WHEN v_animal.crotal IS NOT NULL THEN ' (crotal: ' || v_animal.crotal || ')' ELSE '' END,
      v_animal.estado_vital;
  END IF;

  -- ── 3. Revalidar estado reproductivo ─────────────────────────────────────
  -- Cubierta: caso habitual (cubrición previa registrada).
  -- Vacia: confirmación directa sin cubrición previa (PRD008).
  -- Gestante: ya confirmada — rechazar para evitar doble confirmación.
  IF v_animal.estado_reproductivo IS NULL OR
     v_animal.estado_reproductivo NOT IN ('cubierta', 'vacia') THEN
    RAISE EXCEPTION 'Estado reproductivo inválido para confirmación de gestación: %. Solo se permite desde cubierta o vacia.',
      COALESCE(v_animal.estado_reproductivo::text, 'NULL');
  END IF;

  -- ── 4. Validar fecha ──────────────────────────────────────────────────────
  IF p_fecha > CURRENT_DATE THEN
    RAISE EXCEPTION 'La fecha de la confirmación no puede ser futura: %', p_fecha;
  END IF;

  -- ── 5. Validar que el ciclo pertenece al animal y está abierto ────────────
  -- resultado IS NULL (PRD013, segunda línea de defensa): un ciclo con resultado
  -- 'parto' y fecha_fin NULL espera destetes y no admite nuevos eventos reproductivos.
  -- Alinea la definición de ciclo activo con getCicloAbierto (TS) y con parto/aborto/machorra.
  SELECT animal_id, fecha_inicio INTO v_ciclo_animal_id, v_ciclo_fecha_inicio
  FROM ciclo_reproductivo
  WHERE id = p_ciclo_id
    AND fecha_fin IS NULL
    AND resultado IS NULL
  FOR UPDATE;

  IF v_ciclo_animal_id IS NULL THEN
    RAISE EXCEPTION 'El ciclo % no existe, no está abierto, o ya tiene resultado fijado', p_ciclo_id;
  END IF;

  IF v_ciclo_animal_id != p_animal_id THEN
    RAISE EXCEPTION 'El ciclo % no pertenece al animal %', p_ciclo_id, p_animal_id;
  END IF;

  -- ── 6. Validar coherencia temporal ────────────────────────────────────────
  -- La confirmación no puede ser anterior a ningún evento ya registrado en el ciclo.
  IF EXISTS (
    SELECT 1
    FROM eventos
    WHERE ciclo_id = p_ciclo_id
      AND fecha > p_fecha
  ) THEN
    RAISE EXCEPTION 'La fecha de la confirmación (%) es anterior al último evento del ciclo', p_fecha;
  END IF;

  -- El evento pertenece a este ciclo: no puede ser anterior a su apertura.
  -- Solo puede tratarse de un error de entrada. Una hembra comprada ya gestante se
  -- confirma con fecha igual o posterior a la compra (inicio de su ciclo).
  -- Se rechaza para que el usuario corrija la fecha.
  IF p_fecha < v_ciclo_fecha_inicio THEN
    RAISE EXCEPTION 'La fecha de la confirmación (%) es anterior al inicio del ciclo reproductivo actual (%). Revisa la fecha.',
      p_fecha, v_ciclo_fecha_inicio;
  END IF;

  -- ── 6b. Padre (PRD016, entrega C) ─────────────────────────────────────────
  -- Si se indica, debe existir, ser de la misma especie y ser macho (bloqueado FOR SHARE).
  PERFORM _bloquear_macho(p_padre_id, v_animal.especie, 'padre');

  -- ── 7. Construir metadata_json ────────────────────────────────────────────
  -- Eliminar claves con valor null para mantener el JSON limpio.
  v_metadata := jsonb_build_object(
    'observaciones', p_observaciones,
    'padre_id',      p_padre_id
  );
  v_metadata := v_metadata - ARRAY(
    SELECT key FROM jsonb_each(v_metadata) WHERE value = 'null'::jsonb
  );
  IF v_metadata = '{}'::jsonb THEN v_metadata := NULL; END IF;

  -- ── 8. Crear evento CONFIRMACION_GESTACION ────────────────────────────────
  v_tipo_evento_id := _resolve_tipo_evento_id('CONFIRMACION_GESTACION');

  INSERT INTO eventos (tipo_evento_id, especie, fecha, ciclo_id, metadata_json)
  VALUES (v_tipo_evento_id, v_animal.especie, p_fecha, p_ciclo_id, v_metadata)
  RETURNING id INTO v_evento_id;

  INSERT INTO evento_animales (evento_id, animal_id, rol)
  VALUES (v_evento_id, p_animal_id, 'madre');

  -- ── 9. Proyectar estado del animal ────────────────────────────────────────
  -- estado_reproductivo → siempre 'gestante'.
  -- fecha_prevista_parto: se actualiza solo si viene informada; si no, conserva la anterior
  -- (calculada por una cubrición previa).
  UPDATE animal
  SET estado_reproductivo  = 'gestante',
      fecha_prevista_parto = COALESCE(p_fecha_prevista_parto, fecha_prevista_parto)
  WHERE id = p_animal_id;

  RETURN v_evento_id;
END;
$$;

-- ── 4. registrar_parto (base 20261112000000), nueva firma ───────────────────
DROP FUNCTION registrar_parto(UUID, DATE, UUID, INTEGER, INTEGER, INTEGER, tipo_parto_enum, UUID, UUID, TEXT);

CREATE FUNCTION registrar_parto(
  p_animal_id      UUID,
  p_fecha          DATE,
  p_ciclo_id       UUID,
  p_numero_nacidos INT,
  p_numero_vivos   INT,
  p_numero_muertos INT,
  p_tipo_parto     tipo_parto_enum,
  p_observaciones  TEXT    DEFAULT NULL
) RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_animal               RECORD;
  v_ciclo_animal_id      UUID;
  v_ciclo_fecha_inicio   DATE;
  v_tipo_evento_id       UUID;
  v_tipo_cambio_ubic_id  UUID;
  v_evento_id            UUID;
  v_cambio_ubic_id       UUID;
  v_tp_id_cria           UUID;
  v_cria_id              UUID;
  v_crias_ids            UUID[] := '{}';
  v_nuevo_ciclo_num      INT;
  v_padre_id             UUID;   -- deducido de los eventos del ciclo (antes lo pasaba la app)
  v_padre_raza_id        UUID;
  v_raza_cria_id         UUID;   -- calculada aquí (antes la pasaba la app)
BEGIN
  -- ── 1. Cargar y bloquear el animal ────────────────────────────────────────
  SELECT id, estado_vital, especie, crotal, es_reproductora, estado_reproductivo,
         ubicacion_actual_id, raza_id
  INTO v_animal
  FROM animal
  WHERE id = p_animal_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Animal no encontrado: %', p_animal_id;
  END IF;

  -- ── 2. Validar estado vital ───────────────────────────────────────────────
  IF v_animal.estado_vital != 'vivo' THEN
    RAISE EXCEPTION 'El animal% no puede recibir eventos: estado_vital es "%"',
      CASE WHEN v_animal.crotal IS NOT NULL THEN ' (crotal: ' || v_animal.crotal || ')' ELSE '' END,
      v_animal.estado_vital;
  END IF;

  -- ── 3. Revalidar estado reproductivo ─────────────────────────────────────
  IF v_animal.estado_reproductivo IS NULL OR
     v_animal.estado_reproductivo NOT IN ('cubierta', 'gestante') THEN
    RAISE EXCEPTION 'Estado reproductivo inválido para parto: %. Solo se permite desde cubierta o gestante.',
      COALESCE(v_animal.estado_reproductivo::text, 'NULL');
  END IF;

  -- ── 4. Validar fecha ──────────────────────────────────────────────────────
  IF p_fecha > CURRENT_DATE THEN
    RAISE EXCEPTION 'La fecha del parto no puede ser futura: %', p_fecha;
  END IF;

  -- ── 5. Validar que el ciclo pertenece al animal y está activo ────────────
  -- resultado IS NULL: un ciclo con resultado='parto' y fecha_fin=NULL está
  -- esperando destetes — no es válido para registrar un nuevo parto.
  SELECT animal_id, fecha_inicio INTO v_ciclo_animal_id, v_ciclo_fecha_inicio
  FROM ciclo_reproductivo
  WHERE id         = p_ciclo_id
    AND fecha_fin  IS NULL
    AND resultado  IS NULL
  FOR UPDATE;

  IF v_ciclo_animal_id IS NULL THEN
    RAISE EXCEPTION 'El ciclo % no existe, no está abierto, o ya tiene resultado fijado', p_ciclo_id;
  END IF;

  IF v_ciclo_animal_id != p_animal_id THEN
    RAISE EXCEPTION 'El ciclo % no pertenece al animal %', p_ciclo_id, p_animal_id;
  END IF;

  -- ── 6. Validar coherencia temporal ────────────────────────────────────────
  IF EXISTS (
    SELECT 1
    FROM eventos
    WHERE ciclo_id = p_ciclo_id
      AND fecha > p_fecha
  ) THEN
    RAISE EXCEPTION 'La fecha del parto (%) es anterior al último evento del ciclo', p_fecha;
  END IF;

  -- El parto pertenece a este ciclo: no puede ser anterior a su apertura.
  -- Solo puede tratarse de un error de entrada; se rechaza para que el usuario
  -- corrija la fecha (y porque cerrar el ciclo con esa fecha violaría chk_fechas_ciclo).
  IF p_fecha < v_ciclo_fecha_inicio THEN
    RAISE EXCEPTION 'La fecha del parto (%) es anterior al inicio del ciclo reproductivo actual (%). Revisa la fecha del parto.',
      p_fecha, v_ciclo_fecha_inicio;
  END IF;

  -- ── 7. Coherencia numérica: nacidos = vivos + muertos ────────────────────
  -- Defensivo: la UI garantiza esto, pero protege llamadas directas al RPC.
  IF p_numero_vivos + p_numero_muertos != p_numero_nacidos THEN
    RAISE EXCEPTION 'Incoherencia en parto: nacidos (%) ≠ vivos (%) + muertos (%)',
      p_numero_nacidos, p_numero_vivos, p_numero_muertos;
  END IF;

  -- ── 7b. Padre de las crías (PRD016, entrega C) ────────────────────────────
  -- Se deduce de lo registrado en el ciclo, con la prioridad de decisions.md › "Inferencia del
  -- padre en el parto": el macho de la última cubrición y, si no hay, el padre declarado en la
  -- última confirmación de gestación. Antes lo deducía la aplicación (getPadreIdFromCiclo);
  -- ahora no se puede indicar un padre distinto del registrado.
  SELECT (e.metadata_json->>'macho_id')::UUID INTO v_padre_id
  FROM eventos e JOIN tipo_evento t ON t.id = e.tipo_evento_id
  WHERE e.ciclo_id = p_ciclo_id AND t.codigo = 'CUBRICION'
  ORDER BY e.fecha DESC, e.created_at DESC
  LIMIT 1;

  IF v_padre_id IS NULL THEN
    SELECT (e.metadata_json->>'padre_id')::UUID INTO v_padre_id
    FROM eventos e JOIN tipo_evento t ON t.id = e.tipo_evento_id
    WHERE e.ciclo_id = p_ciclo_id AND t.codigo = 'CONFIRMACION_GESTACION'
    ORDER BY e.fecha DESC, e.created_at DESC
    LIMIT 1;
  END IF;

  -- Validado y bloqueado (FOR SHARE) después de la madre y el ciclo; devuelve su raza.
  v_padre_raza_id := _bloquear_macho(v_padre_id, v_animal.especie, 'padre');

  -- ── 7c. Raza de las crías ─────────────────────────────────────────────────
  -- Se calcula aquí, con la madre y el padre bloqueados, para que una corrección simultánea
  -- de sus razas no deje a las crías con una raza ya superada. Misma regla que tenía la
  -- aplicación (calcularRazaCria): misma raza de ambos → esa raza; distinta → Cruzada (de la
  -- especie de la madre; si la especie no la tiene, NULL); falta alguna → NULL.
  -- La raza de la cría queda como copia: no se recalcula si después cambia la de un progenitor.
  IF v_animal.raza_id IS NOT NULL AND v_padre_raza_id IS NOT NULL THEN
    IF v_animal.raza_id = v_padre_raza_id THEN
      v_raza_cria_id := v_animal.raza_id;
    ELSE
      SELECT id INTO v_raza_cria_id FROM raza WHERE nombre = 'Cruzada' AND especie = v_animal.especie;
    END IF;
  END IF;

  -- ── 8. Tipo productivo inicial para crías vivas ───────────────────────────
  SELECT id INTO v_tp_id_cria
  FROM tipo_productivo
  WHERE nombre = 'Cría' AND especie = v_animal.especie
  LIMIT 1;

  v_tipo_evento_id      := _resolve_tipo_evento_id('PARTO');
  v_tipo_cambio_ubic_id := _resolve_tipo_evento_id('CAMBIO_UBICACION');

  -- ── 9. Crear evento PARTO ─────────────────────────────────────────────────
  INSERT INTO eventos (tipo_evento_id, especie, fecha, ciclo_id, metadata_json)
  VALUES (
    v_tipo_evento_id, v_animal.especie, p_fecha, p_ciclo_id,
    jsonb_build_object(
      'tipo_parto',     p_tipo_parto,
      'numero_nacidos', p_numero_nacidos,
      'numero_vivos',   p_numero_vivos,
      'numero_muertos', p_numero_muertos,
      'observaciones',  p_observaciones
    )
  )
  RETURNING id INTO v_evento_id;

  INSERT INTO evento_parto (evento_id, numero_nacidos, numero_vivos, numero_muertos, tipo_parto, observaciones)
  VALUES (v_evento_id, p_numero_nacidos, p_numero_vivos, p_numero_muertos, p_tipo_parto, p_observaciones);

  INSERT INTO evento_animales (evento_id, animal_id, rol)
  VALUES (v_evento_id, p_animal_id, 'madre');

  -- ── 10. Crear crías vivas ─────────────────────────────────────────────────
  FOR v_cria_id IN
    SELECT gen_random_uuid() FROM generate_series(1, p_numero_vivos)
  LOOP
    INSERT INTO animal (
      id, especie, origen,
      madre_id, padre_id, raza_id,
      tipo_productivo_id, parto_evento_id, evento_creacion_id,
      fecha_nacimiento,
      estado_vital, estado_identificacion, estado_vinculo_materno
    )
    VALUES (
      v_cria_id, v_animal.especie, 'interno',
      p_animal_id, v_padre_id, v_raza_cria_id,
      v_tp_id_cria, v_evento_id, v_evento_id,
      p_fecha,
      'vivo', 'pendiente', 'activo'
    );

    INSERT INTO evento_animales (evento_id, animal_id, rol)
    VALUES (v_evento_id, v_cria_id, 'cria');

    -- CAMBIO_UBICACION inicial: NULL → ubicacion_madre (o NULL → NULL)
    -- Se genera siempre, incluso cuando la madre no tiene ubicación asignada.
    INSERT INTO eventos (
      tipo_evento_id, especie, fecha,
      ubicacion_origen_id, ubicacion_destino_id,
      metadata_json
    )
    VALUES (
      v_tipo_cambio_ubic_id, v_animal.especie, p_fecha,
      NULL,                         -- origen siempre NULL: la cría acaba de nacer
      v_animal.ubicacion_actual_id, -- destino = ubicación de la madre (puede ser NULL)
      '{"contexto": "parto"}'
    )
    RETURNING id INTO v_cambio_ubic_id;

    INSERT INTO evento_animales (evento_id, animal_id, rol)
    VALUES (v_cambio_ubic_id, v_cria_id, 'self');

    UPDATE animal
    SET ubicacion_actual_id = v_animal.ubicacion_actual_id
    WHERE id = v_cria_id;

    v_crias_ids := array_append(v_crias_ids, v_cria_id);
  END LOOP;

  -- ── 11. Crear crías nacidas muertas ───────────────────────────────────────
  -- Sin CAMBIO_UBICACION: las crías muertas no adquieren ubicación operativa.
  FOR v_cria_id IN
    SELECT gen_random_uuid() FROM generate_series(1, p_numero_muertos)
  LOOP
    INSERT INTO animal (
      id, especie, origen,
      madre_id, padre_id, raza_id,
      tipo_productivo_id, parto_evento_id, evento_creacion_id,
      fecha_nacimiento,
      estado_vital, estado_vinculo_materno
    )
    VALUES (
      v_cria_id, v_animal.especie, 'interno',
      p_animal_id, v_padre_id, v_raza_cria_id,
      NULL, v_evento_id, v_evento_id,
      p_fecha,
      'muerto', 'finalizado'
    );

    INSERT INTO evento_animales (evento_id, animal_id, rol)
    VALUES (v_evento_id, v_cria_id, 'cria');
  END LOOP;

  -- ── 12. Fijar resultado del ciclo: 'parto' ────────────────────────────────
  -- Con crías vivas, fecha_fin se deja NULL: el ciclo sigue abierto hasta que
  -- finalice el último vínculo materno activo (destete, venta o muerte de la cría).
  -- Sin crías vivas no nace ningún vínculo activo que pueda cerrarlo después:
  -- el ciclo se cierra ya, con la fecha del parto.
  -- AND resultado IS NULL: guardia de inmutabilidad (PRD013 OBJ-05). El ciclo está
  -- bloqueado FOR UPDATE desde el paso 5; la guardia hace explícito el invariante
  -- "el resultado solo pasa de NULL a un valor" sin depender del bloqueo.
  UPDATE ciclo_reproductivo
  SET resultado = 'parto',
      fecha_fin = CASE WHEN p_numero_vivos = 0 THEN p_fecha ELSE NULL END
  WHERE id        = p_ciclo_id
    AND resultado IS NULL;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'No se pudo fijar resultado en el ciclo %: ya tiene resultado fijado', p_ciclo_id;
  END IF;

  -- ── 13. Consecuencias sobre la madre ─────────────────────────────────────
  IF v_animal.es_reproductora THEN
    SELECT COALESCE(MAX(numero_ciclo), 0) + 1
    INTO v_nuevo_ciclo_num
    FROM ciclo_reproductivo
    WHERE animal_id = p_animal_id;

    INSERT INTO ciclo_reproductivo (animal_id, numero_ciclo, fecha_inicio)
    VALUES (p_animal_id, v_nuevo_ciclo_num, p_fecha);

    UPDATE animal
    SET estado_reproductivo  = 'vacia',
        fecha_prevista_parto = NULL
    WHERE id = p_animal_id;
  ELSE
    UPDATE animal
    SET estado_reproductivo  = NULL,
        fecha_prevista_parto = NULL
    WHERE id = p_animal_id;
  END IF;

  RETURN jsonb_build_object(
    'eventoId', v_evento_id,
    'criasIds',  v_crias_ids
  );
END;
$$;

REVOKE ALL ON FUNCTION registrar_parto(UUID, DATE, UUID, INTEGER, INTEGER, INTEGER, tipo_parto_enum, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION registrar_parto(UUID, DATE, UUID, INTEGER, INTEGER, INTEGER, tipo_parto_enum, TEXT) TO authenticated;
