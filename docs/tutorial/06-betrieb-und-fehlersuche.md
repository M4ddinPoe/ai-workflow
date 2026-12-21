# Kapitel 6: Betrieb, Fehlersuche und Lehren

[← Einrichtung](05-einrichtung.md) · [Übersicht](README.md)

---

## 6.1 Täglicher Gebrauch

| Ich will … | So geht's |
|---|---|
| eine Aufgabe vergeben | Issue mit klarer Beschreibung und Akzeptanzkriterien, Label `claude-queue` |
| dass es sofort losgeht (auch parallel) | Label `claude` statt `claude-queue` |
| eine Rückfrage beantworten | In Matrix mit *Antworten* auf die ❓-Nachricht. Die Bridge bestätigt mit ✅. Oder im Issue einen **neuen** Kommentar mit `@claude …` |
| an einem PR nachsteuern | Kommentar `@claude …` im PR |
| einen PR selbst prüfen, bevor gemergt wird | PR auf Draft stellen |
| bei `needs-human` weitermachen | PR ansehen; selbst korrigieren und mergen, oder schließen. Nach 3 Runden greift die Notbremse bei jedem Push erneut. |
| die Warteschlange anstoßen | Actions → Claude Queue → Run workflow |
| Workflows ändern | im Repo `ai-workflow` die Vorlage ändern, dann in die Projekt-Repos kopieren, jeweils als **Draft-PR** und selbst mergen |

**Gute Issues** sind der größte Hebel für Qualität: ein Ziel pro Issue, Akzeptanzkriterien als Liste, betroffene
Dateien oder Bildschirme nennen, sagen, was **nicht** geändert werden soll.

---

## 6.2 Fehlersuche

```mermaid
flowchart TD
    S{"Was passiert nicht?"}
    S -->|"Claude startet nicht"| A1{"Lauf unter Actions<br/>sichtbar?"}
    A1 -->|nein| A2["Label heißt nicht genau 'claude'<br/>oder Kommentar ohne '@claude'<br/>oder Kommentar nur bearbeitet"]
    A1 -->|"ja, skipped / validation skip"| A3["Workflow auf Branch ≠ main<br/>→ erst mergen"]
    A1 -->|"ja, rot"| A4["Log ansehen:<br/>gh run view ID --log-failed"]
    S -->|"Kein PR nach Claude"| B1["Claude hat Rückfragen gestellt?<br/>Oder Befehle wurden abgelehnt?<br/>→ Fortschrittskommentar lesen"]
    S -->|"Vibe startet nicht"| C1{"PR ist Draft?"}
    C1 -->|ja| C2["Ready for review"]
    C1 -->|nein| C3["Push lief als github-actions[bot]?<br/>→ persist-credentials: false prüfen"]
    S -->|"Claude Fix startet nicht"| D1["Review-Autor ≠ m4ddin-vibe-reviewer…<br/>oder Status nicht 'Changes requested'"]
    S -->|"Keine Matrix-Meldung"| E1["journalctl -u claude-matrix-bridge -f"]
    S -->|"Queue startet nichts"| F1["Altes Issue trägt noch 'claude'<br/>oder Claude-PR noch offen"]
```

| Symptom | Ursache | Lösung |
|---|---|---|
| Claude meldet, `./build.sh` oder `dotnet …` seien „nicht freigegeben“, obwohl sie in der Toolchain stehen | Befehl mit `cd`, `&&`, `;` kombiniert; jeder Teil muss einzeln erlaubt sein | Prompt verlangt einzelne Befehle (in den Vorlagen). Fehlt ein Befehl wirklich, in `allowed=…` ergänzen. |
| Claude hat umgesetzt, aber keinen PR geöffnet | Standard der Action: nur „Create PR“-Link | `gh pr create` in `--allowedTools` + Regel im Systemprompt (in den Vorlagen). Notfalls Link im Kommentar klicken. |
| Claude Fix pusht nichts, sofort `needs-human`; Log: „not confirmed to have write access“ | PR von `claude[bot]` gilt als nicht vertrauenswürdig, Build-Befehle gesperrt | `restrict_untrusted_prs` wie in den Vorlagen |
| Vibe startet erst nach „Approve and run“ | Push lief mit dem Workflow-Token | `persist-credentials: false` beim Checkout |
| `claude.yml`: `fatal: could not read Username` | Tag-Modus holt Branch vor dem eigenen Token | Schritt „Git-Zugang für die Branch-Vorbereitung“ |
| `claude.yml` rot im Schritt Toolchain, Claude startet nicht; Log: `MSB1003: Specify a project or solution file` (oder `composer.json` / Lock-Datei fehlt) | Repo hat noch kein Projekt, das Issue soll das Gerüst erst anlegen | Toolchain überspringt die Installation ohne Projektdatei (in den Vorlagen); danach Label `claude` entfernen und neu setzen |
| Claude Fix rot: Push abgelehnt, „refusing to allow a GitHub App to create or update workflow“ | Claude-App hat keine Berechtigung `workflows` | Workflow-PRs selbst umsetzen und mergen; Vibe setzt dafür `needs-human` (in den Vorlagen) |
| „Exiting due to workflow validation skip“ | Workflow-Datei im Lauf ≠ `main` | Erst mergen |
| Vibe-Job rot: `Stopped: turn_limit` | Vibe hat Schritte verbraucht: gesperrte Shell-Befehle oder großen Diff stückweise gelesen | Vorlagen: Diff im Prompt, „nur read_file“, bei Exit 3 kurzer zweiter Lauf |
| Vibe-Job rot: „Kein gültiges oder kein eindeutiges Urteil von Vibe“ | Urteilszeile nicht exakt (`APPROVED`, Text dahinter) oder widersprüchlich | Ausgabe im Log „Vibe Review ausführen“ ansehen; erkannt wird auch `**VERDICT: …**` |
| Vibe-Job rot: `Invalid keyData` | `VIBE_APP_PRIVATE_KEY` ist kein gültiger PEM-Schlüssel | `gh secret set VIBE_APP_PRIVATE_KEY --repo … < datei.pem` |
| Notbremse greift nie | Login in der Zählung falsch | `startswith("m4ddin-vibe-reviewer")` |
| Bridge: `ERROR Dev-Bot ist nicht im Raum` / `M_UNKNOWN … room of unknown version` | Raum-ID mit angehängtem `:domain` | Raum-ID exakt aus Element |
| Bridge: `WARNING Raum … ist verschluesselt` | E2E-Raum | neuen, unverschlüsselten Raum anlegen |
| Antwort aus Matrix kommt nicht an | keine *Antworten*-Funktion benutzt, falscher Absender, verschlüsselter Raum | Log nennt den Grund („Nachricht ignoriert: …“); ❌ an der Nachricht = GitHub-Kommentar fehlgeschlagen |
| Nach Matrix-Antwort startet Claude nicht | Bridge-Token gehört nicht dir (keine Schreibrechte) | PAT von deinem Konto |

**Nützliche Befehle:**

```bash
gh run list --repo M4ddinPoe/<repo> --limit 10
gh run view <run-id> --repo M4ddinPoe/<repo> --log-failed
journalctl -u claude-matrix-bridge -f
journalctl -u claude-matrix-bridge --since "1 hour ago" --no-pager
sudo systemctl restart claude-matrix-bridge
```

---

## 6.3 Woraus die heutigen Regeln entstanden sind

Fast jede ungewöhnliche Zeile in den Workflows ist die Antwort auf einen echten Fehler. Diese Tabelle ist die
Begründung, falls man sich fragt, ob man etwas „aufräumen“ kann.

| Regel heute | Problem vorher | Eingeführt |
|---|---|---|
| Login `m4ddin-vibe-reviewer` in `claude-fix.yml` und in der Rundenzählung | Der Workflow wartete auf `vibe-reviewer…`; Claude Fix lief nie, die Notbremse zählte nie | nextcloud #19, #24 |
| `gh pr create` erlaubt + Regel im Prompt | Claude öffnete keinen PR, nur einen Link | nextcloud #21 |
| `grep '^[*_ ]*VERDICT'` | Fett gedrucktes Urteil wurde nicht erkannt | nextcloud #21 |
| Toolchain auch in `claude-fix.yml` | Claude Fix konnte weder bauen noch testen | nextcloud #24 |
| Erlaubte Befehle als Output der Toolchain-Action | Repo-Variable war unsichtbar und nicht versioniert | 14.12. |
| `restrict_untrusted_prs` nur für `claude[bot]` aus | In Claudes eigenen PRs waren Build-Befehle gesperrt | nextcloud #25, LLH #8 |
| Vibe: nur `read_file`, `--max-turns 40`, Prompt sagt das | Vibe verbrauchte Schritte mit gesperrten Befehlen | nextcloud #25 |
| Vibe: Diff im Prompt, zweiter Lauf bei Exit 3 | Großer PR (96 KB Diff, 39 Dateien): `Stopped: turn_limit` | huskety #30 |
| `persist-credentials: false` | Pushes liefen als `github-actions[bot]`, Vibe brauchte „Approve and run“ | ai-workflow #4 |
| Schritt „Git-Zugang für die Branch-Vorbereitung“ | Danach scheiterte `claude.yml` beim Holen des Branches | ai-workflow #5 |
| Warteschlange `claude-queue` + PR Sync + Konflikt-Hinweis | Parallele Issues erzeugten Merge-Konflikte, Konflikt-PRs blieben liegen | ai-workflow #6 |
| Notbremse zählt nur `CHANGES_REQUESTED` | Nach „Update branch“ zählten erneute Freigaben mit | ai-workflow #6 |
| „Befehle einzeln“, `head`/`tail`/`grep`/`wc`/`ls`, `dotnet --version` | Zusammengesetzte Befehle wurden abgelehnt (LLH #18) | ai-workflow #7 |
| Vibe merged nur mit grünem `ci.yml`, rotes CI wird zu „Changes requested“ | Vibe las nur den Diff, gebaut wurde vor dem Merge nie; Branch Protection gibt es im Free-Plan für private Repos nicht | huskety #18 |
| CI-Pflicht und `wait-for-ci.sh` kommen aus `main` | Ein PR konnte `ci.yml` löschen oder das Skript ändern und so ohne CI gemergt werden | huskety #19 |
| PRs, die `.github/workflows/` ändern: nur Kommentar + `needs-human` | Vibe rief Claude Fix, der Workflow-Dateien nicht pushen darf; der Lauf scheiterte | huskety #19 |
| `dotnet new`, `dotnet tool restore` in der .NET-Toolchain | Claude musste das Projektgerüst von Hand schreiben und konnte `./build.sh` nicht vorbereiten | huskety #18 |
| Toolchain installiert Abhängigkeiten nur, wenn die Projektdatei existiert | Das Issue für das Projektgerüst scheiterte an `dotnet restore` ohne Solution | huskety #17 |
| Bridge: Thread-Antworten, Log „ignoriert, weil …“ | Antworten aus Matrix gingen stumm verloren | ai-workflow #3 |
| Unverschlüsselter Raum, Raum-ID ohne `:server` | Bridge konnte nichts lesen bzw. Raum nicht finden | 13.12. |

---

## 6.4 Pflege

| Was | Wann | Wie |
|---|---|---|
| Claude-Token | jährlich | `claude setup-token`, Secret in allen Repos ersetzen |
| Bridge-PAT | vor Ablauf | neues Token, in `/etc/claude-matrix-bridge/env` ersetzen, Bridge neu starten |
| Vibe-App-Schlüssel | bei Verdacht auf Abfluss sofort | in der App neuen Schlüssel erzeugen, alten löschen, Secret in allen Repos ersetzen |
| Vorlagen | bei jeder Änderung | erst in `ai-workflow`, dann in jedes Repo kopieren (Draft-PR) und `reference/` aktualisieren |
| Bridge | bei Änderungen an `bridge.py` | Datei nach `/opt/claude-matrix-bridge/` kopieren, Dienst neu starten; Zustand bleibt erhalten |
| Kosten | monatlich | Claude-Abo-Limits, Mistral-Verbrauch, Actions-Minuten (private Repos) |

**Notfall-Aus:** Repo → Settings → Actions → General → *Disable actions*. Oder einzelne Workflows unter
Actions → *Workflow* → `…` → *Disable workflow*. Die Bridge stoppt mit `sudo systemctl stop claude-matrix-bridge`.

[← Einrichtung](05-einrichtung.md) · [Übersicht](README.md)
