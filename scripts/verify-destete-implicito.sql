-- Verificación del DESTETE implícito de registrar_salida_animal (migración 20261213000000)
-- contra la BD local:
--   · salida de una cría con vínculo activo → DESTETE con cierre_por_salida_cria;
--   · salida de una madre con crías dependientes → DESTETE con cierre_por_salida_madre
--     por cada cría, y las crías que eran Cría pasan a Recría;
--   · ningún DESTETE nuevo lleva las claves antiguas (cierre_por_salida / cierre_por_cria);
--   · el backfill renombra las claves antiguas conservando el valor.
--
-- Uso:
--   supabase db query --local -f scripts/verify-destete-implicito.sql 2>&1 | sed 's/\\n/\n/g' | grep -E "✅|❌|⚠️"
--
-- Resultado esperado: todas las líneas con ✅. La salida aparece como "error" a propósito:
-- es el RAISE EXCEPTION final, que deshace todo (no deja datos modificados).
DO $$
DECLARE
  v_madre  UUID;
  v_cria   UUID;
  v_meta   JSONB;
  v_n      INT;
  v_tp     TEXT;
  v_ev     UUID;
  r        TEXT[] := '{}';
BEGIN
  -- Madre viva con al menos una cría viva de vínculo activo
  SELECT a.madre_id, a.id INTO v_madre, v_cria
  FROM   animal a
  JOIN   animal m ON m.id = a.madre_id AND m.estado_vital = 'vivo'
  WHERE  a.estado_vinculo_materno = 'activo' AND a.estado_vital = 'vivo'
  ORDER  BY a.id LIMIT 1;

  IF v_madre IS NULL THEN
    RAISE EXCEPTION E'⚠️ Sin cría viva con vínculo activo: nada que verificar';
  END IF;

  -- ── Sale la cría ────────────────────────────────────────────────────────────
  BEGIN
    PERFORM registrar_salida_animal(v_cria, 'muerte', CURRENT_DATE);
    SELECT e.metadata_json INTO v_meta
    FROM   eventos e
    JOIN   tipo_evento te ON te.id = e.tipo_evento_id AND te.codigo = 'DESTETE'
    JOIN   evento_animales ea ON ea.evento_id = e.id AND ea.animal_id = v_cria AND ea.rol = 'cria'
    ORDER  BY e.created_at DESC LIMIT 1;
    r := array_append(r, CASE WHEN v_meta = '{"cierre_por_salida_cria": "muerte"}'::jsonb
      THEN '✅ Sale la cría: DESTETE implícito con cierre_por_salida_cria = muerte'
      ELSE '❌ Sale la cría: metadata inesperada ' || COALESCE(v_meta::text, 'NULL') END);
    RAISE EXCEPTION 'rollback';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM <> 'rollback' THEN r := array_append(r, ('❌ Sale la cría: error ' || SQLERRM)::text); END IF;
  END;

  -- ── Sale la madre ───────────────────────────────────────────────────────────
  BEGIN
    PERFORM registrar_salida_animal(v_madre, 'venta', CURRENT_DATE);
    SELECT count(*) INTO v_n
    FROM   eventos e
    JOIN   tipo_evento te ON te.id = e.tipo_evento_id AND te.codigo = 'DESTETE'
    JOIN   evento_animales ea ON ea.evento_id = e.id AND ea.animal_id = v_madre AND ea.rol = 'madre'
    WHERE  e.metadata_json = '{"cierre_por_salida_madre": "venta"}'::jsonb;
    SELECT tp.nombre INTO v_tp FROM animal a JOIN tipo_productivo tp ON tp.id = a.tipo_productivo_id WHERE a.id = v_cria;
    r := array_append(r, CASE WHEN v_n >= 1 AND v_tp = 'Recría'
      THEN format('✅ Sale la madre: %s DESTETE implícito(s) con cierre_por_salida_madre = venta; la cría pasa a Recría', v_n)
      ELSE format('❌ Sale la madre: %s DESTETE con la clave nueva, tipo de la cría = %s', v_n, v_tp) END);
    RAISE EXCEPTION 'rollback';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM <> 'rollback' THEN r := array_append(r, ('❌ Sale la madre: error ' || SQLERRM)::text); END IF;
  END;

  -- ── Ningún DESTETE de la BD lleva claves antiguas ───────────────────────────
  SELECT count(*) INTO v_n FROM eventos WHERE metadata_json ?| ARRAY['cierre_por_salida', 'cierre_por_cria'];
  r := array_append(r, CASE WHEN v_n = 0
    THEN '✅ No queda ningún evento con las claves antiguas'
    ELSE format('❌ Quedan %s eventos con las claves antiguas', v_n) END);

  -- ── El backfill renombra las claves antiguas conservando el valor ────────────
  BEGIN
    INSERT INTO eventos (tipo_evento_id, especie, fecha, metadata_json)
    VALUES (_resolve_tipo_evento_id('DESTETE'), 'vacuno', CURRENT_DATE, '{"cierre_por_cria": "venta"}')
    RETURNING id INTO v_ev;
    -- Mismas sentencias que el backfill de la migración
    UPDATE eventos SET metadata_json = (metadata_json - 'cierre_por_salida')
           || jsonb_build_object('cierre_por_salida_madre', metadata_json -> 'cierre_por_salida')
    WHERE  metadata_json ? 'cierre_por_salida';
    UPDATE eventos SET metadata_json = (metadata_json - 'cierre_por_cria')
           || jsonb_build_object('cierre_por_salida_cria', metadata_json -> 'cierre_por_cria')
    WHERE  metadata_json ? 'cierre_por_cria';
    SELECT metadata_json INTO v_meta FROM eventos WHERE id = v_ev;
    r := array_append(r, CASE WHEN v_meta = '{"cierre_por_salida_cria": "venta"}'::jsonb
      THEN '✅ Backfill: cierre_por_cria = venta → cierre_por_salida_cria = venta'
      ELSE '❌ Backfill: resultado ' || COALESCE(v_meta::text, 'NULL') END);
    RAISE EXCEPTION 'rollback';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM <> 'rollback' THEN r := array_append(r, ('❌ Backfill: error ' || SQLERRM)::text); END IF;
  END;

  RAISE EXCEPTION E'Resultados:\n%', array_to_string(r, E'\n');
END;
$$;
