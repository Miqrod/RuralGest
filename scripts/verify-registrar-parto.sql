-- Verificación de registrar_parto (migración 20261112000000) contra la BD local:
-- cierre del ciclo con 0 crías vivas, ciclo abierto con crías vivas, rechazo de una
-- fecha anterior a fecha_inicio del ciclo y guardia de inmutabilidad del resultado.
--
-- Uso:
--   supabase db query --local -f scripts/verify-registrar-parto.sql 2>&1 | sed 's/\\n/\n/g' | grep -E "✅|❌|⚠️"
--
-- Resultado esperado: todas las líneas con ✅. Una ❌ indica regresión en el RPC.
-- ⚠️ = no hay ninguna hembra cubierta/gestante con ciclo abierto en los datos actuales.
-- La salida aparece como "error" a propósito: es el RAISE EXCEPTION final.
--
-- Mismo patrón que verify-cambiar-tipo.sql: un único bloque DO que termina con
-- RAISE EXCEPTION, así Postgres deshace TODO y no deja datos modificados. Además, cada
-- caso se ejecuta en su propio sub-bloque que se deshace solo (RAISE 'rollback'),
-- para poder reutilizar la misma hembra en todos los casos.
DO $$
DECLARE
  v_animal  UUID;
  v_ciclo   UUID;
  v_inicio  DATE;
  v_fecha   DATE;
  v_fin     DATE;
  v_res     TEXT;
  r         TEXT[] := '{}';
BEGIN
  -- ── Hembra viva en cubierta/gestante con su ciclo abierto sin resultado ─────
  SELECT a.id, c.id, c.fecha_inicio
  INTO   v_animal, v_ciclo, v_inicio
  FROM   animal a
  JOIN   ciclo_reproductivo c ON c.animal_id = a.id AND c.fecha_fin IS NULL AND c.resultado IS NULL
  WHERE  a.estado_vital = 'vivo'
    AND  a.estado_reproductivo IN ('cubierta', 'gestante')
  ORDER  BY a.id
  LIMIT  1;

  IF v_animal IS NULL THEN
    RAISE EXCEPTION E'⚠️ Sin hembra cubierta/gestante con ciclo abierto: nada que verificar';
  END IF;

  -- Fecha de parto válida: no anterior al inicio del ciclo ni a su último evento.
  SELECT GREATEST(v_inicio, COALESCE(MAX(fecha)::date, v_inicio))
  INTO   v_fecha
  FROM   eventos WHERE ciclo_id = v_ciclo;

  -- ── Caso 1: 0 vivos → ciclo cerrado en el parto con fecha_fin = fecha del parto
  BEGIN
    PERFORM registrar_parto(v_animal, v_fecha, v_ciclo, 1, 0, 1, 'natural');
    SELECT fecha_fin, resultado::text INTO v_fin, v_res FROM ciclo_reproductivo WHERE id = v_ciclo;
    r := array_append(r, (CASE WHEN v_res = 'parto' AND v_fin = v_fecha
                   THEN '✅ 0 vivos: ciclo cerrado con fecha_fin = fecha del parto'
                   ELSE format('❌ 0 vivos: resultado=%s fecha_fin=%s (esperado parto / %s)', v_res, v_fin, v_fecha) END)::text);
    RAISE EXCEPTION 'rollback';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM <> 'rollback' THEN r := array_append(r, ('❌ 0 vivos: error inesperado: ' || SQLERRM)::text); END IF;
  END;

  -- ── Caso 2: con vivos → ciclo con resultado 'parto' pero abierto ─────────────
  BEGIN
    PERFORM registrar_parto(v_animal, v_fecha, v_ciclo, 2, 1, 1, 'natural');
    SELECT fecha_fin, resultado::text INTO v_fin, v_res FROM ciclo_reproductivo WHERE id = v_ciclo;
    r := array_append(r, (CASE WHEN v_res = 'parto' AND v_fin IS NULL
                   THEN '✅ 1 vivo: ciclo con resultado parto y abierto (espera al vínculo)'
                   ELSE format('❌ 1 vivo: resultado=%s fecha_fin=%s (esperado parto / NULL)', v_res, v_fin) END)::text);
    RAISE EXCEPTION 'rollback';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM <> 'rollback' THEN r := array_append(r, ('❌ 1 vivo: error inesperado: ' || SQLERRM)::text); END IF;
  END;

  -- ── Caso 3: fecha anterior a fecha_inicio → rechazo por ese motivo ───────────
  -- Se adelanta fecha_inicio a después del último evento para que el paso 6
  -- ("anterior al último evento") no salte antes y el rechazo sea por el motivo nuevo.
  BEGIN
    UPDATE ciclo_reproductivo SET fecha_inicio = v_fecha + 1 WHERE id = v_ciclo;
    PERFORM registrar_parto(v_animal, v_fecha, v_ciclo, 1, 0, 1, 'natural');
    r := array_append(r, ('❌ fecha < fecha_inicio: el parto se aceptó')::text);
    RAISE EXCEPTION 'rollback';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%anterior al inicio del ciclo%' THEN
      r := array_append(r, ('✅ fecha < fecha_inicio: rechazado con mensaje claro')::text);
    ELSIF SQLERRM <> 'rollback' THEN
      r := array_append(r, (('❌ fecha < fecha_inicio: rechazado por otro motivo: ' || SQLERRM))::text);
    END IF;
  END;

  -- ── Caso 4: ciclo que ya tiene resultado → no admite otro parto ──────────────
  BEGIN
    UPDATE ciclo_reproductivo SET resultado = 'aborto' WHERE id = v_ciclo;
    PERFORM registrar_parto(v_animal, v_fecha, v_ciclo, 1, 0, 1, 'natural');
    r := array_append(r, ('❌ ciclo con resultado: el parto se aceptó')::text);
    RAISE EXCEPTION 'rollback';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%resultado fijado%' THEN
      r := array_append(r, ('✅ ciclo con resultado: rechazado, el resultado no se sobrescribe')::text);
    ELSIF SQLERRM <> 'rollback' THEN
      r := array_append(r, (('❌ ciclo con resultado: rechazado por otro motivo: ' || SQLERRM))::text);
    END IF;
  END;

  RAISE EXCEPTION E'Resultados:\n%', array_to_string(r, E'\n');
END;
$$;
