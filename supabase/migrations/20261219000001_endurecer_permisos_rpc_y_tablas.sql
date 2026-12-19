-- =============================================================================
-- Endurecimiento de permisos: RPC, tablas y privilegios por defecto + autoría (created_by)
--
-- Decisión: decisions.md › "Endurecimiento de permisos y autoría (created_by)".
--
-- NO cambia la lógica de ninguna RPC: no se redefine ninguna función. Solo cambia
--   · quién puede ejecutarlas (GRANT/REVOKE),
--   · su search_path (atributo de la función, con ALTER FUNCTION),
--   · qué pueden hacer anon y authenticated sobre las tablas,
--   · los privilegios que reciben los objetos que se creen en el futuro,
--   · el valor por defecto de las columnas created_by.
--
-- ⚠ A partir de esta migración, CADA RPC NUEVA TIENE QUE CONCEDER EXECUTE A authenticated DE
--   FORMA EXPLÍCITA (GRANT EXECUTE ON FUNCTION … TO authenticated). Ya no se hereda: sin ese
--   GRANT, la aplicación recibirá "permission denied". supabase/tests/permisos_catalogo.test.sql
--   lo detecta.
--
-- Roles: se usan los roles técnicos de Supabase (anon, authenticated). Los roles funcionales
-- llegarán con el PRD de usuarios y permisos. service_role (clave de administrador, no usada por
-- la aplicación) y postgres (migraciones, seed, tests) no cambian.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. RPC existentes: solo authenticated puede ejecutarlas; anon no.
-- -----------------------------------------------------------------------------

-- RPC que llama la aplicación (con la sesión del usuario)
REVOKE ALL ON FUNCTION
  cambiar_tipo_productivo(UUID, UUID),
  registrar_aborto(UUID, DATE, TEXT),
  registrar_compra_animal(especie_enum, sexo_enum, UUID, DATE, TEXT, TEXT, UUID, DATE, DATE, UUID, UUID, TEXT),
  registrar_confirmacion_gestacion(UUID, DATE, UUID, DATE, TEXT, UUID),
  registrar_cubricion(UUID, DATE, UUID, estado_reproductivo_enum, DATE, TEXT, UUID, TEXT),
  registrar_destete_crias(UUID[], DATE, TEXT),
  registrar_machorra(UUID),
  registrar_machorra_animales(UUID[]),
  registrar_parto(UUID, DATE, UUID, INTEGER, INTEGER, INTEGER, tipo_parto_enum, UUID, UUID, TEXT),
  registrar_reubicacion_animales(UUID[], UUID, DATE),
  registrar_salida_animal(UUID, TEXT, DATE)
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION
  cambiar_tipo_productivo(UUID, UUID),
  registrar_aborto(UUID, DATE, TEXT),
  registrar_compra_animal(especie_enum, sexo_enum, UUID, DATE, TEXT, TEXT, UUID, DATE, DATE, UUID, UUID, TEXT),
  registrar_confirmacion_gestacion(UUID, DATE, UUID, DATE, TEXT, UUID),
  registrar_cubricion(UUID, DATE, UUID, estado_reproductivo_enum, DATE, TEXT, UUID, TEXT),
  registrar_destete_crias(UUID[], DATE, TEXT),
  registrar_machorra(UUID),
  registrar_machorra_animales(UUID[]),
  registrar_parto(UUID, DATE, UUID, INTEGER, INTEGER, INTEGER, tipo_parto_enum, UUID, UUID, TEXT),
  registrar_reubicacion_animales(UUID[], UUID, DATE),
  registrar_salida_animal(UUID, TEXT, DATE)
TO authenticated;

-- Auxiliares internas: solo las llaman otras RPC SECURITY DEFINER, que se ejecutan con los
-- permisos del propietario. Nadie más necesita ejecutarlas.
REVOKE ALL ON FUNCTION
  _resolve_animal_especie(UUID),
  _resolve_motivo_id(TEXT),
  _resolve_tipo_evento_id(TEXT)
FROM PUBLIC, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 2. search_path fijo en las RPC existentes (sin redefinirlas)
--
-- Una función SECURITY DEFINER sin search_path fijo resuelve los nombres según el search_path de
-- quien la llama. 'public, pg_temp' resuelve igual que hoy (solo usan objetos de public y
-- funciones del sistema; comprobado) y pg_temp al final evita que una tabla temporal suplante a
-- una real. Las tres funciones de explotación/parametrización ya tienen search_path = ''.
-- -----------------------------------------------------------------------------
ALTER FUNCTION cambiar_tipo_productivo(UUID, UUID) SET search_path = public, pg_temp;
ALTER FUNCTION registrar_aborto(UUID, DATE, TEXT) SET search_path = public, pg_temp;
ALTER FUNCTION registrar_compra_animal(especie_enum, sexo_enum, UUID, DATE, TEXT, TEXT, UUID, DATE, DATE, UUID, UUID, TEXT) SET search_path = public, pg_temp;
ALTER FUNCTION registrar_confirmacion_gestacion(UUID, DATE, UUID, DATE, TEXT, UUID) SET search_path = public, pg_temp;
ALTER FUNCTION registrar_cubricion(UUID, DATE, UUID, estado_reproductivo_enum, DATE, TEXT, UUID, TEXT) SET search_path = public, pg_temp;
ALTER FUNCTION registrar_destete_crias(UUID[], DATE, TEXT) SET search_path = public, pg_temp;
ALTER FUNCTION registrar_machorra(UUID) SET search_path = public, pg_temp;
ALTER FUNCTION registrar_machorra_animales(UUID[]) SET search_path = public, pg_temp;
ALTER FUNCTION registrar_parto(UUID, DATE, UUID, INTEGER, INTEGER, INTEGER, tipo_parto_enum, UUID, UUID, TEXT) SET search_path = public, pg_temp;
ALTER FUNCTION registrar_reubicacion_animales(UUID[], UUID, DATE) SET search_path = public, pg_temp;
ALTER FUNCTION registrar_salida_animal(UUID, TEXT, DATE) SET search_path = public, pg_temp;
ALTER FUNCTION _resolve_animal_especie(UUID) SET search_path = public, pg_temp;
ALTER FUNCTION _resolve_motivo_id(TEXT) SET search_path = public, pg_temp;
ALTER FUNCTION _resolve_tipo_evento_id(TEXT) SET search_path = public, pg_temp;

-- -----------------------------------------------------------------------------
-- 3. Tablas
--
-- TRUNCATE se salta RLS: con él, cualquier rol que lo tuviera podía vaciar una tabla aunque las
-- políticas no le dejaran borrar filas. REFERENCES y TRIGGER tampoco los usa la aplicación.
-- authenticated conserva SELECT, INSERT, UPDATE y DELETE (la aplicación los usa en muchas
-- pantallas), siempre limitados por RLS. explotacion y parametrizacion mantienen sus permisos
-- más restrictivos (20261218000000).
-- anon no tenía ninguna política RLS, así que ya no podía leer ni escribir filas; se le retira
-- todo para cerrar también TRUNCATE. La pantalla de login usa nombre_explotacion().
-- -----------------------------------------------------------------------------
REVOKE TRUNCATE, REFERENCES, TRIGGER ON ALL TABLES IN SCHEMA public FROM authenticated;
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM anon;

-- -----------------------------------------------------------------------------
-- 4. Privilegios por defecto para los objetos que se creen en el futuro (rol postgres, que es
--    quien ejecuta las migraciones). Antes, toda tabla, secuencia o función nueva concedía todo
--    a anon y authenticated automáticamente.
-- -----------------------------------------------------------------------------

-- Funciones nuevas: nadie las ejecuta salvo que la migración lo conceda explícitamente.
ALTER DEFAULT PRIVILEGES FOR ROLE postgres REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE EXECUTE ON FUNCTIONS FROM anon, authenticated;

-- Tablas y secuencias nuevas: anon sin acceso; authenticated sin TRUNCATE, REFERENCES ni TRIGGER.
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON TABLES FROM anon;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE TRUNCATE, REFERENCES, TRIGGER ON TABLES FROM authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON SEQUENCES FROM anon;

-- -----------------------------------------------------------------------------
-- 5. Autoría: created_by = usuario que crea la fila, en un único sitio
--
-- DEFAULT auth.uid() en todas las columnas created_by. Toda inserción que no indique el autor lo
-- toma de la sesión: las RPC actuales y futuras y las inserciones directas de la aplicación, sin
-- modificar ninguna función ni usar triggers. Dentro de una función SECURITY DEFINER, auth.uid()
-- sigue devolviendo el usuario que llama (lo lee de la petición, no del rol que ejecuta).
-- Sin sesión (migraciones, seed, tests como administrador) queda NULL, como hasta ahora.
-- Las tablas nuevas con created_by deben declarar DEFAULT auth.uid(); el test de catálogo lo exige.
-- -----------------------------------------------------------------------------
ALTER TABLE animal             ALTER COLUMN created_by SET DEFAULT auth.uid();
ALTER TABLE ciclo_reproductivo ALTER COLUMN created_by SET DEFAULT auth.uid();
ALTER TABLE eventos            ALTER COLUMN created_by SET DEFAULT auth.uid();
ALTER TABLE instalacion        ALTER COLUMN created_by SET DEFAULT auth.uid();
ALTER TABLE lote               ALTER COLUMN created_by SET DEFAULT auth.uid();
ALTER TABLE motivos_movimiento ALTER COLUMN created_by SET DEFAULT auth.uid();
ALTER TABLE movimiento         ALTER COLUMN created_by SET DEFAULT auth.uid();
ALTER TABLE parametrizacion    ALTER COLUMN created_by SET DEFAULT auth.uid();
ALTER TABLE tipo_evento        ALTER COLUMN created_by SET DEFAULT auth.uid();
