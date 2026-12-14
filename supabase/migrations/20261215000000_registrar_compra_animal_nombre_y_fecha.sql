-- =============================================================================
-- registrar_compra_animal: nombre del animal y fecha de compra frente al nacimiento
--
-- 1. Nombre (petición del usuario): el formulario de alta permite indicar el nombre del animal,
--    opcional, entre el crotal y el número de hierro. Se añade p_nombre TEXT DEFAULT NULL al
--    final de la firma; un nombre vacío o solo con espacios se guarda como NULL.
--
-- 2. Fecha de compra (decisión del usuario): si se indica fecha de nacimiento, real o estimada,
--    la fecha de compra no puede ser anterior a ella. Antes no se validaba, y una reproductora
--    comprada con una fecha errónea arrastraba el error a su ciclo inicial, que empieza en la
--    fecha de compra.
--
-- Base: 20261107000000_tipo_productivo_transiciones_y_compra.sql (versión más reciente;
-- scripts/check-rpc.sh). La firma cambia, así que se elimina la anterior en esta misma migración
-- para no crear una sobrecarga (mistakes.md: «CREATE OR REPLACE con firma distinta crea overload»).
-- =============================================================================

DROP FUNCTION IF EXISTS registrar_compra_animal(
  especie_enum, sexo_enum, UUID, DATE, TEXT, TEXT, UUID, DATE, DATE, UUID, UUID
);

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
