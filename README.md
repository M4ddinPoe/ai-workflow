# AI Workflow: Claude, Vibe und Matrix

Dieses Repo beschreibt und enthält alles, damit Claude in meinen GitHub-Repos Issues selbstständig umsetzt,
Vibe die Pull Requests prüft und ich über Matrix Bescheid bekomme und Rückfragen beantworten kann.

> **Ausführliches Tutorial** mit Diagrammen, Rechte-Übersicht und Begründungen: [docs/tutorial/](docs/tutorial/README.md).

Stand: 14.12.2026. Im Einsatz in `nextcloud_household_account_book` (PHP + Vue) und `LanguageLearningHub` (.NET 9 + Avalonia).

## Inhalt

1. [Überblick](#1-überblick)
2. [Ordnerstruktur](#2-ordnerstruktur)
3. [Einmalige Einrichtung](#3-einmalige-einrichtung)
4. [Die Dateien im Detail](#4-die-dateien-im-detail)
5. [Weitere Repos einrichten](#5-weitere-repos-einrichten)
6. [Neuen Stack (Toolchain) hinzufügen](#6-neuen-stack-toolchain-hinzufügen)
7. [Täglicher Gebrauch](#7-täglicher-gebrauch)
8. [Fehlersuche](#8-fehlersuche)
9. [Kosten](#9-kosten)
10. [Beispiele](#10-beispiele)

---

## 1. Überblick

### Ablauf

```
Ich lege Issues an und setze das Label "claude-queue"
        │
        ▼
Claude Queue gibt dem ältesten Issue das Label "claude", sobald Claude frei ist
(kein Issue mit "claude", kein offener PR von Claude). "claude" direkt setzen startet sofort.
        │
        ▼
Claude (GitHub Action "Claude") liest das Issue
        │
        ├── Infos fehlen? ──► Kommentar mit "### Rückfragen"
        │                          │
        │                          ▼
        │                 Matrix-Bridge schickt die Fragen in den Matrix-Raum
        │                          │
        │                 Ich antworte in Matrix (Antworten-Funktion)
        │                          │
        │                 Bridge schreibt "@claude Antwort …" ins Issue ──► Claude startet erneut
        │
        ▼
Claude setzt um, testet, pusht Branch claude/issue-N-… und öffnet selbst einen PR ("Closes #N")
        │
        ▼
Vibe Review (Mistral) prüft den PR
        │
        ├── Branch hinter main ──► "Update branch", dann prüft Vibe erneut
        │       └── Merge-Konflikt ──► "@claude Merge-Konflikt mit main" ──► Claude löst ihn und pusht
        │
        ├── PR ändert .github/workflows/ ──► nur Kommentar + Label needs-human, du mergst selbst
        │
        ├── CI nicht grün ──► Review "Changes requested" mit Log-Ende ──► Claude Fix (wie CHANGES)
        │
        ├── APPROVE ──► Vibe gibt frei und mergt (Squash, Branch wird gelöscht)
        │                   └──► Matrix: "✅ PR gemerged" ──► Claude Queue startet das nächste Issue
        │
        └── CHANGES ──► Review "Changes requested" mit "@claude …"
                            │
                            ▼
                   Claude Fix setzt die Punkte um und pusht ──► Vibe prüft erneut
                            │
                            ├── Claude ändert nichts (Einwand/Fehler) ──► Label needs-human
                            └── 3. Vibe-Runde erreicht ─────────────────► Label needs-human
                                                                              │
                                                                              ▼
                                                     Matrix: "⚠️ Claude und Vibe einigen sich nicht"
```

Wird ein PR ohne Merge geschlossen, kommt in Matrix „🚫 PR ohne Merge geschlossen“.

### Bausteine

| Baustein | Läuft wo | Aufgabe |
|---|---|---|
| `claude.yml` | GitHub Actions | Claude setzt Issues um und beantwortet `@claude`-Kommentare |
| `claude-fix.yml` | GitHub Actions | Claude arbeitet Vibe-Reviews ab |
| `vibe-review.yml` + `vibe-review-prompt.md` | GitHub Actions | Vibe prüft PRs, gibt frei und mergt oder fordert Änderungen an |
| `.github/actions/toolchain` | GitHub Actions | Installiert die Toolchain des Projekts (PHP, .NET, …), damit Claude bauen und testen kann |
| Claude GitHub App | GitHub | Liefert das Token, unter dem Claude als `claude[bot]` kommentiert, pusht und PRs öffnet |
| Vibe GitHub App (`m4ddin-vibe-reviewer`) | GitHub | Liefert das Token, unter dem Vibe reviewt und mergt |
| Matrix-Bridge (`bridge.py`) | Raspberry Pi (systemd) | Fragt GitHub jede Minute ab, schickt Meldungen nach Matrix und Antworten zurück nach GitHub |
| Dev-Bot | Matrix-Server | Matrix-Benutzer, unter dem die Bridge schreibt |

Die Bridge baut nur ausgehende Verbindungen auf. Auf dem Pi muss kein Port offen sein.

---

## 2. Ordnerstruktur

```
README.md                         diese Anleitung
templates/
  common/.github/                 für jedes Repo gleich
    workflows/claude.yml
    workflows/claude-fix.yml
    workflows/vibe-review.yml
    workflows/claude-queue.yml    Warteschlange: Issues nacheinander abarbeiten
    workflows/claude-pr-sync.yml  PRs von Claude nach Änderungen an main aktualisieren
    scripts/sync-pr-branch.sh     Branch aktualisieren, bei Konflikt Claude fragen
    scripts/wait-for-ci.sh        Vibe wartet vor dem Merge auf ci.yml
    vibe-review-prompt.md
  stacks/<stack>/                 je Toolchain eine Variante
    .github/actions/toolchain/action.yml   Toolchain und erlaubte Befehle für Claude
    .github/workflows/ci.yml               Build und Tests je PR (bisher: dotnet)
    (vorhanden: php, dotnet, android, dotnet-angular)
scripts/
  setup-repo.sh                   richtet ein weiteres Repo ein (Kapitel 5)
matrix-bridge/
  bridge.py                       die Bridge
  requirements.txt
  env.example                     Vorlage für /etc/claude-matrix-bridge/env
  claude-matrix-bridge.service    systemd-Unit
docs/tutorial/                    ausführliches Tutorial (Kapitel 1–6)
reference/
  nextcloud_household_account_book/.github/   eingerichtetes Repo: PHP + Node
  LanguageLearningHub/.github/                eingerichtetes Repo: .NET 9 mit global.json
```

`reference/` zeigt zwei fertig eingerichtete Repos, siehe Kapitel 10. Die Workflow-Dateien sind dort identisch mit `templates/common/`, nur die Toolchain unterscheidet sich.

---

## 3. Einmalige Einrichtung

Diese Schritte sind nur einmal nötig, nicht pro Repo.

### 3.1 Claude-Token

Claude läuft über dein Claude-Abo (Pro/Max), nicht über API-Guthaben.

1. Auf einem Rechner mit installiertem Claude Code: `claude setup-token`
2. Im Browser anmelden. Das ausgegebene Token (`sk-ant-oat01-…`) ist ein Jahr gültig.
3. Es kommt in jedem Repo als Secret `CLAUDE_CODE_OAUTH_TOKEN` an (macht `setup-repo.sh`).
   Das Token sicher ablegen (Passwortmanager), es wird für jedes neue Repo gebraucht.

Nach einem Jahr: neues Token erzeugen und in allen Repos das Secret ersetzen.

### 3.2 Claude GitHub App

<https://github.com/apps/claude> → **Install/Configure** → dein Konto → *Only select repositories* → Repos auswählen.

Ohne die App bekommt die Action kein Token, und Claude kann nicht pushen und keine PRs öffnen.
Weil Claude mit dem App-Token arbeitet, startet ein von Claude geöffneter PR automatisch Vibe Review.
Ein PR, der mit dem Standard-`GITHUB_TOKEN` geöffnet wird, würde das nicht tun.

### 3.3 Vibe GitHub App

Bereits vorhanden als `m4ddin-vibe-reviewer`. Zum Nachschlagen oder Neuanlegen:

1. GitHub → Settings → Developer settings → GitHub Apps → **New GitHub App**
2. Name: `m4ddin-vibe-reviewer`, Homepage-URL beliebig, **Webhook: Active aus**
3. Repository permissions:
   - Contents: **Read and write** (zum Mergen)
   - Pull requests: **Read and write** (Reviews, Merge)
   - Issues: **Read and write** (Label `needs-human`, Kommentare)
   - Metadata: Read-only (automatisch)
4. *Where can this GitHub App be installed?* → Only on this account → **Create**
5. **App ID** notieren. Sie kommt als Repo-Variable `VIBE_APP_ID` in jedes Repo.
6. **Generate a private key**: Die `.pem` herunterladen und sicher ablegen. Sie kommt als Secret `VIBE_APP_PRIVATE_KEY` in jedes Repo.
7. **Install App** → dein Konto → Repos auswählen.

Der Login der App lautet `m4ddin-vibe-reviewer[bot]`. Er steht fest in `claude-fix.yml` und `vibe-review.yml`.
Heißt die App anders, müssen beide Dateien angepasst werden.

### 3.4 Mistral-API-Key für Vibe

Auf <https://console.mistral.ai> einen API-Key anlegen. Er kommt als Secret `MISTRAL_API_KEY` in jedes Repo.

### 3.5 Matrix: Dev-Bot und Raum

**Bot-Benutzer:** Der Benutzer `dev-bot` existiert bereits. Für die Bridge brauchst du sein eigenes Access-Token,
nicht das Admin- oder Registrierungs-Token. So holst du es:

```bash
curl -s -X POST https://matrix.maddin.blog/_matrix/client/v3/login \
  -H 'Content-Type: application/json' \
  -d '{"type":"m.login.password",
       "identifier":{"type":"m.id.user","user":"dev-bot"},
       "password":"PASSWORT_VON_DEV_BOT",
       "initial_device_display_name":"claude-matrix-bridge"}'
```

Aus der Antwort `access_token` übernehmen. Das Token gilt, bis das Gerät abgemeldet wird.
`user_id` aus der Antwort ist der Wert für `MATRIX_USER`.

**Raum:** Der Raum muss **unverschlüsselt** sein. Die Bridge kann keine Ende-zu-Ende-Verschlüsselung.
In einem verschlüsselten Raum sieht sie deine Antworten nur als verschlüsselte Ereignisse und kann sie nicht lesen.
Verschlüsselung lässt sich nachträglich nicht abschalten, also gleich richtig anlegen:

1. In Element: Raum erstellen → *Ende-zu-Ende-Verschlüsselung aktivieren* **ausschalten**
2. `dev-bot` einladen. Den Beitritt erledigt die Bridge beim Start selbst.
3. Raum-ID kopieren: Raumname → *Einstellungen* → *Erweitert* → *Interne Raum-ID*

Die Raum-ID **genau so** übernehmen, wie Element sie anzeigt. Ab Raumversion 12 hat sie keinen `:server`-Teil mehr
(z. B. `!KhfD_qYibNptWl2n339PbO07CdG1UuGrbSdjPvH7huk`). Mit angehängtem `:matrix.maddin.blog` ist es eine andere,
unbekannte ID.

### 3.6 GitHub-Token für die Bridge

Die Bridge liest Ereignisse und Kommentare und postet deine Antworten als Kommentar.
Dafür ein **Fine-grained Personal Access Token** von deinem Konto:

GitHub → Settings → Developer settings → Personal access tokens → Fine-grained tokens → **Generate new token**

- Repository access: *Only select repositories* → alle Repos mit dem Workflow
- Repository permissions: **Issues: Read and write**, **Pull requests: Read-only**, Metadata: Read-only
- Ablaufdatum nach Wahl. Vor dem Ablauf erneuern und in der env-Datei der Bridge ersetzen.

Die Antworten erscheinen auf GitHub als deine Kommentare. Das ist gewollt: Nur Kommentare von jemandem mit
Schreibrechten starten Claude.

### 3.7 Matrix-Bridge auf dem Pi installieren

```bash
# Dateien aus matrix-bridge/ auf den Pi kopieren, dann dort:
sudo apt install -y python3-venv
sudo mkdir -p /opt/claude-matrix-bridge /etc/claude-matrix-bridge
sudo cp bridge.py requirements.txt /opt/claude-matrix-bridge/
sudo python3 -m venv /opt/claude-matrix-bridge/venv
sudo /opt/claude-matrix-bridge/venv/bin/pip install -r /opt/claude-matrix-bridge/requirements.txt

sudo cp env.example /etc/claude-matrix-bridge/env
sudo chmod 600 /etc/claude-matrix-bridge/env
sudo nano /etc/claude-matrix-bridge/env      # Werte eintragen, siehe unten

sudo cp claude-matrix-bridge.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now claude-matrix-bridge
journalctl -u claude-matrix-bridge -f        # Log ansehen
```

Die Werte in `/etc/claude-matrix-bridge/env`:

| Variable | Wert |
|---|---|
| `GH_TOKEN` | Token aus 3.6 |
| `GH_OWNER` | `M4ddinPoe` |
| `GH_REPOS` | Repos, durch Leerzeichen getrennt, z. B. `"nextcloud_household_account_book LanguageLearningHub"` |
| `CLAUDE_LOGIN` | `claude[bot]` |
| `NEEDS_HUMAN_LABEL` | `needs-human` |
| `QUESTION_MARKER` | `"### Rückfragen"` |
| `POLL_SECONDS` | `60` |
| `MATRIX_HS` | `https://matrix.maddin.blog` |
| `MATRIX_USER` | `user_id` aus dem Login in 3.5, z. B. `@dev-bot:…` |
| `MATRIX_TOKEN` | Access-Token von Dev-Bot aus 3.5 |
| `MATRIX_ROOM` | Raum-ID aus 3.5, ohne Domain-Anhang |
| `MATRIX_OWNER` | deine Matrix-ID. Nur deine Antworten werden weitergeleitet. |

Ein gesunder Start sieht im Log so aus:

```
INFO Bridge laeuft fuer nextcloud_household_account_book, LanguageLearningHub
```

Steht davor `ERROR Dev-Bot ist nicht im Raum` oder `WARNING Raum … ist verschluesselt`, siehe Kapitel 8.

**Update der Bridge:** neue `bridge.py` nach `/opt/claude-matrix-bridge/` kopieren, dann `sudo systemctl restart claude-matrix-bridge`.
Der Zustand (bis wohin gemeldet wurde) liegt in `/var/lib/claude-matrix-bridge/state.json` und bleibt erhalten.

**Test:** In einem Repo ein Test-Issue anlegen und das Label `needs-human` setzen. Innerhalb einer Minute
muss „⚠️ Claude und Vibe einigen sich nicht…“ im Raum stehen, im Log `1 neue Meldung(en)` und `Gesendet: …`.
Danach Label und Issue wieder entfernen. Das startet weder Claude noch Vibe.

---

## 4. Die Dateien im Detail

### 4.1 `claude.yml` – Claude setzt Issues um

**Auslöser:**
- Label `claude` an einem Issue (von dir gesetzt oder von der Warteschlange, siehe 4.7)
- `@claude` in einem Issue- oder PR-Kommentar oder in einem Review von einem Menschen.
  Reviews von Bots (Vibe) übernimmt `claude-fix.yml`.

**Ablauf:** Checkout → Toolchain (`./.github/actions/toolchain`) → `anthropics/claude-code-action@v1`.

Wichtige Einstellungen in `claude_args`:
- `--max-turns 60`: Obergrenze für die Schritte eines Laufs.
- `--allowedTools`: `gh pr create`/`gh pr list` (damit Claude den PR selbst öffnet) plus die Build- und Testbefehle,
  die die Toolchain-Action als Output `allowed-tools` liefert.
- `--append-system-prompt`: zwei Regeln.
  1. Fehlen Infos, implementiert Claude nichts und schreibt einen Abschnitt `### Rückfragen`. Das ist das Signal für die Matrix-Bridge.
  2. Nach der Umsetzung öffnet Claude selbst einen PR mit `Closes #N`. Ohne diese Regel postet die Action nur einen „Create PR“-Link.

- `allowed_bots: "m4ddin-vibe-reviewer[bot]"`: Die Vibe-App setzt das Label aus der Warteschlange und bittet bei
  Merge-Konflikten per `@claude` um eine Lösung. Ohne diese Zeile lehnt die Action beides ab.
- `fetch-depth: 0` und `git fetch`/`git merge` in `--allowedTools`: damit Claude `main` in seinen Branch mergen kann.
- `restrict_untrusted_prs`: Die Action behandelt PR-Autoren ohne bestätigte Schreibrechte als „nicht vertrauenswürdig“ und
  sperrt dann Build- und Testbefehle (`dotnet`, `npm`, `composer`, …), auch wenn sie erlaubt sind. Das trifft auch
  `claude[bot]` selbst, weil Claude seine PRs öffnet. Die Sperre wird deshalb nur für PRs von `claude[bot]` abgeschaltet,
  für alle anderen Autoren bleibt sie aktiv.

Claude liest zusätzlich die `CLAUDE.md` im Repo. Projektregeln (Branch-Namen, Prüfskripte wie `./verify.sh`) gehören dort hinein.

Hinweis: Die Action bekommt ihr App-Token nur, wenn die laufende Workflow-Datei der auf `main` entspricht. Sonst wird der Lauf
übersprungen („Exiting due to workflow validation skip“ im Log). Änderungen an den Claude-Workflows wirken also erst nach dem Merge.

### 4.2 `claude-fix.yml` – Claude arbeitet Reviews ab

**Auslöser:** ein Review mit Status *Changes requested* von `m4ddin-vibe-reviewer[bot]`.

**Ablauf:** Checkout des PR-Branchs → Toolchain → Claude bekommt den Review-Text als Auftrag, setzt die Punkte um,
testet, committet und pusht. Den Push sieht Vibe Review als neue Runde.

- `allowed_bots: "m4ddin-vibe-reviewer[bot]"`: Ohne diese Zeile lehnt die Action einen Bot als Auslöser ab.
- `restrict_untrusted_prs`: wie in 4.1, sonst kann Claude in seinen eigenen PRs nicht bauen und testen.
- Claude darf `gh pr comment` nutzen und erklärt damit, was es geändert hat oder warum es einen Punkt nicht umsetzt.
- Letzter Schritt *Ohne neuen Commit an Mensch übergeben*: Hat Claude nichts gepusht (weil es einen Punkt für falsch hält
  oder ein Fehler auftrat), würde Vibe nie neu starten. Der Schritt setzt dann `needs-human` und kommentiert.

### 4.3 `vibe-review.yml` und `vibe-review-prompt.md` – Vibe prüft

**Auslöser:** PR geöffnet, neuer Push, wieder geöffnet, *Ready for review* oder Label `vibe-extra-round` gesetzt
(andere Labels starten nichts). **Entwürfe (Draft) werden übersprungen.**

Ablauf:
1. Token der Vibe-App erzeugen (`VIBE_APP_ID`, `VIBE_APP_PRIVATE_KEY`).
2. **Notbremse:** Reviews „Changes requested“ von `m4ddin-vibe-reviewer…` seit dessen letzter Freigabe zählen. Bei 3 oder mehr:
   Label `needs-human`, Kommentar, Abbruch. Freigaben zählen nicht mit, weil ein aktualisierter Branch erneut geprüft wird;
   ein bereits freigegebener PR löst die Notbremse beim Aktualisieren also nicht aus.
   **Extra-Runde:** Trägt der PR das Label `vibe-extra-round`, greift die Notbremse nicht. Vibe entfernt `needs-human`,
   prüft noch einmal und entfernt `vibe-extra-round`, sobald ein Ergebnis gepostet ist (ohne gültiges Urteil bleibt es stehen). Jede weitere Runde braucht das Label erneut.
3. **Branch aktualisieren:** Liegt der PR hinter `main`, ruft Vibe „Update branch“ auf und beendet den Lauf. Der neue
   Stand startet einen neuen Lauf, Vibe prüft also immer gegen das aktuelle `main`. Bei einem Merge-Konflikt siehe 4.7.
4. Diff nach `.vibe-review/pr.diff` schreiben.
   Zusätzlich `.vibe-review/files.txt` mit der Übersicht der geänderten Dateien. Beides kommt zusammen mit
   `vibe-review-prompt.md` in `.vibe-review/prompt.md`: Vibe muss den Diff nicht erst lesen (`read_file` liefert
   höchstens 64 KB je Aufruf, große PRs kosteten sonst zu viele Schritte). Diffs über 300 KB bleiben draußen, dann liest Vibe `pr.diff` selbst.
5. Vibe (`mistral-vibe`) mit `--prompt-file .vibe-review/prompt.md` ausführen, höchstens 40 Schritte. Vibe darf nur
   `read_file` nutzen. Der Prompt sagt das ausdrücklich, weil jeder Versuch mit einem gesperrten Shell-Befehl einen Schritt kostet.
   Endet Vibe trotzdem am Schrittlimit (`Stopped: turn_limit`, Exit 3) ohne Urteil, folgt ein zweiter Lauf mit höchstens
   5 Schritten, der nur anhand des Diffs im Prompt urteilt.
6. **Auf CI warten** (`.github/scripts/wait-for-ci.sh`): Liegt `.github/workflows/ci.yml` auf `main`, wartet Vibe auf
   dessen Lauf für den PR-Head. Branch Protection mit Pflicht-Checks gibt es für private Repos im Free-Plan nicht, deshalb
   ist das die einzige Sperre vor dem Merge. Der Job braucht dafür `actions: read` und liest mit `github.token`.
   Ob CI Pflicht ist, entscheidet `main`, nicht der PR: Ein PR, der `ci.yml` löscht, findet keinen Lauf und gilt als rot.
   Das Skript selbst holt Vibe aus `main` (`git show origin/$BASE:…`), damit ein PR sein Ergebnis nicht selbst setzen kann.
   Die Workflow-Dateien kann Claude ohnehin nicht ändern. `none` (kein CI nötig) gibt es nur, wenn Git sauber antwortet
   und `ci.yml` auf `main` fehlt; ein Git-Fehler oder ein fehlendes `origin/main` liefert kein Ergebnis.
   Vorher stellt Vibe fest, ob der PR `.github/workflows/` ändert, damit das auch bei gescheitertem Warten bekannt ist.
   Scheitert dabei `git diff`, bricht der Lauf ab, ohne zu mergen.
7. Urteil auswerten. Dieser Schritt läuft auch, wenn das Warten auf CI gescheitert ist (kein Ergebnis gilt als nicht
   grün), aber nur nach einem erfolgreichen Vibe-Lauf, also nicht nach der Notbremse. Die erste Zeile lautet
   `VERDICT: APPROVE` oder `VERDICT: CHANGES`, auch mit Markdown-Fettdruck. Jede Zeile, die mit `VERDICT` beginnt, muss
   exakt so lauten, und alle müssen übereinstimmen. `APPROVED`, Text dahinter oder widersprüchliche Urteile gelten als
   kein Urteil. Zeilen davor (z. B. „Tool call denied …“) stören nicht.
   - PR ändert `.github/workflows/`: nur ein Review-Kommentar mit Urteil und CI-Ergebnis, dazu Label `needs-human`.
     Kein Merge und kein `@claude`, weil Claude dort nicht pushen kann (der Claude-App fehlt die Berechtigung `workflows`).
   - CI nicht grün (rot, kein Lauf gefunden, kein Ergebnis): Review „request changes“ mit Link und Ende des Logs,
     unabhängig vom Urteil. Das startet `claude-fix.yml` und zählt für die Notbremse.
   - APPROVE: Review „approve“ und `gh pr merge --squash --auto --delete-branch`. Scheitert der Merge, weil sich `main`
     inzwischen geändert hat, aktualisiert Vibe den Branch und prüft erneut.
   - CHANGES: Review „request changes“, Text beginnt mit `@claude bitte folgende Punkte…`.
   - Kein Urteil erkannt: Der Job schlägt fehl, es wird kein Review gepostet.

**Achtung:** Vibe mergt freigegebene PRs sofort. PRs, die du selbst erst prüfen willst (z. B. Änderungen an den Workflows),
als **Draft** öffnen und erst auf *Ready for review* stellen, wenn du einverstanden bist.

Den Prüfumfang steuerst du in `vibe-review-prompt.md`.

### 4.4 `.github/actions/toolchain/action.yml` – Toolchain je Stack

Eine kleine Composite Action, die `claude.yml` und `claude-fix.yml` gemeinsam nutzen. Sie installiert die Toolchain und
liefert als Output `allowed-tools` die Befehle, die Claude ausführen darf (erster Schritt `id: tools` in der Datei).
Damit unterscheidet sich zwischen den Repos nur diese eine Datei; die drei Workflows sind überall identisch.

| Stack | Inhalt der Toolchain | Erlaubte Befehle |
|---|---|---|
| `php` | PHP 8.3, Composer, `composer install` (Node optional einkommentieren) | `Bash(composer *),Bash(./vendor/bin/phpunit *),Bash(php *)` |
| `dotnet` | .NET 10 (oder Version aus `global.json`), `dotnet restore`, `dotnet tool restore` | `Bash(dotnet new *),Bash(dotnet restore *),Bash(dotnet tool restore),Bash(dotnet build *),Bash(dotnet test *),Bash(dotnet format *)` |
| `android` | Java 17 (Temurin), Gradle; Android SDK ist auf dem Runner vorinstalliert | `Bash(./gradlew *)` |
| `dotnet-angular` | .NET 10 + Node 22, `npm ci` im Ordner `frontend` | .NET-Befehle plus `Bash(npm ci *),Bash(npm test *),Bash(npm run *),Bash(npx ng *)` |

Fehlt die Projektdatei noch (Solution oder `.csproj`, `composer.json`, `frontend/package-lock.json`), etwa beim ersten Issue, das das
Projektgerüst anlegt, richtet die Toolchain nur die Werkzeuge ein und überspringt die Installation der Abhängigkeiten.
Sonst bräche sie ab und Claude würde gar nicht starten. Für .NET steckt die Prüfung in
`.github/scripts/restore-if-possible.sh`, ihr Test in `restore-if-possible.test.sh` daneben.

Für `dotnet` liegt außerdem `.github/workflows/ci.yml` bei: Restore, Build und Tests auf Linux, übersprungen ohne
Projektdatei. Andere Stacks haben noch keine CI-Vorlage; ohne `ci.yml` merged Vibe wie bisher ohne CI. Claude kann
Dateien unter `.github/workflows/` nicht selbst anlegen (der App fehlt die Berechtigung `workflows`), `ci.yml` kommt
deshalb von dir.

Hat ein Projekt ein eigenes Prüfskript (z. B. `./verify.sh`), ergänze es in der Zeile `allowed=…`, z. B. `…,Bash(./verify.sh)`.
Die Schreibweise `Bash(befehl *)` erlaubt den Befehl mit beliebigen Argumenten; für den Aufruf ganz ohne Argumente zusätzlich `Bash(befehl)` eintragen.

### 4.5 Labels und Secrets je Repo

| Art | Name | Inhalt |
|---|---|---|
| Label | `claude` | Startet Claude an einem Issue |
| Label | `claude-queue` | Stellt ein Issue in die Warteschlange (4.7) |
| Label | `needs-human` | Wird gesetzt, wenn Claude und Vibe sich nicht einigen oder ein PR Workflows ändert; löst die Matrix-Meldung aus |
| Label | `vibe-extra-round` | Von Hand setzen: Vibe macht trotz Notbremse eine weitere Runde und entfernt das Label danach |
| Secret | `CLAUDE_CODE_OAUTH_TOKEN` | aus 3.1 |
| Secret | `MISTRAL_API_KEY` | aus 3.4 |
| Secret | `VIBE_APP_PRIVATE_KEY` | Inhalt der `.pem` aus 3.3 |
| Variable | `VIBE_APP_ID` | App ID aus 3.3 |

### 4.6 `bridge.py` – Matrix-Bridge

Alle `POLL_SECONDS` je Repo:
- `GET /repos/{owner}/{repo}/issues/events` → neue Ereignisse seit dem letzten Lauf:
  - Label `needs-human` gesetzt → „⚠️ Claude und Vibe einigen sich nicht“
  - `merged` → „✅ PR gemerged“
  - `closed` ohne Merge → „🚫 PR ohne Merge geschlossen“
- `GET /repos/{owner}/{repo}/issues/comments?since=…` → Kommentare von `claude[bot]` mit `### Rückfragen`
  → „❓ Rückfrage von Claude“ mit den Fragen. Bearbeitet Claude den Kommentar und ändern sich die Fragen, kommt eine neue Meldung.

Antwortest du in Matrix mit der **Antworten**-Funktion auf eine Rückfrage, schreibt die Bridge
`@claude Antwort auf deine Rückfragen: …` als Kommentar ins Issue und reagiert mit ✅ (❌ bei Fehler).
Der Kommentar startet Claude erneut. Eine normale Nachricht ohne Antwort-Bezug wird ignoriert.

Beim allerersten Start merkt sich die Bridge nur den aktuellen Stand und meldet nichts Älteres.
Schlägt das Senden fehl (Log: `ERROR Senden … fehlgeschlagen`), setzt die Bridge ihren Stand für dieses Repo zurück und
versucht es beim nächsten Durchlauf erneut. Im Fehlerfall kann eine Meldung daher doppelt ankommen, verloren geht keine.

### 4.7 Warteschlange und Merge-Konflikte

**`claude-queue.yml`** arbeitet Issues nacheinander ab. Du setzt das Label `claude-queue` statt `claude`, auch an mehreren
Issues auf einmal. Der Workflow gibt dem ältesten wartenden Issue das Label `claude`, aber nur, wenn Claude frei ist:
- kein offenes Issue mit dem Label `claude` (Claude arbeitet oder wartet auf Antworten auf Rückfragen) und
- kein offener PR von `claude[bot]` (auch keiner mit `needs-human`).

Er läuft, wenn ein Label gesetzt oder entfernt, ein Issue geschlossen oder ein PR gemergt bzw. geschlossen wird, und
von Hand unter *Actions → Claude Queue → Run workflow*. Das Label setzt er mit dem Token der Vibe-App, weil Ereignisse
des normalen Workflow-Tokens keine weiteren Workflows starten. Das Label `claude` direkt zu setzen umgeht die Schlange.

**Hängt die Schlange?** Meist trägt ein erledigtes Issue noch das Label `claude` (z. B. weil der PR ohne `Closes #N`
gemergt oder ohne Merge geschlossen wurde). Label entfernen oder Issue schließen, dann geht es weiter.

**Merge-Konflikte:** `claude-pr-sync.yml` läuft nach jedem Push auf `main` und aktualisiert offene PRs von Claude mit
„Update branch“ (`.github/scripts/sync-pr-branch.sh`). Das ist nötig, weil ein PR mit Konflikt selbst keine Workflows
mehr auslöst. Gibt es einen Konflikt, kommentiert die Vibe-App mit `@claude Merge-Konflikt mit main: …`. Claude mergt
dann `main`, löst die Konflikte, testet und pusht, danach prüft Vibe normal weiter. Beim dritten Konflikt-Hinweis im
selben PR setzt das Skript stattdessen `needs-human`.

---

## 5. Weitere Repos einrichten

### 5.1 Vorbereitung

- Repo auf GitHub anlegen, mit `main` als Standard-Branch und mindestens einem Commit.
- Lokal klonen.
- Eine `CLAUDE.md` ins Repo legen: Projektbeschreibung, Architektur, Branch-Regeln, wie getestet wird.
  Je klarer diese Datei, desto seltener Rückfragen. Als Vorlage dient die `CLAUDE.md` aus `nextcloud_household_account_book`.
- Passenden Stack wählen (`templates/stacks/`). Fehlt er, zuerst Kapitel 6.

### 5.2 Mit dem Skript

Voraussetzung: `gh` ist installiert und angemeldet (`gh auth login`), du bist Admin des Repos.

```bash
cd ai-workflow
VIBE_APP_ID=123456 VIBE_KEY_FILE=~/keys/m4ddin-vibe-reviewer.pem \
  scripts/setup-repo.sh M4ddinPoe/NeuesRepo dotnet ~/code/NeuesRepo
```

Das Skript
1. legt im Klon den Branch `chore/ai-workflow` an und kopiert Workflows, Vibe-Prompt und Toolchain hinein (ohne Commit),
2. legt die Labels `claude`, `claude-queue`, `needs-human` und `vibe-extra-round` an,
3. setzt die Variable `VIBE_APP_ID`,
4. fragt fehlende Secrets ab (`CLAUDE_CODE_OAUTH_TOKEN`, `MISTRAL_API_KEY`) und setzt sie samt `VIBE_APP_PRIVATE_KEY`.

Vorhandene Secrets lässt es unverändert. Du kannst es gefahrlos mehrfach laufen lassen.

### 5.3 Danach von Hand

1. **Apps freigeben:** Claude-App (<https://github.com/apps/claude>) und Vibe-App
   (GitHub → Settings → Applications → `m4ddin-vibe-reviewer` → Configure) für das neue Repo freigeben.
2. **Toolchain prüfen:** `.github/actions/toolchain/action.yml` im Klon öffnen und Versionen bzw. Ordner anpassen
   (PHP-Version, `dotnet-version`, Java-Version, Angular-Ordner) und die erlaubten Befehle in der Zeile `allowed=…` ergänzen,
   z. B. um ein eigenes Prüfskript.
3. **Committen und mergen:**
   ```bash
   cd ~/code/NeuesRepo
   git add .github && git commit -m "Claude/Vibe-Workflow einrichten"
   git push -u origin chore/ai-workflow
   ```
   PR auf GitHub öffnen. Vibe prüft ihn und mergt ihn bei Freigabe. Willst du selbst mergen, öffne ihn als Draft.
   Claude reagiert erst, wenn die Workflows auf `main` liegen.
4. **Matrix-Bridge erweitern:**
   - Im Fine-grained Token aus 3.6 das neue Repo unter *Repository access* hinzufügen
     (Token bearbeiten, das Token selbst bleibt gleich).
   - Auf dem Pi in `/etc/claude-matrix-bridge/env` das Repo an `GH_REPOS` anhängen.
   - `sudo systemctl restart claude-matrix-bridge`. Im Log muss das Repo in „Bridge laeuft fuer …“ stehen.
5. **Ausprobieren:** ein kleines, klar beschriebenes Issue anlegen und das Label `claude` setzen.
   Unter *Actions* siehst du den Lauf „Claude“. Danach sollte ein PR von `claude[bot]` erscheinen und „Vibe Review“ starten.

### 5.4 Ohne Skript

Dieselben Schritte über die Weboberfläche:
1. `templates/common/.github/` und `templates/stacks/<stack>/.github/` in das Repo kopieren.
2. Settings → Secrets and variables → Actions:
   - *Secrets*: `CLAUDE_CODE_OAUTH_TOKEN`, `MISTRAL_API_KEY`, `VIBE_APP_PRIVATE_KEY`
   - *Variables*: `VIBE_APP_ID`
3. Issues → Labels: `claude`, `claude-queue`, `needs-human` und `vibe-extra-round` anlegen.
4. Weiter mit 5.3.

### 5.5 Checkliste

- [ ] `CLAUDE.md` im Repo
- [ ] Claude-App und Vibe-App für das Repo freigegeben
- [ ] Secrets `CLAUDE_CODE_OAUTH_TOKEN`, `MISTRAL_API_KEY`, `VIBE_APP_PRIVATE_KEY`
- [ ] Variable `VIBE_APP_ID`
- [ ] Labels `claude`, `claude-queue`, `needs-human`, `vibe-extra-round`
- [ ] Workflows und Toolchain auf `main`
- [ ] Repo im Bridge-Token und in `GH_REPOS`, Bridge neu gestartet
- [ ] Test-Issue durchgelaufen

---

## 6. Neuen Stack (Toolchain) hinzufügen

1. Ordner kopieren: `cp -r templates/stacks/dotnet templates/stacks/<neu>`
2. `templates/stacks/<neu>/.github/actions/toolchain/action.yml` anpassen. Das ist eine Composite Action:
   - Den ersten Schritt (`id: tools`) behalten und in `allowed=…` die Befehle eintragen, die Claude zum Bauen, Testen und
     Formatieren ausführen darf, kommagetrennt, z. B. `allowed=Bash(pytest *),Bash(ruff *)`. So eng wie möglich halten.
   - Danach die Installationsschritte. Jeder `run:`-Schritt braucht `shell: bash`, `uses:`-Schritte
     (z. B. `actions/setup-python@v6`) sind erlaubt.
3. Die Tabelle in 4.4 ergänzen.

Ein Repo auf einen anderen Stack umstellen: einfach die `action.yml` im Repo austauschen.

---

## 7. Täglicher Gebrauch

- **Neue Aufgabe:** Issue mit klarer Beschreibung und Akzeptanzkriterien anlegen, Label `claude-queue` setzen.
  Die Issues kommen nacheinander dran (4.7). Mit `claude` statt `claude-queue` startet Claude sofort, auch parallel.
  Claude hält seinen Fortschritt in einem Kommentar im Issue fest.
- **Rückfragen:** kommen als „❓ Rückfrage von Claude“ nach Matrix. Mit *Antworten* reagieren. Die Bridge bestätigt mit ✅.
  Alternativ direkt im Issue mit einem Kommentar, der `@claude` enthält.
- **Nachsteuern an einem PR:** Kommentar mit `@claude …` im PR. Claude pusht auf denselben Branch.
- **`needs-human` in Matrix:** PR ansehen. Entweder selbst korrigieren und mergen, oder mit `@claude …` eine klare
  Anweisung geben und das Label entfernen. Nach drei Vibe-Runden greift die Notbremse bei jedem weiteren Push erneut.
  Dann selbst mergen, den PR schließen oder mit dem Label `vibe-extra-round` genau eine weitere Runde erlauben.
- **Workflow-Änderungen** immer als Draft-PR, sonst mergt Vibe sie ungeprüft.

---

## 8. Fehlersuche

| Symptom | Ursache | Lösung |
|---|---|---|
| Claude hat umgesetzt, aber keinen PR geöffnet | Standardverhalten der Action: nur „Create PR“-Link | `gh pr create` in `--allowedTools` und die PR-Regel im `--append-system-prompt` (in den Vorlagen enthalten). Bis dahin den Link im Issue-Kommentar anklicken. |
| Claude Fix läuft, pusht aber nichts, sofort `needs-human` | PR-Autor `claude[bot]` gilt als nicht vertrauenswürdig, Build-Befehle gesperrt (Log: „not confirmed to have write access“, `permission_denials_count`) | `restrict_untrusted_prs` wie in den Vorlagen |
| Vibe-Job rot mit `Stopped: turn_limit` | Vibe hat seine Schritte verbraucht: gesperrte Shell-Befehle oder ein großer Diff, der stückweise gelesen wurde | Vorlagen übernehmen: Diff steht im Prompt, bei Exit 3 folgt ein kurzer zweiter Lauf |
| Vibe-Job rot mit `Invalid keyData` | Secret `VIBE_APP_PRIVATE_KEY` enthält keinen gültigen PEM-Schlüssel | Secret aus der Datei neu setzen: `gh secret set VIBE_APP_PRIVATE_KEY --repo … < datei.pem` |
| Claude Fix läuft nie (Status *skipped*) | Bot-Login im `if:` stimmt nicht | Login muss mit `m4ddin-vibe-reviewer` beginnen; `allowed_bots` gesetzt |
| Vibe-Job rot mit „Kein gültiges Urteil von Vibe“ | Urteil nicht erkannt | Vorlage erkennt auch `**VERDICT: …**`; Ausgabe im Log von „Vibe Review ausführen“ prüfen |
| Notbremse greift nie | Reviews werden mit falschem Login gezählt | `startswith("m4ddin-vibe-reviewer")` in `vibe-review.yml` |
| Claude-Lauf endet sofort mit „Exiting due to workflow validation skip“ | Workflow-Datei auf dem Branch weicht von `main` ab | Erst mergen, dann wirkt die Änderung |
| Keine Matrix-Nachricht, Log zeigt `ERROR Dev-Bot ist nicht im Raum` | Raum-ID falsch, oft mit angehängtem `:domain` | Raum-ID exakt aus Element übernehmen (Raumversion 12 hat keinen Domain-Teil) |
| `RoomSendError: M_UNKNOWN non-create event for room of unknown version` | dasselbe: unbekannte Raum-ID | wie oben |
| `WARNING Raum … ist verschluesselt` | E2E-verschlüsselter Raum | neuen Raum ohne Verschlüsselung anlegen (3.5) |
| Antwort in Matrix kommt nicht im Issue an | Nicht mit *Antworten* oder im Thread reagiert, falscher Absender (`MATRIX_OWNER`) oder verschlüsselter Raum | `journalctl -u claude-matrix-bridge -f` nennt den Grund („Nachricht ignoriert: …“). Antworten-Funktion oder Thread benutzen; ❌ an der Nachricht heißt: GitHub-Kommentar fehlgeschlagen |
| Claude meldet, `./build.sh …` oder `dotnet …` seien „nicht freigegeben“, obwohl sie in der Toolchain stehen | Claude hat den Befehl mit `cd`, `&&`, `;` oder einer Pipe kombiniert. Freigaben gelten für jeden Teil einzeln | Der Prompt verlangt einzelne Befehle; `head`, `tail`, `grep`, `wc` und `ls` sind für Pipes freigegeben. Fehlt ein Befehl wirklich, in `allowed=…` der Toolchain ergänzen |
| `@claude`-Kommentar startet Claude nicht | `@claude` erst nachträglich in den Kommentar eingefügt | Bearbeitete Kommentare lösen nichts aus. Einen neuen Kommentar schreiben |
| `Fehler beim Abfragen von <repo>` mit 404 | Bridge-Token hat keinen Zugriff auf das Repo | Repo im Fine-grained Token freigeben |
| Nach der Matrix-Antwort startet Claude nicht | Kommentar stammt von einem Konto ohne Schreibrechte | Bridge-Token muss von dir (Repo-Owner) sein |

Nützliche Befehle:

```bash
journalctl -u claude-matrix-bridge -f                 # Bridge-Log live
journalctl -u claude-matrix-bridge --since "1 hour ago" --no-pager
sudo systemctl restart claude-matrix-bridge
gh run list --repo M4ddinPoe/<repo> --limit 10        # letzte Workflow-Läufe
gh run view <run-id> --repo M4ddinPoe/<repo> --log-failed
```

Matrix-Senden ohne Bridge testen:

```bash
sudo bash -c 'set -a; . /etc/claude-matrix-bridge/env; curl -s -X PUT \
  -H "Authorization: Bearer $MATRIX_TOKEN" -H "Content-Type: application/json" \
  "$MATRIX_HS/_matrix/client/v3/rooms/$MATRIX_ROOM/send/m.room.message/test$(date +%s)" \
  -d "{\"msgtype\":\"m.text\",\"body\":\"Test von Dev-Bot\"}"'
```

---

## 9. Kosten

- **Claude:** läuft über das Abo (Token aus `claude setup-token`), keine API-Abrechnung. Die Läufe zählen gegen die
  Nutzungslimits des Abos.
- **Vibe:** Mistral-API nach Verbrauch, pro Review meist wenige Cent.
- **GitHub Actions:** öffentliche Repos kostenlos. Private Repos verbrauchen Minuten aus dem Kontingent
  (GitHub Free: Guthaben für rund 2.000 Linux-Minuten im Monat, danach etwa 0,006 $ pro Minute).
  Ein Claude-Lauf dauert typischerweise 3 bis 15 Minuten, ein Vibe-Review 1 bis 3 Minuten.
- **Raspberry Pi:** Die Bridge braucht kaum Ressourcen.

Preise ändern sich. Vor größeren Entscheidungen auf den Preisseiten von Anthropic, Mistral und GitHub nachsehen.

---

## 10. Beispiele

### nextcloud_household_account_book (PHP + Vue)

Die App hat ein PHP-Backend und ein Vue-Frontend, und `./verify.sh` braucht beides. Die Toolchain enthält:

- PHP 8.4 (wie `config.platform.php` in `composer.json`) mit der Erweiterung `intl`, Composer, `composer install`
- Node 22 (wie `engines` in `package.json`), `npm ci`
- Erlaubte Befehle: `./verify.sh`, `composer`, `./vendor/bin/*`, `php`, `npm ci`, `npm run`, `npm test`

### LanguageLearningHub (.NET 9 + Avalonia)

- SDK aus `global.json` (`global-json-file` statt fester Version, das Repo verlangt 9.0.x)
- `dotnet restore` und `dotnet tool restore` (XamlStyler für `./build.sh style`)
- Erlaubte Befehle: `./build.sh` (Prüfskript laut `CLAUDE.md`) und die `dotnet`-Befehle

### Behobene Fehler

| Problem | Folge | Behoben |
|---|---|---|
| Claude Fix reagierte auf `vibe-reviewer…` statt `m4ddin-vibe-reviewer[bot]` | Claude Fix lief nie | Nextcloud #19 |
| Claude öffnete keinen PR | nur „Create PR“-Link im Issue | Nextcloud #21 |
| Vibe-Urteil in Fettdruck nicht erkannt | Vibe-Job brach ohne Review ab | Nextcloud #21 |
| Notbremse zählte Reviews von `vibe-reviewer…` | nach 3 Runden kein Abbruch | Nextcloud #24 |
| Claude Fix ohne Toolchain | konnte weder testen noch das Prüfskript ausführen | Nextcloud #24 |
| Build-Befehle in Claudes eigenen PRs gesperrt | Claude Fix pushte nichts, sofort `needs-human` | Nextcloud #25, LanguageLearningHub #8 |
| Vibe brach mit `turn_limit` ab | kein Review | Nextcloud #25, LanguageLearningHub (Vorlage übernommen) |

**Bekannte Grenzen:**
- Rückfragen erkennt die Bridge nur in Kommentaren von `claude[bot]`. Das reicht, weil Claude über die Action immer
  per Kommentar antwortet.
- Das Claude-Token läuft nach einem Jahr ab. Termin im Kalender setzen (siehe 3.1).

### Optional: Worker auf dem Raspberry Pi (Variante A)

Statt GitHub-Runnern kann Claude auch auf dem Pi in Docker-Containern laufen (keine Actions-Minuten, aber mehr Pflege,
und Android geht dort nicht). Die Anleitung dazu steht in Teil 2 von
„Claude auf dem Raspberry Pi: GitHub-Issues automatisch abarbeiten“: <https://claude.ai/artifact/7CpScZDY1xZyowq1BBDoYF>.
