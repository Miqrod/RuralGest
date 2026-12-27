-- =============================================================================
-- Histórico de modificaciones de los datos generales del animal (PRD016, entrega A)
--
-- Cuando el usuario corrige o completa los datos generales de un animal (nombre, número de
-- hierro, crotal, raza, sexo, fecha de nacimiento), queda constancia de qué cambió, cuándo,
-- quién y por qué. Estos datos no son consecuencia de un evento: su histórico está totalmente
-- separado del historial de eventos y una modificación NO es un evento.
--
-- Cabecera + detalle (mismo esquema que eventos / evento_animales):
--   · animal_modificacion: una fila por operación de edición. La fecha, el autor y el motivo
--     son de la operación y se guardan una sola vez. Su id es el identificador común que agrupa
--     todos los campos cambiados en una misma edición.
--   · animal_modificacion_campo: una fila por campo cambiado, con su valor anterior y nuevo.
--
-- Valores en TEXT: el NULL de SQL representa el campo vacío y la interfaz conoce el tipo de cada
-- campo (la raza se guarda por su id y se muestra por su nombre). JSONB no aportaría nada aquí.
--
-- Solo se escribe desde la RPC editar_datos_animal (SECURITY DEFINER). authenticated solo puede
-- leer; nadie modifica ni borra el histórico salvo el administrador (rol postgres), igual que los
-- eventos (20261221000000).
-- =============================================================================

CREATE TABLE animal_modificacion (
  id         UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
  -- RESTRICT: borrar un animal no debe llevarse su histórico sin una decisión explícita
  -- (p. ej. la futura eliminación acotada al anular un parto tendrá que tratarlo a propósito).
  animal_id  UUID        NOT NULL REFERENCES animal(id) ON DELETE RESTRICT,
  motivo     TEXT        NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  -- Autor = usuario de la sesión (también dentro de SECURITY DEFINER). Nunca se escribe a mano.
  created_by UUID        NULL DEFAULT auth.uid()
);

-- La ficha muestra el histórico de un animal del más reciente al más antiguo.
CREATE INDEX idx_animal_modificacion_animal_fecha
  ON animal_modificacion (animal_id, created_at DESC);

CREATE TABLE animal_modificacion_campo (
  -- El detalle pertenece a su cabecera: no tiene sentido sin ella.
  modificacion_id UUID NOT NULL REFERENCES animal_modificacion(id) ON DELETE CASCADE,
  -- Lista cerrada de los campos editables (PRD016 §5.1). La fecha de nacimiento se guarda por
  -- columna: pasar de estimada a real genera dos filas en la misma modificación.
  campo           TEXT NOT NULL CHECK (campo IN (
                    'nombre', 'num_hierro', 'crotal', 'raza_id', 'sexo',
                    'fecha_nacimiento', 'fecha_nacimiento_estimada')),
  valor_anterior  TEXT NULL,
  valor_nuevo     TEXT NULL,
  -- Un campo aparece como mucho una vez por modificación.
  PRIMARY KEY (modificacion_id, campo)
);

-- Solo lectura para authenticated: la política solo cubre SELECT y se retiran los permisos de
-- escritura (los privilegios por defecto los concederían).
ALTER TABLE animal_modificacion       ENABLE ROW LEVEL SECURITY;
ALTER TABLE animal_modificacion_campo ENABLE ROW LEVEL SECURITY;

CREATE POLICY animal_modificacion_select ON animal_modificacion
  FOR SELECT TO authenticated USING (true);
CREATE POLICY animal_modificacion_campo_select ON animal_modificacion_campo
  FOR SELECT TO authenticated USING (true);

REVOKE INSERT, UPDATE, DELETE ON animal_modificacion, animal_modificacion_campo FROM authenticated;
GRANT SELECT ON animal_modificacion, animal_modificacion_campo TO authenticated;
