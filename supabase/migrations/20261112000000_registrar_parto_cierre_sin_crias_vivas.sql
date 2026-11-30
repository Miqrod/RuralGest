-- =============================================================================
-- registrar_parto: cierre del ciclo cuando no nacen crías vivas
--
-- Problema:
--   registrar_parto fijaba resultado='parto' y dejaba siempre fecha_fin=NULL: el
--   ciclo espera a que finalice el último vínculo materno activo (destete, venta o
--   muerte de la cría). Con numero_vivos = 0 no nace ningún vínculo activo (las
--   crías nacidas muertas se crean con 'finalizado'), así que ninguna operación
--   posterior volvía a evaluar el cierre: el ciclo quedaba abierto para siempre
--   (solo lo cerraba la salida de la madre).
--
-- Regla (modelo reproductivo): el ciclo del parto permanece abierto mientras exista
-- al menos una cría viva con vínculo materno activo. Sin crías vivas la condición
-- de cierre ya se cumple en el propio parto → fecha_fin = fecha del parto.
--
-- Base: 20260928155843_fix_coherencia_numerica_parto.sql (versión más reciente;
--       historial completo revisado con scripts/check-rpc.sh registrar_parto).
-- Cambios:
--   1. Paso 12: fecha_fin = p_fecha cuando p_numero_vivos = 0.
--   2. Paso 12: restaurar la guardia de inmutabilidad del resultado
--      (AND resultado IS NULL + IF NOT FOUND) de 20260830220936 (PRD013 OBJ-05),
--      perdida en 20260906172300 al basarse en una versión anterior.
--   3. Paso 6: rechazar una fecha de parto anterior a fecha_inicio del ciclo
--      (decisión del usuario, 2026-11-12). Solo puede ser un error de entrada, y con
--      el cambio 1 violaría chk_fechas_ciclo con un error genérico. Se valida para
--      todos los partos: la incoherencia no depende del número de crías.
--   4. Backfill de los ciclos ya afectados (al final del archivo).
-- Espejo TS: shouldClosePartoCycleAtBirth en ReproductiveCycleRules.ts.
-- =============================================================================
CREATE OR REPLACE FUNCTION registrar_parto(
  p_animal_id      UUID,
  p_fecha          DATE,
  p_ciclo_id       UUID,
  p_numero_nacidos INT,
  p_numero_vivos   INT,
  p_numero_muertos INT,
  p_tipo_parto     tipo_parto_enum,
  p_padre_id       UUID    DEFAULT NULL,
  p_raza_cria_id   UUID    DEFAULT NULL,
  p_observaciones  TEXT    DEFAULT NULL
) RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER AS $$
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
BEGIN
  -- ── 1. Cargar y bloquear el animal ────────────────────────────────────────
  SELECT id, estado_vital, especie, crotal, es_reproductora, estado_reproductivo,
         ubicacion_actual_id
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
      p_animal_id, p_padre_id, p_raza_cria_id,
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
      p_animal_id, p_padre_id, p_raza_cria_id,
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

-- =============================================================================
-- Backfill: cerrar los ciclos ya afectados por el bug
--
-- Criterio estricto: ciclos con resultado='parto', aún abiertos, cuyo PARTO
-- registró numero_vivos = 0. No se usa "sin vínculos activos" como criterio para
-- no cerrar ciclos con crías vivas de vínculo NULL (historial previo a PRD010),
-- que son un caso distinto.
-- fecha_fin = fecha del evento PARTO (decisión del usuario, 2026-11-12): es el
-- momento en que la condición de cierre ya se cumplía.
--
-- ¿Por qué esta migración puede FALLAR a propósito? (decisión del usuario, 2026-11-12)
--   La restricción chk_fechas_ciclo exige fecha_fin >= fecha_inicio. Si algún parto
--   afectado tiene una fecha ANTERIOR al inicio de su propio ciclo, cerrarlo con la
--   fecha del parto es imposible. Ese dato solo puede ser un error de entrada (el ciclo
--   se abrió antes de la gestación que termina en ese parto), y desde esta misma
--   migración registrar_parto ya rechaza esa combinación para partos nuevos.
--   En lugar de dejar el ciclo abierto en silencio o inventar otra fecha de cierre,
--   la migración se detiene y lista los ciclos incoherentes. Nada se aplica a medias:
--   la migración entera se revierte.
--
-- Si ves el error "Backfill 20261112000000: partos con fecha anterior al inicio de
-- su ciclo":
--   1. Para cada animal/ciclo listado, averigua cuál de las dos fechas es la errónea:
--      la del evento PARTO (eventos.fecha) o el inicio del ciclo
--      (ciclo_reproductivo.fecha_inicio).
--   2. Corrige ese dato a mano (es una corrección de un error de entrada, no un cambio
--      de historia: el hecho registrado sigue siendo el mismo parto).
--   3. Vuelve a aplicar la migración. Ya no fallará y cerrará esos ciclos.
-- Si no hay ningún caso incoherente (lo normal), el bloque no muestra nada.
-- =============================================================================
DO $$
DECLARE
  v_incoherentes TEXT;
BEGIN
  -- 1. Detectar los partos afectados cuya fecha es anterior al inicio de su ciclo.
  --    Se identifica cada caso por crotal de la madre (lo que reconoce el usuario)
  --    además de los ids técnicos.
  SELECT string_agg(
           format('  · madre %s (animal %s), ciclo %s: parto %s < inicio del ciclo %s',
                  COALESCE(a.crotal, 'sin crotal'), a.id, c.id, e.fecha::date, c.fecha_inicio),
           E'\n' ORDER BY a.crotal, c.id)
  INTO   v_incoherentes
  FROM   ciclo_reproductivo c
  JOIN   animal a          ON a.id = c.animal_id
  JOIN   eventos e         ON e.ciclo_id = c.id
  JOIN   evento_parto ep   ON ep.evento_id = e.id
  WHERE  c.resultado     = 'parto'
    AND  c.fecha_fin     IS NULL
    AND  ep.numero_vivos = 0
    AND  e.fecha::date   < c.fecha_inicio;

  -- Todo va en el mensaje principal (no en DETAIL/HINT): la CLI de Supabase solo
  -- muestra el mensaje, y sin la lista y la instrucción el error no se entendería.
  IF v_incoherentes IS NOT NULL THEN
    RAISE EXCEPTION E'Backfill 20261112000000: partos con fecha anterior al inicio de su ciclo.\n'
      '%\n'
      'Estos ciclos de parto sin crías vivas deben cerrarse con la fecha del parto, pero esa fecha '
      'es anterior al inicio del ciclo (viola chk_fechas_ciclo). Es un error de entrada: corrige a mano '
      'la fecha errónea (eventos.fecha del PARTO o ciclo_reproductivo.fecha_inicio) y vuelve a aplicar '
      'la migración. Explicación completa en el comentario del bloque Backfill de '
      'supabase/migrations/20261112000000_registrar_parto_cierre_sin_crias_vivas.sql.',
      v_incoherentes;
  END IF;

  -- 2. Sin casos incoherentes: cerrar todos los ciclos afectados con la fecha del parto.
  UPDATE ciclo_reproductivo c
  SET    fecha_fin = e.fecha::date
  FROM   eventos e
  JOIN   evento_parto ep ON ep.evento_id = e.id
  WHERE  e.ciclo_id      = c.id
    AND  c.resultado     = 'parto'
    AND  c.fecha_fin     IS NULL
    AND  ep.numero_vivos = 0;
END;
$$;
