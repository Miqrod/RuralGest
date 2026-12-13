-- =============================================================================
-- Coherencia de fechas y de ciclo activo en registrar_cubricion,
-- registrar_confirmacion_gestacion y registrar_aborto
--
-- 1. Fecha no anterior al inicio del ciclo (las tres RPC).
--    Solo se comparaba con los eventos ya registrados en el ciclo. Una fecha anterior
--    a fecha_inicio solo puede ser un error de entrada y ahora se rechaza con un mensaje
--    claro. El formulario ya limitaba la fecha mínima al inicio del ciclo; la regla pasa
--    también al backend. Mismo criterio que registrar_parto (20261112000000).
--    Decisión del usuario: una cubrición anterior a la llegada de la hembra (compra de una
--    vaca ya cubierta o gestante) no se registra como Cubrición; se registra la
--    Confirmación de Gestación desde VACÍA, y una nueva cubrición posterior con su fecha.
--    En el Aborto evita además que el cierre del ciclo viole chk_fechas_ciclo.
--
-- 2. Ciclo activo = sin resultado (registrar_cubricion y registrar_confirmacion_gestacion).
--    Aplica la segunda línea de defensa de PRD013 (decisions.md): el SELECT del ciclo
--    filtra resultado IS NULL, como ya hacían parto, aborto y machorra. Así un ciclo de
--    parto que espera destetes no puede recibir una cubrición o una confirmación aunque
--    se llame a la RPC directamente.
--
-- Bases (scripts/check-rpc.sh; ninguna migration posterior las redefine):
--   registrar_cubricion              → 20260829000000_robustez_registrar_cubricion.sql
--   registrar_confirmacion_gestacion → 20260829000001_robustez_registrar_confirmacion.sql
--   registrar_aborto                 → 20260830220936_robustez_aborto_machorra_resultado_null.sql
-- Cambio mínimo: solo validaciones previas a cualquier escritura. Firmas idénticas
-- (CREATE OR REPLACE sustituye la única versión existente de cada función).
-- =============================================================================

CREATE OR REPLACE FUNCTION registrar_cubricion(
  p_animal_id            UUID,
  p_fecha                DATE,
  p_ciclo_id             UUID,
  p_estado_reproductivo  estado_reproductivo_enum DEFAULT 'cubierta',
  p_fecha_prevista_parto DATE    DEFAULT NULL,
  p_tipo_cubricion       TEXT    DEFAULT NULL,
  p_macho_id             UUID    DEFAULT NULL,
  p_observaciones        TEXT    DEFAULT NULL
) RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER AS $$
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

CREATE OR REPLACE FUNCTION registrar_confirmacion_gestacion(
  p_animal_id            UUID,
  p_fecha                DATE,
  p_ciclo_id             UUID,
  p_fecha_prevista_parto DATE    DEFAULT NULL,
  p_observaciones        TEXT    DEFAULT NULL,
  p_padre_id             UUID    DEFAULT NULL
) RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER AS $$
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

CREATE OR REPLACE FUNCTION registrar_aborto(
  p_animal_id     UUID,
  p_fecha         DATE,
  p_observaciones TEXT DEFAULT NULL
) RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER AS $$
DECLARE
  v_animal           RECORD;
  v_ciclo_id         UUID;
  v_tipo_evento_id   UUID;
  v_evento_id        UUID;
  v_nuevo_ciclo_num  INT;
  v_nuevo_ciclo_id   UUID := NULL;
  v_ciclo_fecha_inicio DATE;
BEGIN
  -- ── 1. Cargar y bloquear el animal ────────────────────────────────────────
  SELECT id, especie, estado_reproductivo, es_reproductora
  INTO v_animal
  FROM animal
  WHERE id = p_animal_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Animal no encontrado: %', p_animal_id;
  END IF;

  -- ── 2. Validar estado reproductivo ────────────────────────────────────────
  IF v_animal.estado_reproductivo IS NULL OR
     v_animal.estado_reproductivo NOT IN ('cubierta', 'gestante') THEN
    RAISE EXCEPTION 'Estado reproductivo inválido para aborto: %',
      COALESCE(v_animal.estado_reproductivo::text, 'NULL');
  END IF;

  -- ── 3. Validar fecha ──────────────────────────────────────────────────────
  IF p_fecha > CURRENT_DATE THEN
    RAISE EXCEPTION 'La fecha del aborto no puede ser futura: %', p_fecha;
  END IF;

  -- ── 4. Obtener y bloquear ciclo activo ───────────────────────────────────
  -- resultado IS NULL: el ciclo activo nunca tiene resultado fijado.
  --   Un ciclo con resultado='parto' y fecha_fin=NULL es el ciclo del parto anterior
  --   (abierto esperando destetes); no debe recibir un aborto.
  --   En práctica el ORDER BY numero_ciclo DESC siempre elegiría el ciclo correcto
  --   (N+1 es más reciente que N), pero el filtro resultado IS NULL hace el contrato
  --   explícito y añade una segunda línea de defensa ante futuros cambios.
  -- ORDER BY numero_ciclo DESC LIMIT 1: selecciona el más reciente si coexisten varios.
  SELECT id, fecha_inicio INTO v_ciclo_id, v_ciclo_fecha_inicio
  FROM ciclo_reproductivo
  WHERE animal_id = p_animal_id
    AND fecha_fin  IS NULL
    AND resultado  IS NULL
  ORDER BY numero_ciclo DESC
  LIMIT 1
  FOR UPDATE;

  IF v_ciclo_id IS NULL THEN
    RAISE EXCEPTION 'No existe ciclo reproductivo activo para el animal: %', p_animal_id;
  END IF;

  -- ── 5. Validar coherencia temporal ────────────────────────────────────────
  IF EXISTS (
    SELECT 1
    FROM eventos e
    JOIN tipo_evento te ON te.id = e.tipo_evento_id
    WHERE e.ciclo_id = v_ciclo_id
      AND te.codigo IN ('CUBRICION', 'CONFIRMACION_GESTACION')
      AND e.fecha > p_fecha
  ) THEN
    RAISE EXCEPTION 'La fecha del aborto (%) es anterior al último evento reproductivo del ciclo', p_fecha;
  END IF;

  -- El aborto pertenece a este ciclo: no puede ser anterior a su apertura.
  -- Solo puede tratarse de un error de entrada. Además, cerrar el ciclo con esa fecha
  -- violaría chk_fechas_ciclo (fecha_fin >= fecha_inicio) con un error genérico.
  -- Se rechaza para que el usuario corrija la fecha.
  IF p_fecha < v_ciclo_fecha_inicio THEN
    RAISE EXCEPTION 'La fecha del aborto (%) es anterior al inicio del ciclo reproductivo actual (%). Revisa la fecha.',
      p_fecha, v_ciclo_fecha_inicio;
  END IF;

  -- ── 6. Crear evento ABORTO ────────────────────────────────────────────────
  v_tipo_evento_id := _resolve_tipo_evento_id('ABORTO');

  INSERT INTO eventos (tipo_evento_id, especie, fecha, ciclo_id, metadata_json)
  VALUES (
    v_tipo_evento_id,
    v_animal.especie,
    p_fecha,
    v_ciclo_id,
    CASE WHEN p_observaciones IS NOT NULL
      THEN jsonb_build_object('observaciones', p_observaciones)
      ELSE NULL
    END
  )
  RETURNING id INTO v_evento_id;

  -- ── 7. Asociar madre al evento ────────────────────────────────────────────
  INSERT INTO evento_animales (evento_id, animal_id, rol)
  VALUES (v_evento_id, p_animal_id, 'madre');

  -- ── 8. Cerrar ciclo actual ────────────────────────────────────────────────
  -- AND resultado IS NULL: guardia de inmutabilidad. Fallo ruidoso si el ciclo
  -- ya tiene resultado — mejor una excepción explícita que una sobreescritura silenciosa.
  UPDATE ciclo_reproductivo
  SET fecha_fin = p_fecha,
      resultado = 'aborto'
  WHERE id       = v_ciclo_id
    AND resultado IS NULL;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'No se pudo cerrar el ciclo %: ya tiene resultado fijado', v_ciclo_id;
  END IF;

  -- ── 9. Consecuencias sobre la madre ──────────────────────────────────────
  IF v_animal.es_reproductora THEN
    SELECT COALESCE(MAX(numero_ciclo), 0) + 1 INTO v_nuevo_ciclo_num
    FROM ciclo_reproductivo
    WHERE animal_id = p_animal_id;

    INSERT INTO ciclo_reproductivo (animal_id, numero_ciclo, fecha_inicio)
    VALUES (p_animal_id, v_nuevo_ciclo_num, p_fecha)
    RETURNING id INTO v_nuevo_ciclo_id;

    UPDATE animal
    SET estado_reproductivo  = 'vacia',
        fecha_prevista_parto = NULL
    WHERE id = p_animal_id;
  ELSE
    -- Rama defensiva para datos históricos previos a PRD-correctivo.
    -- En operación normal, es_reproductora = true siempre al llegar aquí.
    UPDATE animal
    SET estado_reproductivo  = NULL,
        fecha_prevista_parto = NULL
    WHERE id = p_animal_id;
  END IF;

  RETURN jsonb_build_object(
    'eventoId',         v_evento_id,
    'cicloCerrado',     true,
    'nuevoCicloCreado', v_nuevo_ciclo_id IS NOT NULL
  );
END;
$$;
