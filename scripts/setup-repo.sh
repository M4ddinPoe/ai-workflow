#!/usr/bin/env bash
# Richtet ein Repo fuer den Claude/Vibe-Workflow ein.
#
#   scripts/setup-repo.sh <owner/repo> <stack> <pfad-zum-lokalen-klon>
#
#   <stack>: php | dotnet | android | dotnet-angular (Ordner unter templates/stacks/)
#
# Was das Skript macht:
#   1. Workflows, Vibe-Prompt und die Toolchain des Stacks in den lokalen Klon kopieren
#      (auf einem neuen Branch chore/ai-workflow, ohne Commit)
#   2. Labels "claude", "claude-queue" und "needs-human" anlegen
#   3. Repo-Variable VIBE_APP_ID setzen
#   4. Fehlende Secrets abfragen und setzen (CLAUDE_CODE_OAUTH_TOKEN, MISTRAL_API_KEY, VIBE_APP_PRIVATE_KEY)
#
# Voraussetzungen: gh (angemeldet, mit Admin-Rechten auf das Repo), git.
# Werte koennen auch vorab als Umgebungsvariablen kommen:
#   VIBE_APP_ID, VIBE_KEY_FILE (Pfad zur .pem), CLAUDE_CODE_OAUTH_TOKEN, MISTRAL_API_KEY
set -euo pipefail

if [ $# -ne 3 ]; then
  sed -n '2,8p' "$0"; exit 1
fi
REPO=$1; STACK=$2; CLONE=$3
ROOT=$(cd "$(dirname "$0")/.." && pwd)
STACK_DIR="$ROOT/templates/stacks/$STACK"

[ -d "$STACK_DIR" ] || { echo "Unbekannter Stack '$STACK'. Vorhanden: $(ls "$ROOT/templates/stacks")"; exit 1; }
[ -d "$CLONE/.git" ] || { echo "$CLONE ist kein Git-Klon"; exit 1; }

echo "== 1. Dateien kopieren"
git -C "$CLONE" switch -c chore/ai-workflow 2>/dev/null || git -C "$CLONE" switch chore/ai-workflow
cp -r "$ROOT/templates/common/.github" "$CLONE/"
cp -r "$STACK_DIR/.github" "$CLONE/"
git -C "$CLONE" status --short

echo "== 2. Labels"
gh label create claude      --repo "$REPO" --color 7057ff --description "Claude soll dieses Issue umsetzen" --force
gh label create claude-queue --repo "$REPO" --color c5def5 --description "Wartet auf Claude (nacheinander)" --force
gh label create needs-human --repo "$REPO" --color b60205 --description "Claude und Vibe einigen sich nicht" --force
gh label create vibe-extra-round --repo "$REPO" --color fbca04 --description "Vibe darf trotz Notbremse noch eine Runde" --force

echo "== 3. Variable"
if [ -z "${VIBE_APP_ID:-}" ]; then read -rp "App-ID der Vibe-GitHub-App: " VIBE_APP_ID; fi
gh variable set VIBE_APP_ID --repo "$REPO" --body "$VIBE_APP_ID"

echo "== 4. Secrets"
existing=$(gh secret list --repo "$REPO" --json name --jq '.[].name')
has() { grep -qx "$1" <<< "$existing"; }

if has CLAUDE_CODE_OAUTH_TOKEN; then echo "CLAUDE_CODE_OAUTH_TOKEN vorhanden"; else
  if [ -z "${CLAUDE_CODE_OAUTH_TOKEN:-}" ]; then read -rsp "Claude-Token (claude setup-token): " CLAUDE_CODE_OAUTH_TOKEN; echo; fi
  gh secret set CLAUDE_CODE_OAUTH_TOKEN --repo "$REPO" --body "$CLAUDE_CODE_OAUTH_TOKEN"
fi
if has MISTRAL_API_KEY; then echo "MISTRAL_API_KEY vorhanden"; else
  if [ -z "${MISTRAL_API_KEY:-}" ]; then read -rsp "Mistral-API-Key: " MISTRAL_API_KEY; echo; fi
  gh secret set MISTRAL_API_KEY --repo "$REPO" --body "$MISTRAL_API_KEY"
fi
if has VIBE_APP_PRIVATE_KEY; then echo "VIBE_APP_PRIVATE_KEY vorhanden"; else
  if [ -z "${VIBE_KEY_FILE:-}" ]; then read -rp "Pfad zur .pem der Vibe-App: " VIBE_KEY_FILE; fi
  VIBE_KEY_FILE=${VIBE_KEY_FILE/#\~/$HOME}
  head -1 "$VIBE_KEY_FILE" | grep -q -- '-----BEGIN .*PRIVATE KEY-----' \
    || { echo "$VIBE_KEY_FILE ist keine PEM-Datei (erste Zeile muss -----BEGIN ... PRIVATE KEY----- sein)"; exit 1; }
  gh secret set VIBE_APP_PRIVATE_KEY --repo "$REPO" < "$VIBE_KEY_FILE"
fi

cat <<MSG

Fertig. Noch von Hand (siehe README, Kapitel "Weitere Repos einrichten"):
  - Claude-App und Vibe-App auf $REPO installieren bzw. freigeben
  - Toolchain in $CLONE/.github/actions/toolchain/action.yml pruefen (Versionen, Ordner, erlaubte Befehle)
  - Im Klon committen, pushen, PR oeffnen und mergen
  - Repo in GH_REPOS der Matrix-Bridge und im Bridge-Token freigeben, Bridge neu starten
MSG
