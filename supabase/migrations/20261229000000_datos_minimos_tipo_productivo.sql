-- =============================================================================
-- Datos mínimos por tipo productivo y restricciones de identificación (PRD016, entrega B)
--
-- Sexo, raza y crotal pueden estar pendientes en las primeras etapas (Cría, Recría). Para que un
-- animal de vacuno pase a un tipo consolidado (Engorde, Reproductora, Semental) deben estar los
-- tres (PRD016 §5.3). Se exige en las dos puertas de entrada a esos tipos:
--   · cambiar_tipo_productivo (base 20261107000000);
--   · registrar_compra_animal  (base 20261215000001), que además normaliza el crotal.
-- El destete (Cría → Recría) no exige nada: registra un hecho, no consolida la ficha.
-- En porcino solo rige la regla de sexo existente; crotal y raza quedan pendientes de definir.
-- Los animales que ya estén en un tipo consolidado sin estos datos no se modifican: no podrán
-- pasar a otro tipo consolidado hasta completarlos.
--
-- La regla vive en una única función interna, _datos_minimos_faltantes (espejo de
-- datosMinimosFaltantes en modules/ganadero/animales/domain/rules.ts). Un solo mensaje con todo
-- lo que falta, para que el usuario lo complete de una vez.
--
-- Restricciones nuevas en animal (comprobado antes que los datos existentes las cumplen):
--   · chk_crotal_formato_vacuno: en vacuno, crotal NULL o con el formato oficial (2 letras + 12
--     dígitos). Con el valor normalizado, el UNIQUE existente impide duplicados por mayúsculas
--     o espacios. El porcino se definirá al implementar su identificación individual.
--   · chk_una_fecha_nacimiento: exactamente una fecha de nacimiento, real o estimada (sustituye
--     a chk_fecha_nacimiento, que solo exigía al menos una).
--
-- Firmas idénticas (CREATE OR REPLACE). search_path repetido: lo fijó 20261219000001 con
-- ALTER FUNCTION y CREATE OR REPLACE lo perdería.
-- =============================================================================

-- ── 1. Datos mínimos de un tipo consolidado ─────────────────────────────────
-- Devuelve lo que falta en lenguaje natural ("raza y crotal"), o NULL si no falta nada o el tipo
-- no los exige. SECURITY INVOKER: solo se llama desde RPC SECURITY DEFINER.
CREATE FUNCTION _datos_minimos_faltantes(
  p_especie especie_enum, p_tipo TEXT, p_sexo sexo_enum, p_raza_id UUID, p_crotal TEXT
) RETURNS TEXT LANGUAGE plpgsql IMMUTABLE
SET search_path = public, pg_temp
AS $$
DECLARE
  v_faltan TEXT[];
  v_n      INT;
BEGIN
  IF p_especie <> 'vacuno' OR p_tipo NOT IN ('Engorde', 'Reproductora', 'Semental') THEN
    RETURN NULL;
  END IF;

  v_faltan := array_remove(ARRAY[
    CASE WHEN p_sexo    IS NULL THEN 'sexo'   END,
    CASE WHEN p_raza_id IS NULL THEN 'raza'   END,
    CASE WHEN p_crotal  IS NULL THEN 'crotal' END
  ], NULL);
  v_n := cardinality(v_faltan);

  IF v_n = 0 THEN RETURN NULL; END IF;
  IF v_n = 1 THEN RETURN v_faltan[1]; END IF;
  RETURN array_to_string(v_faltan[1:v_n - 1], ', ') || ' y ' || v_faltan[v_n];
END;
$$;

REVOKE ALL ON FUNCTION _datos_minimos_faltantes(especie_enum, TEXT, sexo_enum, UUID, TEXT) FROM PUBLIC, anon, authenticated;

-- ── 2. Restricciones de identificación en animal ────────────────────────────
ALTER TABLE animal
  ADD CONSTRAINT chk_crotal_formato_vacuno
    CHECK (especie <> 'vacuno' OR crotal IS NULL OR crotal ~ '^[A-Z]{2}[0-9]{12}$');

ALTER TABLE animal DROP CONSTRAINT chk_fecha_nacimiento;
ALTER TABLE animal
  ADD CONSTRAINT chk_una_fecha_nacimiento
    CHECK (num_nonnulls(fecha_nacimiento, fecha_nacimiento_estimada) = 1);

-- ── 3. cambiar_tipo_productivo (base 20261107000000) ────────────────────────
CREATE OR REPLACE FUNCTION cambiar_tipo_productivo(
  p_animal_id                UUID,
  p_nuevo_tipo_productivo_id UUID
) RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_estado_vital         estado_vital_enum;
  v_especie              especie_enum;
  v_sexo                 sexo_enum;
  v_crotal               TEXT;
  v_raza_id              UUID;
  v_faltan               TEXT;   -- datos mínimos que faltan (PRD016)
  v_tipo_anterior_id     UUID;
  v_tipo_anterior_nombre TEXT;
  v_tipo_nuevo_nombre    TEXT;
  v_tipo_nuevo_especie   especie_enum;
  v_tipo_nuevo_activa    BOOLEAN;
  v_sexo_requerido       sexo_enum;
  v_era_reproductora     BOOLEAN;
  v_sera_reproductora    BOOLEAN;
  v_tipo_evento_id       UUID;
  v_evento_id            UUID;
  v_estado_repro         estado_reproductivo_enum;
  v_ciclo_abierto_id     UUID;
  v_nuevo_ciclo_num      INT;
BEGIN
  -- Bloquear fila para evitar condiciones de carrera
  SELECT estado_vital, especie, sexo, crotal, raza_id, tipo_productivo_id, es_reproductora
  INTO   v_estado_vital, v_especie, v_sexo, v_crotal, v_raza_id, v_tipo_anterior_id, v_era_reproductora
  FROM   animal WHERE id = p_animal_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Animal no encontrado: %', p_animal_id;
  END IF;

  IF v_estado_vital != 'vivo' THEN
    RAISE EXCEPTION 'No se puede cambiar el tipo productivo de un animal que no está vivo (estado_vital: "%")', v_estado_vital;
  END IF;

  -- Origen Cría: su único cambio de tipo es Cría → Recría, y lo hace el destete
  -- (registrar_destete / registrar_destete_lote / destete implícito en salida de la madre).
  -- Antes del destete la cría depende de la madre: no admite cambios manuales.
  SELECT nombre INTO v_tipo_anterior_nombre FROM tipo_productivo WHERE id = v_tipo_anterior_id;
  IF v_tipo_anterior_nombre = 'Cría' THEN
    RAISE EXCEPTION 'Una Cría solo cambia de tipo productivo mediante el destete.';
  END IF;

  IF v_tipo_anterior_id = p_nuevo_tipo_productivo_id THEN
    RAISE EXCEPTION 'El animal ya tiene el tipo productivo seleccionado';
  END IF;

  -- ── Validación del tipo destino ──────────────────────────────────────────
  -- Se valida ANTES de cualquier escritura: el RPC no inserta nada si el destino no es válido.
  SELECT nombre, especie, activa
  INTO   v_tipo_nuevo_nombre, v_tipo_nuevo_especie, v_tipo_nuevo_activa
  FROM   tipo_productivo WHERE id = p_nuevo_tipo_productivo_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Tipo productivo no encontrado: %', p_nuevo_tipo_productivo_id;
  END IF;

  IF v_tipo_nuevo_especie != v_especie THEN
    RAISE EXCEPTION 'El tipo productivo % no corresponde a la especie del animal (%)', v_tipo_nuevo_nombre, v_especie;
  END IF;

  IF NOT v_tipo_nuevo_activa THEN
    RAISE EXCEPTION 'El tipo productivo % está desactivado', v_tipo_nuevo_nombre;
  END IF;

  IF v_tipo_nuevo_nombre = 'Cría' THEN
    RAISE EXCEPTION 'El tipo Cría solo se asigna al nacer; no puede elegirse en un cambio de tipo productivo.';
  END IF;

  -- Recría es la fase de transición tras el destete (la asigna el sistema). Una vez el
  -- animal pasa a Reproductora / Semental / Engorde (Verraco / Cebo en porcino) no vuelve.
  IF v_tipo_nuevo_nombre = 'Recría' THEN
    RAISE EXCEPTION 'Recría es la fase posterior al destete; no puede elegirse en un cambio de tipo productivo.';
  END IF;

  -- Tipos ligados al sexo. NULL = el tipo no depende del sexo.
  v_sexo_requerido := CASE v_tipo_nuevo_nombre
    WHEN 'Reproductora' THEN 'hembra'::sexo_enum
    WHEN 'Semental'     THEN 'macho'::sexo_enum
    WHEN 'Verraco'      THEN 'macho'::sexo_enum
    ELSE NULL
  END;

  IF v_sexo_requerido IS NOT NULL THEN
    IF v_sexo IS NULL THEN
      RAISE EXCEPTION 'Indica el sexo del animal antes de cambiar su tipo productivo a %.', v_tipo_nuevo_nombre;
    END IF;
    IF v_sexo != v_sexo_requerido THEN
      RAISE EXCEPTION 'El tipo % solo puede asignarse a %.',
        v_tipo_nuevo_nombre,
        CASE v_sexo_requerido WHEN 'hembra' THEN 'hembras' ELSE 'machos' END;
    END IF;
  END IF;

  -- Datos mínimos de un tipo consolidado (PRD016 §5.3): en vacuno, Engorde, Reproductora y
  -- Semental exigen sexo, raza y crotal. Un solo mensaje con todo lo que falta.
  v_faltan := _datos_minimos_faltantes(v_especie, v_tipo_nuevo_nombre, v_sexo, v_raza_id, v_crotal);
  IF v_faltan IS NOT NULL THEN
    RAISE EXCEPTION 'Para cambiar el tipo productivo a % falta: %. Complétalo en «Editar datos».',
      v_tipo_nuevo_nombre, v_faltan;
  END IF;
  -- ─────────────────────────────────────────────────────────────────────────

  -- (v_tipo_anterior_nombre ya resuelto arriba, en la validación del origen)

  -- es_reproductora se deriva del sexo y del nuevo tipo productivo
  v_sera_reproductora := (v_sexo = 'hembra' AND v_tipo_nuevo_nombre = 'Reproductora');

  -- Buscar el ciclo abierto ANTES de insertar el evento para poder vincularlo.
  -- Solo aplica cuando el animal deja de ser reproductora.
  -- ORDER BY numero_ciclo DESC garantiza que se selecciona el ciclo más reciente
  -- si hubiera múltiples ciclos sin fecha_fin (p.ej. ciclos re-abiertos por backfill).
  IF v_era_reproductora AND NOT v_sera_reproductora THEN
    SELECT id INTO v_ciclo_abierto_id
    FROM   ciclo_reproductivo
    WHERE  animal_id = p_animal_id
      AND  fecha_fin IS NULL
      AND  resultado IS NULL
    ORDER BY numero_ciclo DESC
    LIMIT  1;
  END IF;

  -- Registrar el evento vinculado al ciclo activo (cuando aplica)
  v_tipo_evento_id := _resolve_tipo_evento_id('CAMBIO_TIPO_PRODUCTIVO');

  INSERT INTO eventos (tipo_evento_id, especie, fecha, ciclo_id, metadata_json)
  VALUES (
    v_tipo_evento_id, v_especie, CURRENT_DATE, v_ciclo_abierto_id,
    jsonb_build_object(
      'tipo_anterior', v_tipo_anterior_nombre,
      'tipo_nuevo',    v_tipo_nuevo_nombre
    )
  )
  RETURNING id INTO v_evento_id;

  -- rol NULL: este evento no tiene rol madre/cría, igual que registrar_salida_animal
  INSERT INTO evento_animales (evento_id, animal_id)
  VALUES (v_evento_id, p_animal_id);

  -- Aplicar el cambio de tipo productivo en el snapshot del animal
  UPDATE animal
  SET tipo_productivo_id = p_nuevo_tipo_productivo_id,
      es_reproductora    = v_sera_reproductora
  WHERE id = p_animal_id;

  -- ── Consecuencias sobre el ciclo reproductivo ──────────────────────────────

  IF v_era_reproductora AND NOT v_sera_reproductora THEN
    -- ── Reproductora → No reproductora ──────────────────────────────────────
    -- Solo permitido en vacía o cubierta. Gestante queda bloqueado.
    IF v_ciclo_abierto_id IS NOT NULL THEN
      SELECT estado_reproductivo INTO v_estado_repro
      FROM   animal WHERE id = p_animal_id;

      -- Bloqueo de seguridad a nivel DB: la UI ya lo impide, pero protegemos el invariante.
      IF v_estado_repro = 'gestante' THEN
        RAISE EXCEPTION 'No se puede cambiar el tipo productivo de un animal gestante. Registra primero el parto o el aborto.';
      END IF;

      UPDATE ciclo_reproductivo
      SET fecha_fin = CURRENT_DATE,
          resultado = 'cierre_manual'
      WHERE id = v_ciclo_abierto_id;
    END IF;

    UPDATE animal
    SET estado_reproductivo  = NULL,
        fecha_prevista_parto = NULL
    WHERE id = p_animal_id;

  ELSIF NOT v_era_reproductora AND v_sera_reproductora THEN
    -- ── No reproductora → Reproductora ──────────────────────────────────────
    -- Se crea SIEMPRE un nuevo ciclo en estado VACÍA.
    -- No importa si existen ciclos anteriores cerrados o incluso abiertos por
    -- errores de datos: el nuevo ciclo es un punto de inicio limpio.
    SELECT COALESCE(MAX(numero_ciclo), 0) + 1
    INTO   v_nuevo_ciclo_num
    FROM   ciclo_reproductivo
    WHERE  animal_id = p_animal_id;

    INSERT INTO ciclo_reproductivo (animal_id, numero_ciclo, fecha_inicio)
    VALUES (p_animal_id, v_nuevo_ciclo_num, CURRENT_DATE);

    UPDATE animal
    SET estado_reproductivo = 'vacia'
    WHERE id = p_animal_id;
  END IF;

END;
$$;

-- ── 4. registrar_compra_animal (base 20261215000001) ────────────────────────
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
) RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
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
  v_crotal               TEXT;   -- crotal normalizado
  v_faltan               TEXT;   -- datos mínimos que faltan (PRD016)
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

  -- Crotal normalizado (mayúsculas, sin espacios; vacío → NULL), igual que editar_datos_animal:
  -- así el UNIQUE y chk_crotal_formato_vacuno trabajan sobre el valor que se guardará.
  v_crotal := NULLIF(upper(regexp_replace(COALESCE(p_crotal, ''), '\s', '', 'g')), '');

  -- Datos mínimos de un tipo consolidado (PRD016 §5.3): en vacuno, entrar como Engorde,
  -- Reproductora o Semental exige sexo, raza y crotal. Recría no exige nada.
  v_faltan := _datos_minimos_faltantes(p_especie, v_tp_nombre, p_sexo, p_raza_id, v_crotal);
  IF v_faltan IS NOT NULL THEN
    RAISE EXCEPTION 'Para registrar la compra como % falta: %.', v_tp_nombre, v_faltan;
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
    v_crotal, NULLIF(btrim(p_nombre), ''), p_num_hierro, p_raza_id,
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
