-- =============================================================================
-- registrar_salida_animal: coherencia temporal de la fecha de salida
--
-- Problema:
--   La RPC no validaba la fecha de salida (el formulario solo impedía fechas futuras).
--   Una venta o muerte podía registrarse con una fecha anterior al nacimiento o a la entrada
--   del animal, o anterior a hechos ya registrados (p.ej. una cubrición observada después de
--   esa supuesta salida). Además, como la salida cierra los ciclos abiertos con su fecha, una
--   fecha anterior al inicio del ciclo hacía fallar la operación con el error genérico de
--   chk_fechas_ciclo, y los DESTETE implícitos podían quedar antes del nacimiento de la cría.
--
-- Regla (decisión del usuario): la salida es el último hecho de la vida del animal en la
-- explotación. Su fecha no puede ser futura ni anterior a:
--   · la fecha de nacimiento (real, no la estimada);
--   · la fecha de entrada;
--   · el último evento vinculado al animal (cualquier tipo y rol);
--   · el inicio de un ciclo reproductivo abierto del animal.
-- Se permite el mismo día. Cada caso tiene su propio mensaje.
--
-- Base: 20261213000000_renombrar_claves_destete_implicito.sql (versión más reciente;
-- scripts/check-rpc.sh). Único cambio: las validaciones, antes de cualquier escritura.
-- Firma idéntica. Espejo TS (solo para limitar el selector de fecha): fechaMinimaSalida
-- en modules/ganadero/animales/domain/rules.ts.
-- =============================================================================

CREATE OR REPLACE FUNCTION registrar_salida_animal(
  p_animal_id UUID,
  p_motivo    TEXT,   -- 'venta' | 'muerte'
  p_fecha     DATE
) RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER AS $$
DECLARE
  v_estado_actual       estado_vital_enum;
  v_especie             especie_enum;
  v_crotal              TEXT;
  v_madre_id            UUID;
  v_parto_evento_id     UUID;
  v_vinculo             vinculo_materno_enum;
  v_ubicacion_actual_id UUID;
  v_tipo_evento_id      UUID;
  v_tipo_cambio_ubic_id UUID;
  v_motivo_id           UUID;
  v_evento_id           UUID;
  v_cambio_ubic_id      UUID;
  v_nuevo_estado        estado_vital_enum;
  v_ciclo_id            UUID;
  v_active_bonds        INT;
  v_destete_tipo_id     UUID;
  v_destete_evento_id   UUID;
  v_tp_recria_id        UUID;
  v_cria                RECORD;
  -- Referencias de fecha para la coherencia temporal de la salida
  v_fecha_nacimiento    DATE;
  v_fecha_entrada       DATE;
  v_ultimo_evento       DATE;
  v_ultimo_evento_cod   TEXT;
  v_inicio_ciclo        DATE;
BEGIN
  -- Anti-concurrencia: bloquear la fila antes de cualquier escritura
  SELECT estado_vital, especie, crotal, madre_id, parto_evento_id,
         estado_vinculo_materno, ubicacion_actual_id
  INTO   v_estado_actual, v_especie, v_crotal, v_madre_id, v_parto_evento_id,
         v_vinculo, v_ubicacion_actual_id
  FROM   animal WHERE id = p_animal_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Animal no encontrado: %', p_animal_id;
  END IF;

  IF v_estado_actual != 'vivo' THEN
    RAISE EXCEPTION 'El animal% no puede salir: estado_vital actual es "%"',
      CASE WHEN v_crotal IS NOT NULL THEN ' (crotal: ' || v_crotal || ')' ELSE '' END,
      v_estado_actual;
  END IF;

  IF p_motivo = 'venta' THEN
    v_nuevo_estado := 'vendido';
  ELSIF p_motivo = 'muerte' THEN
    v_nuevo_estado := 'muerto';
  ELSE
    RAISE EXCEPTION 'Motivo de salida no reconocido: "%"', p_motivo;
  END IF;

  -- Coherencia temporal: la salida es el último hecho de la vida del animal en la
  -- explotación. Su fecha no puede ser futura ni anterior a ningún hecho ya registrado del
  -- animal. Se comprueba antes de cualquier escritura y cada caso tiene su mensaje, para que
  -- el usuario sepa qué fecha contradice. Se permite el mismo día.
  IF p_fecha > CURRENT_DATE THEN
    RAISE EXCEPTION 'La fecha de salida no puede ser futura: %', p_fecha;
  END IF;

  SELECT fecha_nacimiento, fecha_entrada
  INTO   v_fecha_nacimiento, v_fecha_entrada
  FROM   animal WHERE id = p_animal_id;

  IF v_fecha_nacimiento IS NOT NULL AND p_fecha < v_fecha_nacimiento THEN
    RAISE EXCEPTION 'La fecha de salida (%) es anterior a la fecha de nacimiento del animal (%). Revisa la fecha.',
      p_fecha, v_fecha_nacimiento;
  END IF;

  IF v_fecha_entrada IS NOT NULL AND p_fecha < v_fecha_entrada THEN
    RAISE EXCEPTION 'La fecha de salida (%) es anterior a la fecha de entrada del animal (%). Revisa la fecha.',
      p_fecha, v_fecha_entrada;
  END IF;

  -- Último evento vinculado al animal, sea cual sea su rol (madre, cría, self, sin rol)
  SELECT e.fecha::date, te.codigo
  INTO   v_ultimo_evento, v_ultimo_evento_cod
  FROM   evento_animales ea
  JOIN   eventos e      ON e.id  = ea.evento_id
  JOIN   tipo_evento te ON te.id = e.tipo_evento_id
  WHERE  ea.animal_id = p_animal_id
  ORDER  BY e.fecha DESC
  LIMIT  1;

  IF v_ultimo_evento IS NOT NULL AND p_fecha < v_ultimo_evento THEN
    RAISE EXCEPTION 'La fecha de salida (%) es anterior al último hecho registrado del animal (% del %). Revisa la fecha.',
      p_fecha, v_ultimo_evento_cod, v_ultimo_evento;
  END IF;

  -- La salida cierra los ciclos abiertos con su fecha: chk_fechas_ciclo exige
  -- fecha_fin >= fecha_inicio, así que se rechaza antes con un mensaje claro.
  SELECT MAX(fecha_inicio) INTO v_inicio_ciclo
  FROM   ciclo_reproductivo
  WHERE  animal_id = p_animal_id
    AND  fecha_fin IS NULL;

  IF v_inicio_ciclo IS NOT NULL AND p_fecha < v_inicio_ciclo THEN
    RAISE EXCEPTION 'La fecha de salida (%) es anterior al inicio del ciclo reproductivo abierto del animal (%). Revisa la fecha.',
      p_fecha, v_inicio_ciclo;
  END IF;

  v_tipo_evento_id := _resolve_tipo_evento_id('SALIDA');
  v_motivo_id      := _resolve_motivo_id(p_motivo);

  -- 1. Evento SALIDA: fuente de verdad del sistema
  INSERT INTO eventos (tipo_evento_id, motivo_id, especie, fecha)
  VALUES (v_tipo_evento_id, v_motivo_id, v_especie, p_fecha)
  RETURNING id INTO v_evento_id;

  -- 2. Asociación N:M evento ↔ animal
  INSERT INTO evento_animales (evento_id, animal_id)
  VALUES (v_evento_id, p_animal_id);

  -- 3. Actualizar snapshot del animal que sale
  UPDATE animal
  SET estado_vital         = v_nuevo_estado,
      estado_reproductivo  = NULL,
      fecha_prevista_parto = NULL,
      fecha_salida         = p_fecha,
      ubicacion_actual_id  = NULL   -- el animal abandona el sistema de seguimiento físico
  WHERE id = p_animal_id;

  -- 3b. CAMBIO_UBICACION final: solo si el animal tenía ubicación asignada.
  --     destino=NULL refleja que el animal abandona el sistema.
  IF v_ubicacion_actual_id IS NOT NULL THEN
    v_tipo_cambio_ubic_id := _resolve_tipo_evento_id('CAMBIO_UBICACION');

    INSERT INTO eventos (
      tipo_evento_id, especie, fecha,
      ubicacion_origen_id, ubicacion_destino_id,
      metadata_json
    )
    VALUES (
      v_tipo_cambio_ubic_id, v_especie, p_fecha,
      v_ubicacion_actual_id,                    -- origen: instalación que tenía
      NULL,                                      -- destino NULL: abandona el sistema
      jsonb_build_object('contexto', p_motivo)  -- 'venta' o 'muerte'
    )
    RETURNING id INTO v_cambio_ubic_id;

    INSERT INTO evento_animales (evento_id, animal_id, rol)
    VALUES (v_cambio_ubic_id, p_animal_id, 'self');
  END IF;

  -- 4. Si el animal era una CRÍA con vínculo activo:
  --    - Finalizar el vínculo
  --    - Registrar DESTETE implícito con cierre_por_salida_cria en el historial de la madre
  --    - Evaluar cierre del ciclo de la madre (última cría activa)
  IF v_vinculo = 'activo' AND v_madre_id IS NOT NULL AND v_parto_evento_id IS NOT NULL THEN

    UPDATE animal
    SET estado_vinculo_materno = 'finalizado'
    WHERE id = p_animal_id;

    SELECT ciclo_id INTO v_ciclo_id
    FROM   eventos WHERE id = v_parto_evento_id;

    v_destete_tipo_id := _resolve_tipo_evento_id('DESTETE');

    INSERT INTO eventos (tipo_evento_id, especie, fecha, ciclo_id, metadata_json)
    VALUES (
      v_destete_tipo_id, v_especie, p_fecha, v_ciclo_id,
      jsonb_build_object('cierre_por_salida_cria', p_motivo)
    )
    RETURNING id INTO v_destete_evento_id;

    -- La cría aparece en el evento para que la madre vea su crotal/sexo en el log
    INSERT INTO evento_animales (evento_id, animal_id, rol)
    VALUES (v_destete_evento_id, p_animal_id, 'cria');

    INSERT INTO evento_animales (evento_id, animal_id, rol)
    VALUES (v_destete_evento_id, v_madre_id, 'madre');

    IF v_ciclo_id IS NOT NULL THEN
      SELECT COUNT(*) INTO v_active_bonds
      FROM   animal a
      JOIN   eventos e ON e.id = a.parto_evento_id
      WHERE  e.ciclo_id = v_ciclo_id
        AND  a.estado_vinculo_materno = 'activo'
        AND  a.estado_vital = 'vivo';

      IF v_active_bonds = 0 THEN
        UPDATE ciclo_reproductivo
        SET fecha_fin = p_fecha
        WHERE id = v_ciclo_id
          AND fecha_fin IS NULL
          AND resultado IS NOT NULL;
      END IF;
    END IF;

  END IF;

  -- 4b. Si el animal tiene CRÍAS PROPIAS con vínculo activo: destete implícito.
  --     Usa cierre_por_salida_madre (no cierre_por_salida_cria) porque es la madre quien sale.
  v_destete_tipo_id := _resolve_tipo_evento_id('DESTETE');

  SELECT id INTO v_tp_recria_id
  FROM   tipo_productivo
  WHERE  nombre = 'Recría' AND especie = v_especie
  LIMIT  1;

  FOR v_cria IN
      SELECT a.id, tp.nombre AS tp_nombre,
             ep.ciclo_id AS ciclo_parto_id
      FROM   animal a
      LEFT   JOIN tipo_productivo tp ON tp.id = a.tipo_productivo_id
      LEFT   JOIN eventos ep         ON ep.id = a.parto_evento_id
      WHERE  a.madre_id              = p_animal_id
        AND  a.estado_vinculo_materno = 'activo'
        AND  a.estado_vital           = 'vivo'
    LOOP
      INSERT INTO eventos (tipo_evento_id, especie, fecha, ciclo_id, metadata_json)
      VALUES (
        v_destete_tipo_id, v_especie, p_fecha, v_cria.ciclo_parto_id,
        jsonb_build_object('cierre_por_salida_madre', p_motivo)
      )
      RETURNING id INTO v_destete_evento_id;

      INSERT INTO evento_animales (evento_id, animal_id, rol)
      VALUES (v_destete_evento_id, v_cria.id, 'cria');

      INSERT INTO evento_animales (evento_id, animal_id, rol)
      VALUES (v_destete_evento_id, p_animal_id, 'madre');

      UPDATE animal
      SET estado_vinculo_materno = 'finalizado',
          tipo_productivo_id     = CASE WHEN v_cria.tp_nombre = 'Cría'
                                        THEN v_tp_recria_id
                                        ELSE tipo_productivo_id END
      WHERE id = v_cria.id;
    END LOOP;

  -- 5. Cerrar ciclo reproductivo propio si existe.
  --    resultado queda NULL: lo distingue de un cierre por evento reproductivo.
  UPDATE ciclo_reproductivo
  SET fecha_fin = p_fecha
  WHERE animal_id = p_animal_id
    AND fecha_fin IS NULL;

  RETURN v_evento_id;
END;
$$;
