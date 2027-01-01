-- =============================================================================
-- RPC editar_datos_animal (PRD016, entrega A)
--
-- Corrige o completa los datos generales de un animal (los que no son consecuencia de un evento)
-- y deja constancia en el histórico (animal_modificacion + animal_modificacion_campo, migración
-- 20261227000000). Sustituirá a la escritura directa de identificarAnimal.ts.
--
-- Reglas (PRD016 §5). Dependen de los hechos relacionados, no de si el animal está vivo, vendido
-- o muerto:
--   · nombre, número de hierro: siempre editables.
--   · crotal: siempre editable; normalizado (mayúsculas, sin espacios), con formato oficial y
--     único. Vaciarlo solo si el tipo productivo no lo exige (vacuno: Engorde, Reproductora,
--     Semental).
--   · raza: del catálogo, activa y de la especie. Desconocida → valor siempre (ninguna cría pudo
--     heredar una raza desconocida); cambiar una raza ya informada se bloquea si el animal tiene
--     descendencia (la raza de la cría se guarda como copia y no se recalcula). No se vacía.
--   · sexo: el nuevo valor debe ser compatible con todo lo registrado (ciclos, madre, padre,
--     macho de cubrición, padre de confirmación, tipo productivo). No se vacía.
--   · fecha de nacimiento: solo animales comprados; un único valor, real o estimada (se escribe
--     en su columna y se vacía la otra); no futura y no posterior a la entrada.
--
-- Convención de parámetros (PRD016 §7.1):
--   · NULL = no tocar el campo.
--   · En nombre, hierro y crotal, '' (o solo espacios) = vaciar.
--   · Raza, sexo y fecha no se pueden vaciar: en ellos NULL solo significa "no tocar".
--
-- Errores distinguibles por la aplicación (SQLSTATE):
--   · 22023 (invalid_parameter_value): formato o valor no válido.
--   · 23505 (unique_violation): crotal ya asignado a otro animal.
--   · P0001 (por defecto): bloqueo por una dependencia; el mensaje la indica.
--
-- Todo o nada: si un campo no cumple sus condiciones, no se aplica ningún cambio ni histórico.
-- Bloquea el animal con FOR UPDATE: las RPC que lo modifican (cambio de tipo, destete, salida)
-- también lo bloquean, así que quedan serializadas con la edición. La coordinación con las RPC
-- que lo usan como macho o padre llega en la entrega C (FOR SHARE del macho).
--
-- No es un evento: no inserta en eventos, así que la preparación para anulación (§11b) no aplica.
-- Devuelve el estado de identificación resultante (NULL si el animal no está en ese flujo).
-- =============================================================================

CREATE FUNCTION editar_datos_animal(
  p_animal_id                   UUID,
  p_nombre                      TEXT      DEFAULT NULL,
  p_num_hierro                  TEXT      DEFAULT NULL,
  p_crotal                      TEXT      DEFAULT NULL,
  p_raza_id                     UUID      DEFAULT NULL,
  p_sexo                        sexo_enum DEFAULT NULL,
  p_fecha_nacimiento            DATE      DEFAULT NULL,
  p_fecha_nacimiento_es_estimada BOOLEAN  DEFAULT NULL,
  p_motivo                      TEXT      DEFAULT NULL
) RETURNS estado_identificacion_enum
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_a              animal%ROWTYPE;
  v_tipo           TEXT;   -- nombre del tipo productivo actual
  -- Valores resultantes (iguales a los actuales si el campo no se toca)
  v_nombre         TEXT;
  v_num_hierro     TEXT;
  v_crotal         TEXT;
  v_raza_id        UUID;
  v_sexo           sexo_enum;
  v_fecha_nac      DATE;
  v_fecha_nac_est  DATE;
  v_estado_ident   estado_identificacion_enum;
  -- Validaciones
  v_raza_especie   especie_enum;
  v_raza_activa    BOOLEAN;
  v_n              INT;
  v_motivo_bloqueo TEXT;
  v_modificacion   UUID;
BEGIN
  -- ── Bloqueo del animal ────────────────────────────────────────────────────
  SELECT * INTO v_a FROM animal WHERE id = p_animal_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Animal no encontrado: %', p_animal_id;
  END IF;

  SELECT nombre INTO v_tipo FROM tipo_productivo WHERE id = v_a.tipo_productivo_id;

  -- ── Nombre y número de hierro: siempre editables; vacío → NULL ───────────
  v_nombre     := CASE WHEN p_nombre     IS NULL THEN v_a.nombre     ELSE NULLIF(btrim(p_nombre), '')     END;
  v_num_hierro := CASE WHEN p_num_hierro IS NULL THEN v_a.num_hierro ELSE NULLIF(btrim(p_num_hierro), '') END;

  -- ── Crotal ────────────────────────────────────────────────────────────────
  v_crotal := v_a.crotal;
  IF p_crotal IS NOT NULL THEN
    -- Normalización: sin ningún espacio y en mayúsculas; vacío → NULL.
    v_crotal := NULLIF(upper(regexp_replace(p_crotal, '\s', '', 'g')), '');

    -- Solo se valida si cambia: un crotal antiguo con otro formato no impide editar otros campos.
    IF v_crotal IS DISTINCT FROM v_a.crotal THEN
      IF v_crotal IS NULL THEN
        -- Los tipos consolidados de vacuno exigen crotal (PRD016 §5.3): no se puede quitar.
        IF v_a.especie = 'vacuno' AND v_tipo IN ('Engorde', 'Reproductora', 'Semental') THEN
          RAISE EXCEPTION 'No se puede quitar el crotal: es obligatorio para el tipo productivo %.', v_tipo;
        END IF;
      ELSIF v_crotal !~ '^[A-Z]{2}[0-9]{12}$' THEN
        -- Mismo formato que CROTAL_REGEX (IdentificationRules.ts), que la aplicación ya exige
        -- en todas las especies. El porcino se revisará al definir su identificación (§13).
        RAISE EXCEPTION 'Formato de crotal no válido. Usa 2 letras de país + 12 dígitos (ej. ES001234567890).'
          USING ERRCODE = 'invalid_parameter_value';
      END IF;
    END IF;
  END IF;

  -- ── Raza ──────────────────────────────────────────────────────────────────
  v_raza_id := v_a.raza_id;
  IF p_raza_id IS NOT NULL AND p_raza_id IS DISTINCT FROM v_a.raza_id THEN
    SELECT especie, activa INTO v_raza_especie, v_raza_activa FROM raza WHERE id = p_raza_id;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Raza no encontrada.' USING ERRCODE = 'invalid_parameter_value';
    END IF;
    IF v_raza_especie <> v_a.especie THEN
      RAISE EXCEPTION 'La raza no corresponde a la especie del animal.' USING ERRCODE = 'invalid_parameter_value';
    END IF;
    IF NOT v_raza_activa THEN
      RAISE EXCEPTION 'La raza está desactivada.' USING ERRCODE = 'invalid_parameter_value';
    END IF;

    -- Desconocida → valor: siempre. Cambio de una raza ya informada: no si tiene descendencia,
    -- porque su raza pudo copiarse en las crías al registrar el parto.
    IF v_a.raza_id IS NOT NULL THEN
      SELECT count(*) INTO v_n FROM animal WHERE madre_id = p_animal_id OR padre_id = p_animal_id;
      IF v_n > 0 THEN
        RAISE EXCEPTION 'La raza no se puede cambiar: el animal tiene % descendiente(s) y su raza pudo heredarse al registrar el parto.', v_n;
      END IF;
    END IF;
    v_raza_id := p_raza_id;
  END IF;

  -- ── Sexo ──────────────────────────────────────────────────────────────────
  -- El nuevo valor (también desde desconocido) debe ser compatible con todo lo registrado.
  -- Se busca la primera dependencia que exige el sexo contrario y se indica en el mensaje.
  v_sexo := v_a.sexo;
  IF p_sexo IS NOT NULL AND p_sexo IS DISTINCT FROM v_a.sexo THEN
    IF p_sexo = 'macho' THEN
      -- Dependencias que exigen hembra
      IF v_tipo = 'Reproductora' THEN
        v_motivo_bloqueo := 'su tipo productivo es Reproductora';
      END IF;
      IF v_motivo_bloqueo IS NULL THEN
        SELECT count(*) INTO v_n FROM ciclo_reproductivo WHERE animal_id = p_animal_id;
        IF v_n > 0 THEN v_motivo_bloqueo := 'tiene ciclos reproductivos registrados'; END IF;
      END IF;
      IF v_motivo_bloqueo IS NULL THEN
        SELECT count(*) INTO v_n FROM animal WHERE madre_id = p_animal_id;
        IF v_n > 0 THEN v_motivo_bloqueo := format('es madre de %s animal(es)', v_n); END IF;
      END IF;
    ELSE
      -- Dependencias que exigen macho
      IF v_tipo IN ('Semental', 'Verraco') THEN
        v_motivo_bloqueo := format('su tipo productivo es %s', v_tipo);
      END IF;
      IF v_motivo_bloqueo IS NULL THEN
        SELECT count(*) INTO v_n FROM animal WHERE padre_id = p_animal_id;
        IF v_n > 0 THEN v_motivo_bloqueo := format('es padre de %s animal(es)', v_n); END IF;
      END IF;
      -- macho_id y padre_id se guardan en metadata_json de sus eventos (decisions.md ›
      -- "Inferencia del padre en el parto"): se consultan ahí hasta que pasen a participantes.
      IF v_motivo_bloqueo IS NULL THEN
        SELECT count(*) INTO v_n
        FROM eventos e JOIN tipo_evento t ON t.id = e.tipo_evento_id
        WHERE t.codigo = 'CUBRICION' AND e.metadata_json->>'macho_id' = p_animal_id::TEXT;
        IF v_n > 0 THEN v_motivo_bloqueo := format('figura como macho en %s cubrición(es)', v_n); END IF;
      END IF;
      IF v_motivo_bloqueo IS NULL THEN
        SELECT count(*) INTO v_n
        FROM eventos e JOIN tipo_evento t ON t.id = e.tipo_evento_id
        WHERE t.codigo = 'CONFIRMACION_GESTACION' AND e.metadata_json->>'padre_id' = p_animal_id::TEXT;
        IF v_n > 0 THEN v_motivo_bloqueo := format('figura como padre en %s confirmación(es) de gestación', v_n); END IF;
      END IF;
    END IF;

    IF v_motivo_bloqueo IS NOT NULL THEN
      RAISE EXCEPTION 'El sexo no se puede cambiar a %: %.', p_sexo, v_motivo_bloqueo;
    END IF;
    v_sexo := p_sexo;
  END IF;

  -- ── Fecha de nacimiento ───────────────────────────────────────────────────
  v_fecha_nac     := v_a.fecha_nacimiento;
  v_fecha_nac_est := v_a.fecha_nacimiento_estimada;
  IF p_fecha_nacimiento IS NULL AND p_fecha_nacimiento_es_estimada IS NOT NULL THEN
    -- Cambiar solo el tipo exige reenviar la fecha: evita interpretaciones implícitas.
    RAISE EXCEPTION 'Para cambiar el tipo de fecha de nacimiento, indica también la fecha.'
      USING ERRCODE = 'invalid_parameter_value';
  END IF;
  IF p_fecha_nacimiento IS NOT NULL THEN
    IF p_fecha_nacimiento_es_estimada IS NULL THEN
      RAISE EXCEPTION 'Indica si la fecha de nacimiento es real o estimada.'
        USING ERRCODE = 'invalid_parameter_value';
    END IF;
    -- En las crías nacidas en la explotación es la fecha del parto: se corregirá con la
    -- revisión del parto, no aquí.
    IF v_a.origen <> 'compra' THEN
      RAISE EXCEPTION 'La fecha de nacimiento de un animal nacido en la explotación es la de su parto y no se puede editar.';
    END IF;
    IF p_fecha_nacimiento > CURRENT_DATE THEN
      RAISE EXCEPTION 'La fecha de nacimiento no puede ser futura: %', p_fecha_nacimiento
        USING ERRCODE = 'invalid_parameter_value';
    END IF;
    -- En un animal comprado la compra es su primer hecho; la coherencia de fechas existente
    -- garantiza que todo lo demás es posterior, así que basta con compararla con la entrada.
    IF v_a.fecha_entrada IS NOT NULL AND p_fecha_nacimiento > v_a.fecha_entrada THEN
      RAISE EXCEPTION 'La fecha de nacimiento (%) es posterior a la fecha de entrada del animal (%). Revisa la fecha.',
        p_fecha_nacimiento, v_a.fecha_entrada
        USING ERRCODE = 'invalid_parameter_value';
    END IF;
    -- Un único valor: se escribe en la columna de su tipo y se vacía la otra.
    v_fecha_nac     := CASE WHEN p_fecha_nacimiento_es_estimada THEN NULL ELSE p_fecha_nacimiento END;
    v_fecha_nac_est := CASE WHEN p_fecha_nacimiento_es_estimada THEN p_fecha_nacimiento ELSE NULL END;
  END IF;

  -- ── Estado de identificación (solo crías en ese flujo) ───────────────────
  -- Mismos criterios que IdentificationRules.ts: crotal con formato válido y sexo conocido.
  v_estado_ident := v_a.estado_identificacion;
  IF v_a.estado_identificacion IS NOT NULL THEN
    v_estado_ident := CASE
      WHEN v_crotal ~ '^[A-Z]{2}[0-9]{12}$' AND v_sexo IS NOT NULL THEN 'completa'
      ELSE 'pendiente'
    END::estado_identificacion_enum;
  END IF;

  -- ── Sin cambios reales: nada que guardar ──────────────────────────────────
  IF  v_nombre        IS NOT DISTINCT FROM v_a.nombre
  AND v_num_hierro    IS NOT DISTINCT FROM v_a.num_hierro
  AND v_crotal        IS NOT DISTINCT FROM v_a.crotal
  AND v_raza_id       IS NOT DISTINCT FROM v_a.raza_id
  AND v_sexo          IS NOT DISTINCT FROM v_a.sexo
  AND v_fecha_nac     IS NOT DISTINCT FROM v_a.fecha_nacimiento
  AND v_fecha_nac_est IS NOT DISTINCT FROM v_a.fecha_nacimiento_estimada THEN
    RETURN v_a.estado_identificacion;
  END IF;

  -- ── Escritura del animal ──────────────────────────────────────────────────
  BEGIN
    UPDATE animal SET
      nombre                    = v_nombre,
      num_hierro                = v_num_hierro,
      crotal                    = v_crotal,
      raza_id                   = v_raza_id,
      sexo                      = v_sexo,
      fecha_nacimiento          = v_fecha_nac,
      fecha_nacimiento_estimada = v_fecha_nac_est,
      estado_identificacion     = v_estado_ident
    WHERE id = p_animal_id;
  EXCEPTION WHEN unique_violation THEN
    -- La unicidad la garantiza la restricción UNIQUE de animal.crotal; aquí solo se traduce
    -- el error a un mensaje comprensible, conservando el código para la aplicación.
    RAISE EXCEPTION 'El crotal % ya está registrado en otro animal. Los crotales deben ser únicos.', v_crotal
      USING ERRCODE = 'unique_violation';
  END;

  -- ── Histórico: una cabecera por operación y una fila por campo cambiado ──
  INSERT INTO animal_modificacion (animal_id, motivo)
  VALUES (p_animal_id, NULLIF(btrim(p_motivo), ''))
  RETURNING id INTO v_modificacion;

  INSERT INTO animal_modificacion_campo (modificacion_id, campo, valor_anterior, valor_nuevo)
  SELECT v_modificacion, c.campo, c.anterior, c.nuevo
  FROM (VALUES
    ('nombre',                    v_a.nombre,                v_nombre),
    ('num_hierro',                v_a.num_hierro,            v_num_hierro),
    ('crotal',                    v_a.crotal,                v_crotal),
    ('raza_id',                   v_a.raza_id::TEXT,         v_raza_id::TEXT),
    ('sexo',                      v_a.sexo::TEXT,            v_sexo::TEXT),
    ('fecha_nacimiento',          to_char(v_a.fecha_nacimiento, 'YYYY-MM-DD'),          to_char(v_fecha_nac, 'YYYY-MM-DD')),
    ('fecha_nacimiento_estimada', to_char(v_a.fecha_nacimiento_estimada, 'YYYY-MM-DD'), to_char(v_fecha_nac_est, 'YYYY-MM-DD'))
  ) AS c(campo, anterior, nuevo)
  WHERE c.anterior IS DISTINCT FROM c.nuevo;

  RETURN v_estado_ident;
END;
$$;

REVOKE ALL ON FUNCTION editar_datos_animal(UUID, TEXT, TEXT, TEXT, UUID, sexo_enum, DATE, BOOLEAN, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION editar_datos_animal(UUID, TEXT, TEXT, TEXT, UUID, sexo_enum, DATE, BOOLEAN, TEXT) TO authenticated;
