-- =============================================================================
-- Coherencia de fechas en registrar_compra_animal y registrar_reubicacion_animales
--
-- 1. Compra: la fecha de compra no puede ser futura.
--    Problema: el RPC la aceptaba (solo la impedía el formulario). Con una fecha futura, el ciclo 1
--    de una reproductora empezaría en el futuro y cualquier evento de hoy se rechazaría por ser
--    anterior al inicio del ciclo. Regla también en backend (CLAUDE.md §10).
--
-- 2. Reubicación: la fecha no puede ser anterior a la existencia del animal en la explotación.
--    Problema: solo se comparaba con el último CAMBIO_UBICACION del animal. Un animal comprado sin
--    ubicación no tiene ninguno, así que se aceptaba cualquier fecha pasada (antes de comprarlo o de
--    nacer). Ahora tampoco puede ser anterior a su fecha de nacimiento (real o estimada) ni a su
--    fecha de entrada. No se exige que sea posterior a todos sus eventos: a diferencia de la salida,
--    una reubicación puede registrarse con fecha anterior a otros hechos ya registrados.
--
-- Decisión del usuario: mismo criterio que la salida (20261213000001).
-- Bases (scripts/check-rpc.sh): registrar_compra_animal → 20261215000000_registrar_compra_animal_nombre_y_fecha.sql;
--                               registrar_reubicacion_animales → 20260906170427_rpc_registrar_reubicacion_animales.sql.
-- Cambio mínimo: solo validaciones previas a cualquier escritura. Firmas idénticas.
-- =============================================================================

CREATE OR REPLACE FUNCTION registrar_compra_animal(
  p_especie                   especie_enum,
  p_sexo                      sexo_enum,
  p_tipo_productivo_id        UUID,
  p_fecha_compra              DATE,
  p_crotal                    TEXT    DEFAULT NULL,
  p_num_hierro                TEXT    DEFAULT NULL,
  p_raza_id                   UUID    DEFAULT NULL,
  p_fecha_nacimiento          DATE    DEFAULT NULL,
  p_fecha_nacimiento_estimada DATE    DEFAULT NULL,
  p_lote_id                   UUID    DEFAULT NULL,
  p_ubicacion_id              UUID    DEFAULT NULL,  -- instalación de destino inicial (opcional)
  p_nombre                    TEXT    DEFAULT NULL   -- nombre del animal (opcional)
) RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER AS $$
DECLARE
  v_tipo_evento_id       UUID;
  v_tipo_cambio_ubic_id  UUID;
  v_motivo_id            UUID;
  v_evento_id            UUID;
  v_cambio_ubic_id       UUID;
  v_animal_id            UUID;
  v_tp_nombre            TEXT;
  v_tp_especie           especie_enum;
  v_tp_activa            BOOLEAN;
  v_sexo_requerido       sexo_enum;
  v_es_reproductora      BOOLEAN;
  v_destino              RECORD;
BEGIN
  -- La compra es un hecho ya ocurrido: no puede tener fecha futura. Si la tuviera, el ciclo 1
  -- de una reproductora empezaría en el futuro y cualquier evento de hoy quedaría "anterior al
  -- inicio del ciclo". El formulario ya lo impedía; la regla pasa también al backend.
  IF p_fecha_compra > CURRENT_DATE THEN
    RAISE EXCEPTION 'La fecha de compra no puede ser futura: %', p_fecha_compra;
  END IF;

  -- Coherencia temporal: el animal no puede comprarse antes de haber nacido. Se compara con
  -- la fecha de nacimiento indicada, real o estimada (chk_fecha_nacimiento exige al menos
  -- una). Se comprueba antes de cualquier escritura; se permite el mismo día.
  IF p_fecha_nacimiento IS NOT NULL AND p_fecha_compra < p_fecha_nacimiento THEN
    RAISE EXCEPTION 'La fecha de compra (%) es anterior a la fecha de nacimiento del animal (%). Revisa las fechas.',
      p_fecha_compra, p_fecha_nacimiento;
  END IF;

  IF p_fecha_nacimiento_estimada IS NOT NULL AND p_fecha_compra < p_fecha_nacimiento_estimada THEN
    RAISE EXCEPTION 'La fecha de compra (%) es anterior a la fecha de nacimiento estimada del animal (%). Revisa las fechas.',
      p_fecha_compra, p_fecha_nacimiento_estimada;
  END IF;

  -- 1. Validar instalación antes de cualquier escritura (fail fast)
  IF p_ubicacion_id IS NOT NULL THEN
    SELECT activo, admite_animales
    INTO   v_destino
    FROM   instalacion
    WHERE  id = p_ubicacion_id;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Instalación no encontrada: %', p_ubicacion_id;
    END IF;
    IF NOT v_destino.activo THEN
      RAISE EXCEPTION 'La instalación destino está inactiva';
    END IF;
    IF NOT v_destino.admite_animales THEN
      RAISE EXCEPTION 'La instalación destino no admite animales';
    END IF;
  END IF;

  v_tipo_evento_id := _resolve_tipo_evento_id('ENTRADA');
  v_motivo_id      := _resolve_motivo_id('compra');

  -- ── Validación del tipo productivo de entrada (antes de cualquier escritura) ──
  -- Mismas reglas y mensajes que cambiar_tipo_productivo (migration 20261104000000),
  -- salvo que Recría SÍ es válida aquí: es el tipo con el que entra un animal comprado.
  SELECT nombre, especie, activa
  INTO   v_tp_nombre, v_tp_especie, v_tp_activa
  FROM   tipo_productivo WHERE id = p_tipo_productivo_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Tipo productivo no encontrado: %', p_tipo_productivo_id;
  END IF;

  IF v_tp_especie != p_especie THEN
    RAISE EXCEPTION 'El tipo productivo % no corresponde a la especie del animal (%)', v_tp_nombre, p_especie;
  END IF;

  IF NOT v_tp_activa THEN
    RAISE EXCEPTION 'El tipo productivo % está desactivado', v_tp_nombre;
  END IF;

  -- Una Cría comprada no tendría madre ni vínculo en la explotación: nunca podría
  -- destetarse y, como Cría no admite cambios manuales, quedaría como Cría para siempre.
  IF v_tp_nombre = 'Cría' THEN
    RAISE EXCEPTION 'El tipo Cría solo se asigna al nacer; un animal comprado no puede entrar como Cría.';
  END IF;

  -- Tipos ligados al sexo. Verraco = equivalente porcino de Semental.
  v_sexo_requerido := CASE v_tp_nombre
    WHEN 'Reproductora' THEN 'hembra'::sexo_enum
    WHEN 'Semental'     THEN 'macho'::sexo_enum
    WHEN 'Verraco'      THEN 'macho'::sexo_enum
    ELSE NULL
  END;

  IF v_sexo_requerido IS NOT NULL THEN
    IF p_sexo IS NULL THEN
      RAISE EXCEPTION 'Indica el sexo del animal antes de asignarle el tipo productivo %.', v_tp_nombre;
    END IF;
    IF p_sexo != v_sexo_requerido THEN
      RAISE EXCEPTION 'El tipo % solo puede asignarse a %.',
        v_tp_nombre,
        CASE v_sexo_requerido WHEN 'hembra' THEN 'hembras' ELSE 'machos' END;
    END IF;
  END IF;
  -- ─────────────────────────────────────────────────────────────────────────

  -- es_reproductora: solo hembras con tipo_productivo 'Reproductora'
  v_es_reproductora := (p_sexo = 'hembra' AND v_tp_nombre = 'Reproductora');

  -- 2. Evento ENTRADA: fuente de verdad del sistema
  INSERT INTO eventos (tipo_evento_id, motivo_id, especie, fecha)
  VALUES (v_tipo_evento_id, v_motivo_id, p_especie, p_fecha_compra)
  RETURNING id INTO v_evento_id;

  -- 3. Animal: la fecha de compra es también la fecha de entrada
  INSERT INTO animal (
    especie, sexo, tipo_productivo_id,
    crotal, nombre, num_hierro, raza_id,
    fecha_nacimiento, fecha_nacimiento_estimada,
    lote_id,
    origen, fecha_entrada,
    ubicacion_actual_id,
    evento_creacion_id, evento_origen_id,
    es_reproductora,
    estado_vital, estado_sanitario, estado_reproductivo
  ) VALUES (
    p_especie, p_sexo, p_tipo_productivo_id,
    p_crotal, NULLIF(btrim(p_nombre), ''), p_num_hierro, p_raza_id,
    p_fecha_nacimiento, p_fecha_nacimiento_estimada,
    p_lote_id,
    'compra', p_fecha_compra,
    p_ubicacion_id,
    v_evento_id, v_evento_id,
    v_es_reproductora,
    'vivo', 'sano',
    CASE WHEN v_es_reproductora THEN 'vacia'::estado_reproductivo_enum ELSE NULL END
  ) RETURNING id INTO v_animal_id;

  -- 4. Asociación N:M evento ENTRADA ↔ animal
  INSERT INTO evento_animales (evento_id, animal_id)
  VALUES (v_evento_id, v_animal_id);

  -- 5. Ciclo reproductivo inicial (solo reproductoras)
  IF v_es_reproductora THEN
    INSERT INTO ciclo_reproductivo (animal_id, numero_ciclo, fecha_inicio)
    VALUES (v_animal_id, 1, p_fecha_compra);
  END IF;

  -- 6. CAMBIO_UBICACION inicial si se informó instalación
  IF p_ubicacion_id IS NOT NULL THEN
    v_tipo_cambio_ubic_id := _resolve_tipo_evento_id('CAMBIO_UBICACION');

    INSERT INTO eventos (
      tipo_evento_id, especie, fecha,
      ubicacion_origen_id, ubicacion_destino_id,
      metadata_json
    )
    VALUES (
      v_tipo_cambio_ubic_id, p_especie, p_fecha_compra,
      NULL,            -- origen NULL: el animal llega nuevo a la explotación
      p_ubicacion_id,
      '{"contexto": "compra"}'
    )
    RETURNING id INTO v_cambio_ubic_id;

    INSERT INTO evento_animales (evento_id, animal_id, rol)
    VALUES (v_cambio_ubic_id, v_animal_id, 'self');
  END IF;

  RETURN v_animal_id;
END;
$$;

CREATE OR REPLACE FUNCTION registrar_reubicacion_animales(
  p_animal_ids            UUID[],
  p_ubicacion_destino_id  UUID,
  p_fecha                 DATE
) RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
  v_destino          RECORD;
  v_animal           RECORD;
  v_tipo_evento_id   UUID;
  v_ultimo_fecha     DATE;
  v_evento_id        UUID;
  v_procesados       INT := 0;
BEGIN
  -- 1. Lista no vacía
  IF array_length(p_animal_ids, 1) IS NULL THEN
    RAISE EXCEPTION 'La lista de animales no puede estar vacía';
  END IF;

  -- 1b. Sin IDs duplicados (= ANY deduplica en el loop y daría falso "no encontrado")
  IF array_length(p_animal_ids, 1) !=
     (SELECT COUNT(DISTINCT x) FROM unnest(p_animal_ids) x) THEN
    RAISE EXCEPTION 'La lista contiene IDs de animales duplicados';
  END IF;

  -- 2. Destino: existe, activo y admite animales
  SELECT activo, admite_animales
  INTO   v_destino
  FROM   instalacion
  WHERE  id = p_ubicacion_destino_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Instalación destino no encontrada: %', p_ubicacion_destino_id;
  END IF;

  IF NOT v_destino.activo THEN
    RAISE EXCEPTION 'La instalación destino está inactiva';
  END IF;

  IF NOT v_destino.admite_animales THEN
    RAISE EXCEPTION 'La instalación destino no admite animales';
  END IF;

  -- 3. Fecha no futura
  IF p_fecha > CURRENT_DATE THEN
    RAISE EXCEPTION 'La fecha de reubicación no puede ser futura: %', p_fecha;
  END IF;

  v_tipo_evento_id := _resolve_tipo_evento_id('CAMBIO_UBICACION');

  -- 4. Bloquear y procesar en orden determinista (evita deadlocks en operaciones concurrentes)
  FOR v_animal IN
    SELECT a.id, a.estado_vital, a.especie, a.ubicacion_actual_id,
           a.fecha_nacimiento, a.fecha_nacimiento_estimada, a.fecha_entrada
    FROM   animal a
    WHERE  a.id = ANY(p_animal_ids)
    ORDER  BY a.id
    FOR UPDATE
  LOOP
    v_procesados := v_procesados + 1;

    -- Animal vivo
    IF v_animal.estado_vital != 'vivo' THEN
      RAISE EXCEPTION 'El animal % no está vivo (estado: %)', v_animal.id, v_animal.estado_vital;
    END IF;

    -- Destino distinto del origen (NULL → UUID es siempre válido; UUID = UUID no)
    -- El animal no puede reubicarse antes de constar en la explotación: ni antes de su
    -- nacimiento (real o estimado) ni antes de su entrada. Cubre sobre todo a los animales sin
    -- ningún cambio de ubicación previo (p.ej. comprados sin ubicación), para los que la
    -- comprobación del último cambio de ubicación de más abajo no limita nada.
    IF v_animal.fecha_nacimiento IS NOT NULL AND p_fecha < v_animal.fecha_nacimiento THEN
      RAISE EXCEPTION 'La fecha de reubicación (%) es anterior a la fecha de nacimiento del animal % (%)',
        p_fecha, v_animal.id, v_animal.fecha_nacimiento;
    END IF;
    IF v_animal.fecha_nacimiento_estimada IS NOT NULL AND p_fecha < v_animal.fecha_nacimiento_estimada THEN
      RAISE EXCEPTION 'La fecha de reubicación (%) es anterior a la fecha de nacimiento estimada del animal % (%)',
        p_fecha, v_animal.id, v_animal.fecha_nacimiento_estimada;
    END IF;
    IF v_animal.fecha_entrada IS NOT NULL AND p_fecha < v_animal.fecha_entrada THEN
      RAISE EXCEPTION 'La fecha de reubicación (%) es anterior a la fecha de entrada del animal % (%)',
        p_fecha, v_animal.id, v_animal.fecha_entrada;
    END IF;

    IF v_animal.ubicacion_actual_id IS NOT NULL
       AND v_animal.ubicacion_actual_id = p_ubicacion_destino_id THEN
      RAISE EXCEPTION 'El animal % ya se encuentra en la instalación destino', v_animal.id;
    END IF;

    -- Fecha ≥ último CAMBIO_UBICACION del animal (ORDER BY fecha DESC, created_at DESC)
    SELECT e.fecha INTO v_ultimo_fecha
    FROM   eventos e
    JOIN   evento_animales ea ON ea.evento_id = e.id
    JOIN   tipo_evento te     ON te.id = e.tipo_evento_id
    WHERE  ea.animal_id = v_animal.id
      AND  te.codigo    = 'CAMBIO_UBICACION'
    ORDER  BY e.fecha DESC, e.created_at DESC
    LIMIT  1;

    IF FOUND AND p_fecha < v_ultimo_fecha THEN
      RAISE EXCEPTION
        'La fecha % es anterior al último cambio de ubicación del animal % (%)',
        p_fecha, v_animal.id, v_ultimo_fecha;
    END IF;

    -- Evento CAMBIO_UBICACION individual por animal
    INSERT INTO eventos (tipo_evento_id, especie, fecha, ubicacion_origen_id, ubicacion_destino_id)
    VALUES (v_tipo_evento_id, v_animal.especie, p_fecha,
            v_animal.ubicacion_actual_id, p_ubicacion_destino_id)
    RETURNING id INTO v_evento_id;

    INSERT INTO evento_animales (evento_id, animal_id, rol)
    VALUES (v_evento_id, v_animal.id, 'self');

    -- Actualizar proyección
    UPDATE animal
    SET    ubicacion_actual_id = p_ubicacion_destino_id
    WHERE  id = v_animal.id;

  END LOOP;

  -- Detectar IDs inexistentes (no aparecen en el loop → v_procesados < longitud array)
  IF v_procesados != array_length(p_animal_ids, 1) THEN
    RAISE EXCEPTION 'Uno o más animales de la lista no existen';
  END IF;

  RETURN jsonb_build_object(
    'ok',                   true,
    'procesados',           v_procesados,
    'ubicacion_destino_id', p_ubicacion_destino_id,
    'fecha',                p_fecha
  );
END;
$$;
