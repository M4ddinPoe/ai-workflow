#!/usr/bin/env bash
# Fuehrt dotnet restore nur aus, wenn es ein Restore-Ziel gibt (Solution oder Projektdatei).
# Ohne Ziel bricht dotnet restore mit MSB1003 ab. Optional: Ordner als erstes Argument.
# RESTORE_CMD erlaubt es Tests, den Befehl zu ersetzen.
set -euo pipefail

dir="${1:-.}"
restore_cmd="${RESTORE_CMD:-dotnet restore}"

shopt -s nullglob
targets=("$dir"/*.sln "$dir"/*.slnx "$dir"/*.csproj "$dir"/*.fsproj "$dir"/*.vbproj)

if [ "${#targets[@]}" -gt 0 ]; then
  cd "$dir"
  $restore_cmd
else
  echo "Noch keine Solution oder Projektdatei im Hauptordner, dotnet restore wird uebersprungen."
fi
