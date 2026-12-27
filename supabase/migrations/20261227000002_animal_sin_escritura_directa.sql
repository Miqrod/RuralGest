-- =============================================================================
-- animal: sin escritura directa para authenticated (PRD016, entrega A)
--
-- Hasta ahora authenticated conservaba INSERT, UPDATE y DELETE sobre animal: cualquiera con sesión
-- podía modificar por la API cualquier columna, incluidas las proyecciones que mantienen las RPC
-- (estado reproductivo, ubicación, tipo productivo, estado vital…), y borrar animales.
--
-- A partir de aquí authenticated solo puede LEER animal. Escriben exclusivamente las RPC:
--   · las operaciones ganaderas (compra, parto, cubrición, confirmación, machorra, destete,
--     cambio de tipo, reubicación, salida), todas SECURITY DEFINER (comprobado en el catálogo);
--   · la edición de datos generales, editar_datos_animal (20261227000001), que deja el cambio en
--     el histórico. identificarAnimal.ts ya la usa: era la única escritura directa de la app.
--
-- NO afecta al administrador: postgres y service_role conservan todos los permisos (correcciones
-- administrativas, anulacion_y_correcciones.md §6). La política RLS de animal no cambia: sin el
-- privilegio, sus cláusulas de escritura ya no se alcanzan.
-- =============================================================================

REVOKE INSERT, UPDATE, DELETE ON animal FROM authenticated;
