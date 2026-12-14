#!/usr/bin/env bash
# Red de seguridad tras cualquier cambio (CLAUDE.md §4b): comprueba que lo ya verificado sigue en pie.
#
#   1. supabase db reset --local   (aplica todas las migraciones + seed desde cero)
#   2. ejecuta los tests pgTAP de supabase/tests/ (supabase test db)
#   3. ejecuta cada scripts/verify-*.sql contra la BD local (formato anterior a pgTAP)
#   4. ejecuta las evals (npm run evals)
#
# Falla (exit 1) si:
#   · el reset no termina;
#   · falla algún test pgTAP;
#   · algún script devuelve una línea ❌;
#   · algún script no llega a su informe final ("Resultados…", sin distinguir mayúsculas), p.ej.
#     por un error de SQL;
#   · fallan las evals.
# Las líneas ⚠️ (caso omitido por falta de datos adecuados) se informan pero no hacen fallar.
#
# Uso: ./scripts/verify-all.sh              (con reset: BORRA los datos locales y recarga el seed)
#      ./scripts/verify-all.sh --sin-reset  (sobre la BD local tal como está)
#
# Los verify-*.sql deshacen todo al terminar, así que no dejan datos modificados.

set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT" || exit 1

FALLOS=0

if [[ "${1:-}" != "--sin-reset" ]]; then
  echo "▶ supabase db reset --local"
  if ! supabase db reset --local >/dev/null 2>&1; then
    echo "❌ El reset de la BD local ha fallado. Revisa: supabase db reset --local"
    exit 1
  fi
  echo "  ✓ migraciones y seed aplicados"
fi

# Tests pgTAP: cada fichero corre en BEGIN … ROLLBACK y supabase test db devuelve un código
# de salida estándar, así que basta con comprobarlo.
if ls supabase/tests/*.sql >/dev/null 2>&1; then
  echo ""
  echo "▶ supabase test db (pgTAP)"
  if supabase test db >/tmp/verify-all-pgtap.$$ 2>&1; then
    grep -E "\.sql \.\.|Files=|Result:" /tmp/verify-all-pgtap.$$ | sed "s#$ROOT/##; s/^/  /"
  else
    grep -E "\.sql \.\.|not ok|Failed|#|Files=|Result:|ERROR" /tmp/verify-all-pgtap.$$ | head -30 | sed "s#$ROOT/##; s/^/  /"
    echo "  ❌ Fallan los tests pgTAP"
    FALLOS=$((FALLOS + 1))
  fi
  rm -f /tmp/verify-all-pgtap.$$
fi

for SCRIPT in scripts/verify-*.sql; do
  echo ""
  echo "▶ $SCRIPT"
  # Los scripts terminan con RAISE EXCEPTION a propósito (para deshacer todo), así que el
  # código de salida no sirve: se analiza el texto. sed convierte los \n literales en saltos.
  SALIDA=$(supabase db query --local -f "$SCRIPT" 2>&1 | sed 's/\\n/\n/g')
  LINEAS=$(echo "$SALIDA" | grep -E "✅|❌|⚠️" | sed 's/"}}$//')

  if [[ -n "$LINEAS" ]]; then echo "$LINEAS" | sed 's/^/  /'; fi

  if echo "$SALIDA" | grep -q "❌"; then
    FALLOS=$((FALLOS + 1))
  elif ! echo "$SALIDA" | grep -qiE "resultados|⚠️"; then   # informe final: "Resultados:" o "RESULTADOS"
    # Ni informe ni aviso: el script se ha roto antes de llegar al final
    echo "  ❌ El script no ha llegado a su informe final. Salida:"
    echo "$SALIDA" | tail -5 | sed 's/^/     /'
    FALLOS=$((FALLOS + 1))
  fi
done

echo ""
echo "▶ npm run evals"
if npm run evals >/tmp/verify-all-evals.$$ 2>&1; then
  grep -E "Test Files|Tests " /tmp/verify-all-evals.$$ | sed 's/^/  /'
else
  grep -E "Test Files|Tests |FAIL|×" /tmp/verify-all-evals.$$ | head -20 | sed 's/^/  /'
  echo "  ❌ Fallan las evals"
  FALLOS=$((FALLOS + 1))
fi
rm -f /tmp/verify-all-evals.$$

echo ""
if [[ $FALLOS -gt 0 ]]; then
  echo "❌ verify-all: $FALLOS comprobación(es) con fallos"
  exit 1
fi
echo "✅ verify-all: todo en verde"
