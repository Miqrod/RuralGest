-- Verificación de la coherencia temporal de registrar_salida_animal (migración
-- 20261213000001) contra la BD local. La fecha de salida no puede ser:
--   · futura;
--   · anterior a la fecha de nacimiento ni a la de entrada;
--   · anterior al último evento vinculado al animal;
--   · anterior al inicio de un ciclo reproductivo abierto.
-- Y una fecha igual al último hecho registrado se acepta.
--
-- Uso:
--   supabase db query --local -f scripts/verify-salida-fechas.sql 2>&1 | sed 's/\\n/\n/g' | grep -E "✅|❌|⚠️"
--
-- Resultado esperado: todas las líneas con ✅. ⚠️ = caso omitido por falta de un animal adecuado.
-- La salida aparece como "error" a propósito: el RAISE EXCEPTION final deshace todo.
DO $$
DECLARE
  v_id     UUID;
  v_nac    DATE;
  v_ent    DATE;
  v_ult    DATE;
  v_ciclo  UUID;
  r        TEXT[] := '{}';
BEGIN
  -- Animal vivo con fecha de nacimiento y al menos un evento posterior al nacimiento
  SELECT a.id, a.fecha_nacimiento,
         (SELECT MAX(e.fecha)::date FROM evento_animales ea JOIN eventos e ON e.id = ea.evento_id WHERE ea.animal_id = a.id)
  INTO   v_id, v_nac, v_ult
  FROM   animal a
  WHERE  a.estado_vital = 'vivo' AND a.fecha_nacimiento IS NOT NULL AND a.fecha_entrada IS NULL
    AND  (SELECT MAX(e.fecha)::date FROM evento_animales ea JOIN eventos e ON e.id = ea.evento_id WHERE ea.animal_id = a.id) > a.fecha_nacimiento + 1
    AND  NOT EXISTS (SELECT 1 FROM ciclo_reproductivo c WHERE c.animal_id = a.id AND c.fecha_fin IS NULL
                     AND c.fecha_inicio > (SELECT MAX(e.fecha)::date FROM evento_animales ea JOIN eventos e ON e.id = ea.evento_id WHERE ea.animal_id = a.id))
  ORDER  BY a.id LIMIT 1;

  IF v_id IS NULL THEN
    RAISE EXCEPTION E'⚠️ Sin animal vivo nacido en la explotación con eventos: nada que verificar';
  END IF;

  -- ── Futura ──────────────────────────────────────────────────────────────────
  BEGIN
    PERFORM registrar_salida_animal(v_id, 'venta', CURRENT_DATE + 1);
    r := array_append(r, '❌ Fecha futura: aceptada'::text); RAISE EXCEPTION 'rollback';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%no puede ser futura%' THEN r := array_append(r, '✅ Fecha futura: rechazada'::text);
    ELSIF SQLERRM <> 'rollback' THEN r := array_append(r, ('❌ Fecha futura: otro motivo: ' || SQLERRM)::text); END IF;
  END;

  -- ── Anterior al nacimiento ──────────────────────────────────────────────────
  BEGIN
    PERFORM registrar_salida_animal(v_id, 'muerte', v_nac - 1);
    r := array_append(r, '❌ Anterior al nacimiento: aceptada'::text); RAISE EXCEPTION 'rollback';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%anterior a la fecha de nacimiento%' THEN r := array_append(r, '✅ Anterior al nacimiento: rechazada con mensaje claro'::text);
    ELSIF SQLERRM <> 'rollback' THEN r := array_append(r, ('❌ Anterior al nacimiento: otro motivo: ' || SQLERRM)::text); END IF;
  END;

  -- ── Anterior a la entrada (se simula una entrada posterior al nacimiento) ──
  BEGIN
    UPDATE animal SET fecha_entrada = v_nac + 1 WHERE id = v_id;
    PERFORM registrar_salida_animal(v_id, 'venta', v_nac);
    r := array_append(r, '❌ Anterior a la entrada: aceptada'::text); RAISE EXCEPTION 'rollback';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%anterior a la fecha de entrada%' THEN r := array_append(r, '✅ Anterior a la entrada: rechazada con mensaje claro'::text);
    ELSIF SQLERRM <> 'rollback' THEN r := array_append(r, ('❌ Anterior a la entrada: otro motivo: ' || SQLERRM)::text); END IF;
  END;

  -- ── Anterior al último evento ───────────────────────────────────────────────
  BEGIN
    PERFORM registrar_salida_animal(v_id, 'venta', v_ult - 1);
    r := array_append(r, '❌ Anterior al último evento: aceptada'::text); RAISE EXCEPTION 'rollback';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%anterior al último hecho registrado%' THEN r := array_append(r, '✅ Anterior al último evento: rechazada con mensaje claro'::text);
    ELSIF SQLERRM <> 'rollback' THEN r := array_append(r, ('❌ Anterior al último evento: otro motivo: ' || SQLERRM)::text); END IF;
  END;

  -- ── Anterior al inicio de un ciclo abierto (se simula un ciclo que empieza después) ──
  BEGIN
    SELECT id INTO v_ciclo FROM ciclo_reproductivo WHERE animal_id = v_id AND fecha_fin IS NULL ORDER BY numero_ciclo DESC LIMIT 1;
    IF v_ciclo IS NULL THEN
      INSERT INTO ciclo_reproductivo (animal_id, numero_ciclo, fecha_inicio)
      VALUES (v_id, (SELECT COALESCE(MAX(numero_ciclo), 0) + 1 FROM ciclo_reproductivo WHERE animal_id = v_id), v_ult + 1);
    ELSE
      UPDATE ciclo_reproductivo SET fecha_inicio = v_ult + 1 WHERE id = v_ciclo;
    END IF;
    PERFORM registrar_salida_animal(v_id, 'venta', v_ult);
    r := array_append(r, '❌ Anterior al inicio del ciclo abierto: aceptada'::text); RAISE EXCEPTION 'rollback';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%anterior al inicio del ciclo reproductivo abierto%' THEN r := array_append(r, '✅ Anterior al inicio del ciclo abierto: rechazada con mensaje claro (no salta chk_fechas_ciclo)'::text);
    ELSIF SQLERRM <> 'rollback' THEN r := array_append(r, ('❌ Anterior al inicio del ciclo: otro motivo: ' || SQLERRM)::text); END IF;
  END;

  -- ── Mismo día que el último evento: válida ──────────────────────────────────
  BEGIN
    PERFORM registrar_salida_animal(v_id, 'venta', v_ult);
    r := array_append(r, '✅ Mismo día que el último evento: aceptada'::text); RAISE EXCEPTION 'rollback';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM <> 'rollback' THEN r := array_append(r, ('❌ Mismo día que el último evento: rechazada: ' || SQLERRM)::text); END IF;
  END;

  RAISE EXCEPTION E'Resultados:\n%', array_to_string(r, E'\n');
END;
$$;
