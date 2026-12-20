#!/usr/bin/env bash
# Red de seguridad tras cualquier cambio (CLAUDE.md §4b): comprueba que lo ya verificado sigue en pie.
#
#   1. supabase db reset --local   (aplica todas las migraciones + seed desde cero)
#   2. ejecuta los tests pgTAP de supabase/tests/ (supabase test db)
#   3. ejecuta las evals (npm run evals)
#
# Falla (exit 1) si el reset no termina, si falla algún test pgTAP o si fallan las evals.
# (Los antiguos scripts/verify-*.sql se migraron a pgTAP y se eliminaron.)
#
# Uso: ./scripts/verify-all.sh              (con reset: BORRA los datos locales y recarga el seed)
#      ./scripts/verify-all.sh --sin-reset  (sobre la BD local tal como está)
#
# Los tests pgTAP corren en BEGIN … ROLLBACK: no dejan datos modificados.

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
