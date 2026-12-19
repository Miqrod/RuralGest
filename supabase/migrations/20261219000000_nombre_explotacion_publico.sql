-- =============================================================================
-- nombre_explotacion(): nombre de la explotación accesible sin sesión
--
-- La pantalla de login (y el título de la pestaña) se muestran sin sesión, con el rol anon, y
-- deben mostrar el nombre de la explotación si el usuario lo ha configurado (si no, la
-- aplicación muestra "RuralGest"). anon no tiene acceso a la tabla explotacion
-- (20261218000000): esta función expone únicamente el nombre, nada más (ni contacto, ni
-- dirección, ni coordenadas). Decisión del usuario: decisions.md › "Nombre de la explotación".
--
-- SECURITY DEFINER para poder leer la tabla sin conceder SELECT a anon. STABLE: solo lee.
-- No comprueba auth.uid() a propósito: es pública por diseño.
-- Devuelve NULL si la explotación no tiene nombre o si la fila no existe.
-- =============================================================================
CREATE FUNCTION nombre_explotacion()
RETURNS TEXT
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT NULLIF(btrim(nombre), '') FROM public.explotacion
$$;

REVOKE ALL ON FUNCTION nombre_explotacion() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION nombre_explotacion() TO anon, authenticated;
