#!/usr/bin/env bash
# Bringt einen PR-Branch auf den Stand von main (GitHub "Update branch").
# Bei einem Merge-Konflikt bittet es Claude per @claude, ihn zu loesen; ab dem dritten
# Konflikt-Hinweis bekommt der PR das Label needs-human.
# Aufruf: sync-pr-branch.sh <PR-Nummer>; braucht GH_TOKEN (Vibe-App) und REPO.
set -euo pipefail
pr="$1"
marker="Merge-Konflikt mit main"

if gh api -X PUT "repos/$REPO/pulls/$pr/update-branch" > /dev/null 2> update-error.txt; then
  echo "PR #$pr: Branch wird aktualisiert, danach prüft Vibe erneut."
  exit 0
fi
cat update-error.txt
if ! grep -qi "conflict" update-error.txt; then
  exit 1
fi

hints=$(gh api "repos/$REPO/issues/$pr/comments?per_page=100" \
  --jq "[.[] | select(.user.login | startswith(\"m4ddin-vibe-reviewer\")) | select(.body | contains(\"$marker\"))] | length")
if [ "$hints" -ge 2 ]; then
  gh pr edit "$pr" --repo "$REPO" --add-label needs-human
  gh pr comment "$pr" --repo "$REPO" --body "$marker lässt sich nicht automatisch lösen – bitte manuell prüfen."
  exit 0
fi
gh pr comment "$pr" --repo "$REPO" --body "@claude $marker: Bitte \`git fetch origin main\` und \`git merge origin/main\` ausführen, die Konflikte lösen, die Tests laufen lassen, committen und pushen."
