#!/usr/bin/env bash
# Test fuer restore-if-possible.sh: Restore laeuft bei sln, slnx und csproj, sonst wird uebersprungen.
set -euo pipefail

script="$(dirname "$(readlink -f "$0")")/restore-if-possible.sh"
export RESTORE_CMD="echo RESTORED"
failed=0

check() { # name, Datei (oder leer), erwartet (RESTORED|SKIPPED)
  local tmp out actual
  tmp="$(mktemp -d)"
  if [ -n "$2" ]; then touch "$tmp/$2"; fi
  out="$(bash "$script" "$tmp")"
  rm -rf "$tmp"
  if [[ "$out" == *RESTORED* ]]; then actual=RESTORED; else actual=SKIPPED; fi
  if [ "$actual" != "$3" ]; then
    echo "FAIL $1: erwartet $3, war $actual"
    failed=1
  else
    echo "ok   $1"
  fi
}

check "leer_ueberspringt" "" SKIPPED
check "sln_restore" "App.sln" RESTORED
check "slnx_restore" "App.slnx" RESTORED
check "csproj_ohne_solution_restore" "App.csproj" RESTORED

exit "$failed"
