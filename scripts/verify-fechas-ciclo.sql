-- Verificación de la migración 20261212000000 contra la BD local:
--   · registrar_cubricion, registrar_confirmacion_gestacion y registrar_aborto rechazan
--     una fecha anterior al inicio del ciclo;
--   · registrar_cubricion y registrar_confirmacion_gestacion rechazan un ciclo que ya
--     tiene resultado (p.ej. un ciclo de parto que espera destetes);
--   · los casos válidos siguen funcionando.
--
-- Uso:
--   supabase db query --local -f scripts/verify-fechas-ciclo.sql 2>&1 | sed 's/\\n/\n/g' | grep -E "✅|❌|⚠️"
--
-- Resultado esperado: todas las líneas con ✅. Una ❌ indica regresión en un RPC.
-- ⚠️ = caso omitido porque los datos actuales no tienen un animal adecuado.
-- La salida aparece como "error" a propósito: es el RAISE EXCEPTION final.
--
-- Mismo patrón que verify-registrar-parto.sql: un único bloque DO que termina con
-- RAISE EXCEPTION (Postgres deshace todo) y cada caso en un sub-bloque que se deshace
-- solo (RAISE 'rollback'), para reutilizar los mismos animales en todos los casos.
DO $$
DECLARE
  v_animal  UUID;   -- hembra reproductora viva en VACÍA con su ciclo actual
  v_ciclo   UUID;
  v_fecha   DATE;   -- fecha válida: >= inicio del ciclo y >= último evento
  v_madre   UUID;   -- madre con un ciclo de parto abierto (resultado 'parto')
  v_cparto  UUID;
  r         TEXT[] := '{}';
BEGIN
  SELECT a.id, c.id, GREATEST(c.fecha_inicio, COALESCE((SELECT MAX(e.fecha)::date FROM eventos e WHERE e.ciclo_id = c.id), c.fecha_inicio))
  INTO   v_animal, v_ciclo, v_fecha
  FROM   animal a
  JOIN   ciclo_reproductivo c ON c.animal_id = a.id AND c.fecha_fin IS NULL AND c.resultado IS NULL
  WHERE  a.estado_vital = 'vivo' AND a.es_reproductora AND a.estado_reproductivo = 'vacia'
  ORDER  BY a.id LIMIT 1;

  SELECT c.animal_id, c.id INTO v_madre, v_cparto
  FROM   ciclo_reproductivo c
  JOIN   animal a ON a.id = c.animal_id AND a.estado_vital = 'vivo' AND a.estado_reproductivo IN ('vacia', 'cubierta')
  WHERE  c.resultado = 'parto' AND c.fecha_fin IS NULL
  ORDER  BY c.id LIMIT 1;

  IF v_animal IS NULL THEN
    RAISE EXCEPTION E'⚠️ Sin hembra reproductora en VACÍA con ciclo abierto: nada que verificar';
  END IF;

  -- ── Cubrición ───────────────────────────────────────────────────────────────
  BEGIN
    PERFORM registrar_cubricion(v_animal, v_fecha, v_ciclo, 'cubierta', NULL, 'natural');
    r := array_append(r, '✅ Cubrición con fecha válida: aceptada'::text);
    RAISE EXCEPTION 'rollback';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM <> 'rollback' THEN r := array_append(r, ('❌ Cubrición válida rechazada: ' || SQLERRM)::text); END IF;
  END;

  BEGIN
    -- Se adelanta el inicio del ciclo a después del último evento, para que la validación
    -- "anterior al último evento" no salte antes y el rechazo sea por el motivo nuevo.
    UPDATE ciclo_reproductivo SET fecha_inicio = v_fecha + 1 WHERE id = v_ciclo;
    PERFORM registrar_cubricion(v_animal, v_fecha, v_ciclo, 'cubierta', NULL, 'natural');
    r := array_append(r, '❌ Cubrición anterior al inicio del ciclo: aceptada'::text);
    RAISE EXCEPTION 'rollback';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%anterior al inicio del ciclo%' THEN r := array_append(r, '✅ Cubrición anterior al inicio del ciclo: rechazada con mensaje claro'::text);
    ELSIF SQLERRM <> 'rollback' THEN r := array_append(r, ('❌ Cubrición anterior al inicio: otro motivo: ' || SQLERRM)::text); END IF;
  END;

  IF v_madre IS NULL THEN
    r := array_append(r, '⚠️ Sin ciclo de parto abierto: casos de "ciclo con resultado" omitidos'::text);
  ELSE
    BEGIN
      PERFORM registrar_cubricion(v_madre, CURRENT_DATE, v_cparto, 'cubierta', NULL, 'natural');
      r := array_append(r, '❌ Cubrición en un ciclo de parto que espera destetes: aceptada'::text);
      RAISE EXCEPTION 'rollback';
    EXCEPTION WHEN OTHERS THEN
      IF SQLERRM LIKE '%resultado fijado%' THEN r := array_append(r, '✅ Cubrición en un ciclo con resultado: rechazada'::text);
      ELSIF SQLERRM <> 'rollback' THEN r := array_append(r, ('❌ Cubrición en ciclo con resultado: otro motivo: ' || SQLERRM)::text); END IF;
    END;

    BEGIN
      PERFORM registrar_confirmacion_gestacion(v_madre, CURRENT_DATE, v_cparto);
      r := array_append(r, '❌ Confirmación en un ciclo de parto que espera destetes: aceptada'::text);
      RAISE EXCEPTION 'rollback';
    EXCEPTION WHEN OTHERS THEN
      IF SQLERRM LIKE '%resultado fijado%' THEN r := array_append(r, '✅ Confirmación en un ciclo con resultado: rechazada'::text);
      ELSIF SQLERRM <> 'rollback' THEN r := array_append(r, ('❌ Confirmación en ciclo con resultado: otro motivo: ' || SQLERRM)::text); END IF;
    END;
  END IF;

  -- ── Confirmación de Gestación ───────────────────────────────────────────────
  BEGIN
    PERFORM registrar_confirmacion_gestacion(v_animal, v_fecha, v_ciclo);
    r := array_append(r, '✅ Confirmación con fecha válida: aceptada'::text);
    RAISE EXCEPTION 'rollback';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM <> 'rollback' THEN r := array_append(r, ('❌ Confirmación válida rechazada: ' || SQLERRM)::text); END IF;
  END;

  BEGIN
    UPDATE ciclo_reproductivo SET fecha_inicio = v_fecha + 1 WHERE id = v_ciclo;
    PERFORM registrar_confirmacion_gestacion(v_animal, v_fecha, v_ciclo);
    r := array_append(r, '❌ Confirmación anterior al inicio del ciclo: aceptada'::text);
    RAISE EXCEPTION 'rollback';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%anterior al inicio del ciclo%' THEN r := array_append(r, '✅ Confirmación anterior al inicio del ciclo: rechazada con mensaje claro'::text);
    ELSIF SQLERRM <> 'rollback' THEN r := array_append(r, ('❌ Confirmación anterior al inicio: otro motivo: ' || SQLERRM)::text); END IF;
  END;

  -- ── Aborto (la hembra se pone en CUBIERTA dentro del caso) ──────────────────
  BEGIN
    UPDATE animal SET estado_reproductivo = 'cubierta' WHERE id = v_animal;
    PERFORM registrar_aborto(v_animal, v_fecha);
    r := array_append(r, '✅ Aborto con fecha válida: aceptado'::text);
    RAISE EXCEPTION 'rollback';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM <> 'rollback' THEN r := array_append(r, ('❌ Aborto válido rechazado: ' || SQLERRM)::text); END IF;
  END;

  BEGIN
    UPDATE animal SET estado_reproductivo = 'cubierta' WHERE id = v_animal;
    UPDATE ciclo_reproductivo SET fecha_inicio = v_fecha + 1 WHERE id = v_ciclo;
    PERFORM registrar_aborto(v_animal, v_fecha);
    r := array_append(r, '❌ Aborto anterior al inicio del ciclo: aceptado'::text);
    RAISE EXCEPTION 'rollback';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%anterior al inicio del ciclo%' THEN r := array_append(r, '✅ Aborto anterior al inicio del ciclo: rechazado con mensaje claro (no salta chk_fechas_ciclo)'::text);
    ELSIF SQLERRM <> 'rollback' THEN r := array_append(r, ('❌ Aborto anterior al inicio: otro motivo: ' || SQLERRM)::text); END IF;
  END;

  RAISE EXCEPTION E'Resultados:\n%', array_to_string(r, E'\n');
END;
$$;
