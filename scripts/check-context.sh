#!/usr/bin/env bash
# Revisión previa a cualquier cambio (CLAUDE.md §4b).
#
# Reúne en una sola salida todo lo que el proyecto ya sabe sobre uno o varios términos
# (tabla, columna, función, concepto…), para no contradecir ni sobrescribir decisiones o
# cambios anteriores:
#   1. funciones SQL cuya versión VIGENTE menciona el término (ignora las eliminadas después);
#   2. migraciones que tocan su estructura (tablas, restricciones, índices, triggers, tipos);
#   3. memoria del proyecto (decisions, deferred, mistakes, patterns), con el apartado;
#   4. documentación permanente y pendiente;
#   5. evals, tests y scripts de verificación contra la BD;
#   6. código de la aplicación.
#
# Uso: ./scripts/check-context.sh <término> [término…]
# Ej:  ./scripts/check-context.sh fecha_inicio ciclo_reproductivo
#
# La búsqueda no distingue mayúsculas y usa el término literal (no expresión regular).

set -uo pipefail

if [[ $# -eq 0 ]]; then
  echo "Uso: $0 <término> [término…]"
  echo "Ej:  $0 fecha_inicio ciclo_reproductivo"
  exit 1
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MIG="$ROOT/supabase/migrations"
MEM="$ROOT/documentacion/agentes/claude/memory"
MAX=25   # máximo de líneas por apartado, para que la salida siga siendo legible

titulo() { printf '\n── %s\n' "$1"; }
limitar() { head -n "$MAX"; }

# Nombres de todas las funciones SQL definidas alguna vez (sin las auxiliares _privadas)
FUNCIONES=$(grep -ohE "CREATE OR REPLACE FUNCTION [a-zA-Z0-9_]+" "$MIG"/*.sql | awk '{print $5}' | grep -v '^_' | sort -u)

# Cuerpo de la función $1 dentro del fichero $2 (desde CREATE OR REPLACE hasta el cierre $$;)
cuerpo_funcion() {
  awk -v n="$1" '
    $0 ~ "CREATE OR REPLACE FUNCTION " n "[[:space:]]*\\(" { f = 1 }
    f { print }
    f && /^\$\$;/ { exit }
  ' "$2"
}

for TERMINO in "$@"; do
  printf '\n════════ %s ════════\n' "$TERMINO"

  # ── 1. Funciones SQL vigentes que mencionan el término ──────────────────────
  titulo "1. Funciones SQL (versión vigente) que lo mencionan"
  encontradas=0
  for F in $FUNCIONES; do
    ULTIMA=$(grep -lE "CREATE OR REPLACE FUNCTION ${F}[[:space:]]*\(" "$MIG"/*.sql | sort | tail -1)
    # Si una migración posterior la elimina, ya no está vigente
    BORRADA=$(grep -lE "DROP FUNCTION (IF EXISTS )?${F}[[:space:]]*\(" "$MIG"/*.sql 2>/dev/null | sort | tail -1)
    if [[ -n "$BORRADA" && "$BORRADA" > "$ULTIMA" ]]; then continue; fi
    N=$(cuerpo_funcion "$F" "$ULTIMA" | grep -ciF -- "$TERMINO" || true)
    if [[ "$N" -gt 0 ]]; then
      printf '  %-36s %3s menciones · vigente en %s\n' "$F" "$N" "$(basename "$ULTIMA")"
      encontradas=1
    fi
  done
  [[ $encontradas -eq 0 ]] && echo "  (ninguna)"
  echo "  → Antes de redefinir una función: ./scripts/check-rpc.sh <función>"

  # ── 2. Estructura en migraciones ────────────────────────────────────────────
  titulo "2. Migraciones que tocan su estructura"
  grep -niF -- "$TERMINO" "$MIG"/*.sql \
    | grep -iE "CREATE TABLE|ALTER TABLE|ADD COLUMN|DROP COLUMN|CONSTRAINT|CHECK|UNIQUE|INDEX|TRIGGER|POLICY|CREATE TYPE|ALTER TYPE|REFERENCES" \
    | sed "s#^$MIG/##" | cut -c1-170 | limitar
  echo "  (lista limitada a $MAX líneas)"

  # ── 3. Memoria del proyecto ─────────────────────────────────────────────────
  titulo "3. Memoria del proyecto (fichero › apartado)"
  for M in decisions deferred mistakes patterns; do
    [[ -f "$MEM/$M.md" ]] || continue
    awk -v t="$TERMINO" -v fich="$M.md" '
      /^##+ / { h = $0 }
      index(tolower($0), tolower(t)) > 0 { print "  " fich " › " (h == "" ? "(inicio)" : h) }
    ' "$MEM/$M.md" | uniq
  done | limitar

  # ── 4. Documentación ────────────────────────────────────────────────────────
  titulo "4. Documentación (fichero: menciones)"
  grep -rciF -- "$TERMINO" "$ROOT/documentacion/base_conocimiento" "$ROOT/documentacion/flujos" \
       "$ROOT/documentacion/pending_documentation.md" "$ROOT/CLAUDE.md" 2>/dev/null \
    | grep -v ':0$' | sed "s#^$ROOT/##" | sort -t: -k2 -nr | limitar

  # ── 5. Evals, tests y verificación contra la BD ─────────────────────────────
  titulo "5. Evals, tests y scripts de verificación"
  grep -rliF -- "$TERMINO" "$ROOT/evals" "$ROOT/tests" "$ROOT"/scripts/verify-*.sql 2>/dev/null \
    | sed "s#^$ROOT/#  #" | limitar

  # ── 6. Código de la aplicación ──────────────────────────────────────────────
  titulo "6. Código (fichero: menciones)"
  grep -rciF --include='*.ts' --include='*.tsx' -- "$TERMINO" "$ROOT/modules" "$ROOT/app" "$ROOT/lib" "$ROOT/components" 2>/dev/null \
    | grep -v ':0$' | sed "s#^$ROOT/#  #" | sort -t: -k2 -nr | limitar
done

echo ""
