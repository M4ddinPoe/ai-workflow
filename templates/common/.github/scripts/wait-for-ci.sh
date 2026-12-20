#!/usr/bin/env bash
# Wartet auf den CI-Lauf (Workflow ci.yml) fuer einen Commit, damit Vibe nur gruene PRs merged.
# Schreibt das Ergebnis nach $GITHUB_OUTPUT: result=success | failure | none (kein ci.yml auf dem Basis-Branch).
# Bei failure stehen Link und Ende des Logs der roten Jobs in ci-failure.md.
# Ob CI Pflicht ist, entscheidet der Basis-Branch, nicht der PR: Ein PR, der ci.yml loescht, findet
# keinen Lauf und gilt als rot. vibe-review.yml fuehrt dieses Skript deshalb auch aus dem Basis-Branch aus.
# Aufruf: wait-for-ci.sh <Commit-SHA>; braucht GH_TOKEN (mit actions: read), REPO und BASE.
set -euo pipefail
sha="$1"
workflow="${CI_WORKFLOW:-ci.yml}"
out="${GITHUB_OUTPUT:-/dev/stdout}"
attempts="${CI_FIND_ATTEMPTS:-30}"   # je 10 s: so lange darf der CI-Lauf brauchen, um zu erscheinen

base="${BASE:-main}"

# "none" nur, wenn Git sauber antwortet und die Datei auf dem Basis-Branch nachweislich fehlt.
# Fehlt origin/$base oder scheitert Git, bricht das Skript ab: kein Ergebnis gilt als nicht gruen.
if ! git rev-parse --verify --quiet "origin/$base^{commit}" > /dev/null; then
  echo "origin/$base ist nicht verfuegbar, CI-Pflicht kann nicht geprueft werden." >&2
  exit 1
fi
# Zuweisung statt $(...) im Test: nur so bricht set -e ab, wenn git ls-tree scheitert.
listed=$(git ls-tree --name-only "origin/$base" -- ".github/workflows/$workflow")
if [ -z "$listed" ]; then
  echo "Kein $workflow auf $base, es gibt nichts abzuwarten."
  echo "result=none" >> "$out"
  exit 0
fi

run_id=""
for _ in $(seq 1 "$attempts"); do
  run_id=$(gh run list --repo "$REPO" --workflow "$workflow" --commit "$sha" --limit 1 \
    --json databaseId --jq '.[0].databaseId // empty')
  [ -n "$run_id" ] && break
  sleep 10
done

if [ -z "$run_id" ]; then
  echo "Kein CI-Lauf fuer $sha gefunden."
  echo "Fuer Commit $sha wurde kein CI-Lauf ($workflow) gefunden." > ci-failure.md
  echo "result=failure" >> "$out"
  exit 0
fi

echo "Warte auf CI-Lauf $run_id ..."
if gh run watch "$run_id" --repo "$REPO" --exit-status --interval 30 > /dev/null; then
  echo "CI ist gruen."
  echo "result=success" >> "$out"
  exit 0
fi

url=$(gh run view "$run_id" --repo "$REPO" --json url --jq .url)
echo "CI ist fehlgeschlagen: $url"
{
  echo "CI-Lauf fehlgeschlagen: $url"
  echo
  echo "Ende des Logs der fehlgeschlagenen Schritte:"
  echo
  echo "~~~"
  gh run view "$run_id" --repo "$REPO" --log-failed | tail -n 80 || true
  echo "~~~"
} > ci-failure.md
echo "result=failure" >> "$out"
