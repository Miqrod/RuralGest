-- =============================================================================
-- Explotación singleton protegida y parametrización modificable solo por RPC
--
-- Decisiones (decisions.md › "Explotación y parametrización: garantías"):
--
-- explotacion
--   · Exactamente una fila. Un índice único sobre una constante impide una segunda fila
--     a cualquier rol (también al administrador). Sin triggers.
--   · El rol de aplicación (authenticated) solo puede leer y actualizar; no puede insertar,
--     borrar ni vaciar (TRUNCATE). anon pierde todo acceso.
--   · Si la fila desaparece (solo posible con acceso de administrador), asegurar_explotacion()
--     la vuelve a crear vacía; la aplicación avisa al usuario para que la complete.
--   · nombre deja de ser obligatorio en BD: una instalación nueva arranca sin datos de nadie.
--     El formulario sigue exigiendo un nombre al guardar. El nombre real va en seed.sql.
--
-- parametrizacion
--   · Las definiciones de los parámetros pertenecen al producto (migraciones); el usuario
--     solo modifica el valor, y solo mediante actualizar_valor_parametrizacion(), que fija la
--     auditoría en BD (updated_by = auth.uid(), updated_at = now()) y valida el tipo.
--   · authenticated: solo SELECT directo. anon pierde todo acceso.
--
-- Roles: se usan los roles técnicos de Supabase (authenticated, anon). Los roles funcionales de
-- RuralGest llegarán en el PRD de usuarios y permisos; entonces se revisarán estas políticas.
-- service_role (clave de administrador, no usada por la aplicación) conserva su acceso.
--
-- Diferencias deliberadas con las RPC anteriores: estas funciones fijan search_path, comprueban
-- auth.uid() y retiran EXECUTE a PUBLIC/anon (las anteriores no lo hacen; ver deferred.md).
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. explotacion
-- -----------------------------------------------------------------------------

-- Una instalación nueva no debe mostrar los datos de ninguna explotación concreta.
ALTER TABLE explotacion ALTER COLUMN nombre DROP NOT NULL;
UPDATE explotacion SET nombre = NULL;

-- Singleton: todas las filas indexan el mismo valor (true), así que solo cabe una.
CREATE UNIQUE INDEX uq_explotacion_singleton ON explotacion ((true));

-- Permisos: primero se retira todo (incluidos TRUNCATE, REFERENCES y TRIGGER, que Supabase
-- concede por defecto) y después se concede solo lo necesario.
REVOKE ALL ON explotacion FROM anon, authenticated;
GRANT SELECT, UPDATE ON explotacion TO authenticated;

-- RLS: la política FOR ALL se sustituye por políticas de lectura y actualización.
DROP POLICY "authenticated" ON explotacion;
CREATE POLICY explotacion_select ON explotacion
  FOR SELECT TO authenticated USING (true);
CREATE POLICY explotacion_update ON explotacion
  FOR UPDATE TO authenticated USING (true) WITH CHECK (true);

-- -----------------------------------------------------------------------------
-- asegurar_explotacion()
--
-- Garantiza que existe la fila de la explotación. Si falta, la crea vacía y devuelve true;
-- si ya existe, no hace nada y devuelve false. Idempotente y segura ante llamadas simultáneas:
-- el índice singleton hace que ON CONFLICT descarte la segunda inserción.
--
-- SECURITY DEFINER porque authenticated no tiene INSERT sobre la tabla: esta función es la
-- única forma de crear la fila desde la aplicación, y solo cuando no existe.
-- -----------------------------------------------------------------------------
CREATE FUNCTION asegurar_explotacion()
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_insertadas INT;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Se requiere un usuario autenticado';
  END IF;

  INSERT INTO public.explotacion DEFAULT VALUES
  ON CONFLICT DO NOTHING;

  GET DIAGNOSTICS v_insertadas = ROW_COUNT;
  RETURN v_insertadas = 1;
END;
$$;

REVOKE ALL ON FUNCTION asegurar_explotacion() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION asegurar_explotacion() TO authenticated;

-- -----------------------------------------------------------------------------
-- 2. parametrizacion
-- -----------------------------------------------------------------------------

REVOKE ALL ON parametrizacion FROM anon, authenticated;
GRANT SELECT ON parametrizacion TO authenticated;

DROP POLICY "authenticated" ON parametrizacion;
CREATE POLICY parametrizacion_select ON parametrizacion
  FOR SELECT TO authenticated USING (true);

-- -----------------------------------------------------------------------------
-- actualizar_valor_parametrizacion(p_id, p_valor)
--
-- Única vía para modificar un parámetro desde la aplicación. Cambia solo el valor; la
-- definición (codigo, especie, categoria, tipo_valor, unidad, descripcion) no es modificable.
--   · updated_by = auth.uid() y updated_at = now(): el cliente no puede falsearlos.
--   · Rechaza llamadas sin usuario autenticado.
--   · Valida que el valor encaje con tipo_valor (misma regla que la Server Action).
--   · Atómica: lee el parámetro con FOR UPDATE y lo actualiza en la misma transacción.
--
-- Acceso: cualquier usuario autenticado (equivale a la política RLS de lectura). Cuando existan
-- roles funcionales, la comprobación de permisos irá aquí.
-- -----------------------------------------------------------------------------
CREATE FUNCTION actualizar_valor_parametrizacion(
  p_id    UUID,
  p_valor TEXT
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_usuario UUID := auth.uid();
  v_tipo    public.tipo_valor_parametrizacion_enum;
  v_valor   TEXT := btrim(p_valor);
BEGIN
  IF v_usuario IS NULL THEN
    RAISE EXCEPTION 'Se requiere un usuario autenticado';
  END IF;

  SELECT tipo_valor INTO v_tipo
  FROM public.parametrizacion
  WHERE id = p_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Parámetro no encontrado';
  END IF;

  IF v_valor IS NULL OR v_valor = '' THEN
    RAISE EXCEPTION 'El valor no puede estar vacío';
  END IF;

  CASE v_tipo
    WHEN 'INTEGER' THEN
      IF v_valor !~ '^-?[0-9]+$' THEN
        RAISE EXCEPTION 'El valor debe ser un número entero';
      END IF;
    WHEN 'DECIMAL' THEN
      IF v_valor !~ '^-?([0-9]+(\.[0-9]*)?|\.[0-9]+)$' THEN
        RAISE EXCEPTION 'El valor debe ser un número';
      END IF;
    WHEN 'BOOLEAN' THEN
      IF v_valor NOT IN ('true', 'false') THEN
        RAISE EXCEPTION 'El valor debe ser "true" o "false"';
      END IF;
    WHEN 'DATE' THEN
      -- Formato estricto YYYY-MM-DD y fecha real: el cast rechaza fechas imposibles
      -- ('2026-02-30'); se captura para devolver un mensaje comprensible.
      IF v_valor !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN
        RAISE EXCEPTION 'El valor debe ser una fecha válida (YYYY-MM-DD)';
      END IF;
      BEGIN
        PERFORM v_valor::DATE;
      EXCEPTION WHEN OTHERS THEN
        RAISE EXCEPTION 'El valor debe ser una fecha válida (YYYY-MM-DD)';
      END;
    WHEN 'TEXT' THEN
      NULL;
  END CASE;

  UPDATE public.parametrizacion
  SET valor      = v_valor,
      updated_at = now(),
      updated_by = v_usuario
  WHERE id = p_id;
END;
$$;

REVOKE ALL ON FUNCTION actualizar_valor_parametrizacion(UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION actualizar_valor_parametrizacion(UUID, TEXT) TO authenticated;
