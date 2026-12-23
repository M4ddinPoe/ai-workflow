# Kapitel 4: Die Dateien und warum was wo steht

[← Rechte](03-rechte.md) · [Übersicht](README.md) · [Weiter: Einrichtung →](05-einrichtung.md)

Teil A erklärt jede Datei: wozu sie da ist, wann sie läuft, was sie Schritt für Schritt tut.
Teil B erklärt die Architektur-Entscheidungen: warum eine Regel in einem Prompt steht und nicht im Workflow,
warum etwas eine Action ist und etwas anderes ein Skript.

---

## Dateiübersicht

```mermaid
flowchart LR
    subgraph Meta["Repo ai-workflow (Vorlagen)"]
        direction TB
        TC["templates/common/.github/"]
        TS["templates/stacks/&lt;stack&gt;/.github/"]
        SR["scripts/setup-repo.sh"]
        MB["matrix-bridge/"]
        RF["reference/"]
    end
    subgraph Ziel["Jedes Projekt-Repo"]
        direction TB
        W["workflows/<br/>claude.yml · claude-fix.yml · vibe-review.yml<br/>claude-queue.yml · claude-pr-sync.yml"]
        S["scripts/sync-pr-branch.sh"]
        P["vibe-review-prompt.md"]
        A["actions/toolchain/action.yml"]
        CM["CLAUDE.md (eigene Datei je Projekt)"]
    end
    subgraph Pi["Raspberry Pi"]
        B["/opt/claude-matrix-bridge/bridge.py"]
        E["/etc/claude-matrix-bridge/env"]
        U["/etc/systemd/system/<br/>claude-matrix-bridge.service"]
    end
    TC -->|"setup-repo.sh kopiert<br/>(identisch in allen Repos)"| W
    TC --> S
    TC --> P
    TS -->|"je nach Stack"| A
    MB --> B
    MB --> E
    MB --> U
```

| Ort im Projekt-Repo | Herkunft | Unterscheidet sich zwischen Repos? |
|---|---|---|
| `.github/workflows/*.yml` | `templates/common` | **nein**, überall identisch |
| `.github/scripts/sync-pr-branch.sh` | `templates/common` | nein |
| `.github/vibe-review-prompt.md` | `templates/common` | darf angepasst werden (Prüfschwerpunkte) |
| `.github/actions/toolchain/action.yml` | `templates/stacks/<stack>` | **ja**, das ist die einzige Stelle mit Projekt-Technik |
| `CLAUDE.md` | selbst schreiben | ja, Projektbeschreibung |

---

# Teil A: Die Dateien

## A.1 `claude.yml` – Claude setzt Issues um

**Zweck:** Claude bearbeitet ein Issue oder reagiert auf `@claude`.

**Auslöser (`on:` + `if:`):**

| Ereignis | Bedingung |
|---|---|
| `issues: labeled` | Label heißt `claude` |
| `issue_comment: created` | Text enthält `@claude` (Issues **und** PR-Unterhaltung) |
| `pull_request_review_comment: created` | Text enthält `@claude` (Kommentar an einer Codezeile) |
| `pull_request_review: submitted` | Text enthält `@claude` **und** der Autor ist kein Bot |

`concurrency: claude-<Nummer>` sorgt dafür, dass pro Issue/PR immer nur ein Claude-Lauf gleichzeitig arbeitet.

**Schritte:**

1. **Checkout** (`actions/checkout@v6`)
   - `persist-credentials: false`: kein Workflow-Token in der Git-Konfiguration, damit Pushes als `claude[bot]` laufen.
   - `fetch-depth: 0`: volle Historie, damit `git merge origin/main` bei Konflikten funktioniert.
2. **Git-Zugang für die Branch-Vorbereitung:** schreibt das Workflow-Token als `extraheader` in `.git/config`.
   Grund: Im Tag-Modus holt die Action den Branch, *bevor* sie ihr eigenes Token einrichtet. Ohne diesen Schritt
   scheitert das mit `could not read Username`. Die Action entfernt den Eintrag danach selbst.
3. **Toolchain** (`./.github/actions/toolchain`, `id: toolchain`): installiert die Projekt-Werkzeuge und liefert
   `steps.toolchain.outputs.allowed-tools`.
4. **Claude-Action** mit diesen Eingaben:

| Eingabe | Wert | Bedeutung |
|---|---|---|
| `claude_code_oauth_token` | Secret | Login für dein Claude-Abo |
| `label_trigger` | `claude` | Name des Start-Labels |
| `allowed_bots` | `m4ddin-vibe-reviewer[bot]` | Die Vibe-App darf auslösen (Warteschlange, Konflikt-Hinweis). Schaltet nebenbei die strenge Rechteprüfung ein. |
| `restrict_untrusted_prs` | `true`, außer der PR stammt von `claude[bot]` | Build-Befehle in fremden PRs sperren, in Claudes eigenen erlauben |
| `additional_permissions` | `actions: read` | App-Token darf CI-Läufe lesen |
| `claude_args` | `--max-turns 60`, `--allowedTools …`, `--append-system-prompt …` | Schrittlimit, Befehlsliste, Zusatzregeln |

**Die Zusatzregeln im Systemprompt** (`--append-system-prompt`), in Kurzform:

1. Shell-Befehle einzeln, nur die freigegebenen, ohne `cd`, `&&`, `;`. Pipes in `head`/`tail`/`grep`/`wc` sind ok.
2. Fehlen Informationen: nichts implementieren, Antwort mit `### Rückfragen` und nummerierten Fragen beenden.
3. Nach Umsetzung, Commit und Push: falls noch kein PR existiert, selbst einen öffnen
   (`gh pr create --base main …` mit `Closes #N`) und den Link nennen.
4. Bei Merge-Konflikt: `git fetch origin main`, `git merge origin/main`, lösen, testen, committen, pushen.

---

## A.2 `claude-fix.yml` – Claude arbeitet Reviews ab

**Zweck:** Die Punkte aus einem Vibe-Review umsetzen.

**Auslöser:** `pull_request_review: submitted` mit `review.state == 'changes_requested'` und einem Autor-Login, das mit
`m4ddin-vibe-reviewer` beginnt. Reviews von Menschen gehen an `claude.yml`.

**Schritte:**

1. **Checkout des PR-Branchs** (`ref: head.ref`), `persist-credentials: false`, volle Historie.
2. **Toolchain** wie in `claude.yml`.
3. **Claude-Action im Agent-Modus:** Statt Tag-Modus gibt `prompt:` den Auftrag fest vor: PR-Nummer, Review-Text,
   „jeden Punkt umsetzen oder begründet ablehnen, testen, committen, pushen, mit `gh pr comment` zusammenfassen“.
   `--max-turns 30`, erlaubt sind `git`, `gh pr comment`, Lesebefehle, `Edit`, `Read`, `Write` und die Toolchain.
4. **„Ohne neuen Commit an Mensch übergeben“** (`if: always()`): vergleicht den PR-Head vor und nach dem Lauf. Unverändert
   → Label `needs-human` + Kommentar. Läuft auch, wenn Claude abstürzt.

**Warum ein eigener Workflow und nicht ein Zweig in `claude.yml`?** Siehe [B.3](#b3-warum-fünf-workflows-und-nicht-einer).

---

## A.3 `vibe-review.yml` – Vibe prüft und mergt

**Zweck:** Jeden PR (außer Drafts) prüfen; freigeben und mergen oder Änderungen anfordern.

**Auslöser:** `pull_request` mit `opened`, `synchronize`, `reopened`, `ready_for_review`; `if: draft == false`.
`concurrency` mit `cancel-in-progress: true`: Kommt ein neuer Push, wird ein laufendes Review abgebrochen, denn es
würde einen veralteten Stand bewerten.

**Schritte:**

| # | Schritt | Was genau |
|---|---|---|
| 1 | Checkout | `fetch-depth: 0`, damit der Diff gegen `origin/main` berechnet werden kann |
| 2 | Bot-Token erzeugen | `actions/create-github-app-token@v1` mit `VIBE_APP_ID` und `VIBE_APP_PRIVATE_KEY` |
| 3 | Bisherige Runden zählen | Reviews mit `CHANGES_REQUESTED` von `m4ddin-vibe-reviewer…` |
| 4 | Notbremse | ab 3: `needs-human`, Kommentar, `exit 1` |
| 5 | Branch auf main aktualisieren | `behind_by > 0` → `sync-pr-branch.sh`, Rest des Laufs überspringen (`skip=true`); der Update erzeugt einen neuen Lauf |
| 6 | Diff vorbereiten | `.vibe-review/pr.diff` (Diff), `.vibe-review/files.txt` (Übersicht) und `.vibe-review/prompt.md` (Prompt + beides, Diff nur bis 300 KB) |
| 7 | `uv` + `mistral-vibe` installieren | |
| 8 | Vibe ausführen | `vibe --prompt-file .vibe-review/prompt.md --max-turns 40 --enabled-tools read_file > vibe-out.txt`; bei Exit 3 ohne Urteil ein zweiter Lauf mit `--max-turns 5`, der nur anhand des Diffs urteilt |
| 9 | Ergebnis umsetzen | `grep` nach `VERDICT: APPROVE` (auch fett gedruckt) → `gh pr review --approve` + `gh pr merge --squash --auto --delete-branch` (scheitert der Merge, Branch aktualisieren). `VERDICT: CHANGES` → `gh pr review --request-changes` mit „@claude bitte folgende Punkte …“. Sonst Job rot. |

---

## A.4 `vibe-review-prompt.md` – was Vibe prüft

Reiner Text für das Modell:

- **Arbeitsweise:** nur `read_file`; Dateiliste und Diff stehen schon im Prompt, weitere Dateien nur gezielt (höchstens 10).
- **Prüfkriterien:** Korrektheit, Bugs, Sicherheit, offensichtliche Performance-Probleme, Lesbarkeit, fehlende Tests.
  Reine Stilfragen ignorieren.
- **Ausgabeformat:** erste Zeile `VERDICT: APPROVE` oder `VERDICT: CHANGES`, danach nummerierte Punkte mit Datei und Zeile
  bzw. kurze Zusammenfassung.

Das Ausgabeformat ist ein **Vertrag** mit Schritt 9 von `vibe-review.yml`. Wer es ändert, muss das `grep` dort anpassen.

---

## A.5 `.github/actions/toolchain/action.yml` – die Projekt-Technik

**Zweck:** Alles, was sich zwischen Repos unterscheidet, an **einer** Stelle.

Aufbau (Composite Action):

```yaml
outputs:
  allowed-tools:
    value: ${{ steps.tools.outputs.allowed }}
runs:
  using: composite
  steps:
    - id: tools                       # 1. Erlaubte Befehle für Claude
      shell: bash
      run: echo 'allowed=Bash(./build.sh),Bash(dotnet build *),…' >> "$GITHUB_OUTPUT"
    - uses: actions/setup-dotnet@v5   # 2. Toolchain installieren
      with:
        global-json-file: global.json
    - run: dotnet restore             # 3. Abhängigkeiten
      shell: bash
```

| Stack | Installiert | Erlaubte Befehle (Vorlage) |
|---|---|---|
| `php` | PHP 8.3, Composer, `composer install` | `composer`, `./vendor/bin/phpunit`, `php` |
| `dotnet` | .NET 10 oder `global.json`, `dotnet restore` | `dotnet --version/--info/restore/build/test/format` |
| `android` | Java 17, Gradle | `./gradlew` |
| `dotnet-angular` | .NET + Node 22, `npm ci` in `frontend/` | .NET-Befehle + `npm ci/test/run`, `npx ng` |

Eingesetzte Varianten:
- **nextcloud_household_account_book:** PHP 8.4 mit `intl`, Node 22; erlaubt `./verify.sh`, `composer`, `./vendor/bin/*`, `php`, `npm ci/run/test`.
- **LanguageLearningHub:** SDK aus `global.json` (9.0.x), `dotnet tool restore`; erlaubt `./build.sh` und die `dotnet`-Befehle.

---

## A.6 `claude-queue.yml` – die Warteschlange

**Auslöser:** `issues: labeled/unlabeled/closed`, `pull_request: closed`, `workflow_dispatch`.
`concurrency: claude-queue-<repo>`: nie zwei Entscheidungen gleichzeitig.

**Ein Schritt mit drei API-Abfragen:**

```bash
busy_issues = offene Issues mit Label 'claude' (ohne PRs)
busy_prs    = offene PRs von claude[bot]
→ eins davon > 0: "Claude ist beschäftigt", Ende
next = ältestes offenes Issue mit 'claude-queue'
→ leer: "Warteschlange ist leer", Ende
→ sonst: Label 'claude-queue' entfernen, 'claude' setzen   (mit Vibe-App-Token)
```

---

## A.7 `claude-pr-sync.yml` und `scripts/sync-pr-branch.sh` – Branches aktuell halten

**`claude-pr-sync.yml`** läuft bei jedem Push auf `main`, sucht offene, nicht-Draft-PRs von `claude[bot]` und ruft für
jeden, der hinter `main` liegt, das Skript auf.

**`sync-pr-branch.sh <PR>`** (braucht `GH_TOKEN` = Vibe-App, `REPO`):

```mermaid
flowchart TD
    A["PUT /pulls/N/update-branch"] -->|Erfolg| OK["Branch wird aktualisiert → neuer Vibe-Lauf"]
    A -->|Fehler| B{"Fehlertext enthält<br/>'conflict'?"}
    B -->|nein| ERR["exit 1"]
    B -->|ja| C{"Schon ≥ 2 Hinweise<br/>'Merge-Konflikt mit main'<br/>von der Vibe-App?"}
    C -->|ja| NH["needs-human + Kommentar"]
    C -->|nein| K["Kommentar: '@claude Merge-Konflikt mit main: …'<br/>→ startet claude.yml"]
```

---

## A.8 Matrix-Bridge: `bridge.py`, `env`, `.service`

**`bridge.py`** besteht aus zwei nebenläufigen Teilen:

| Teil | Richtung | Was er tut |
|---|---|---|
| `poll_loop()` | GitHub → Matrix | Alle `POLL_SECONDS` je Repo: `issues/events` (Label `needs-human`, `merged`, `closed` ohne Merge) und `issues/comments?since=…` (Kommentare von `claude[bot]` mit `### Rückfragen`). Neue Meldungen in den Raum senden, bei Rückfragen die Zuordnung Matrix-Nachricht → Issue merken. |
| `on_message()` | Matrix → GitHub | Nachrichten im Raum: nur von `MATRIX_OWNER`, nur als Antwort/Thread auf eine bekannte Rückfrage. Dann `@claude Antwort auf deine Rückfragen: …` als Kommentar ins Issue, Reaktion ✅ oder ❌. |

Zustand in `/var/lib/claude-matrix-bridge/state.json`: letzte Event-ID je Repo, Zeitpunkt der letzten Kommentarabfrage,
schon gemeldete Fragen, Zuordnung Nachricht → Issue (die letzten 500). Beim allerersten Start wird nur der Stand
gemerkt, nichts Altes gemeldet. Scheitert das Senden, wird der Stand des Repos zurückgesetzt und der nächste Durchlauf
versucht es erneut (lieber doppelt als gar nicht).

**`env`** (auf dem Pi `/etc/claude-matrix-bridge/env`, root, `600`): alle Tokens und Einstellungen. Nicht im Repo.

**`claude-matrix-bridge.service`:** systemd-Dienst mit `DynamicUser=yes` (eigener, unprivilegierter Benutzer),
`StateDirectory` (Zustand überlebt Neustarts), `EnvironmentFile`, `Restart=always`.

---

## A.9 Im Meta-Repo `ai-workflow`

| Datei/Ordner | Zweck |
|---|---|
| `templates/common/.github/` | Die für alle Repos gleichen Dateien |
| `templates/stacks/<stack>/.github/` | Eine Toolchain-Action je Technik |
| `scripts/setup-repo.sh` | Kopiert Vorlagen in einen Klon (Branch `chore/ai-workflow`), legt Labels an, setzt Variable und Secrets |
| `matrix-bridge/` | Bridge, Vorlage für `env`, systemd-Unit, `requirements.txt` |
| `reference/<repo>/.github/` | Der tatsächliche Stand der eingerichteten Repos zum Vergleichen |
| `docs/tutorial/` | Dieses Tutorial |

---

# Teil B: Warum steht was wo?

## B.1 Die Entscheidungsregel

Es gibt sechs mögliche Orte für eine Regel oder einen Ablauf. Die Wahl folgt fast immer denselben Fragen:

```mermaid
flowchart TD
    Q1{"Muss es<br/>garantiert passieren<br/>oder verhindert werden?"}
    Q1 -->|ja| Q2{"Ist es ein Recht<br/>oder eine Identität?"}
    Q2 -->|ja| SET["GitHub-Einstellung<br/>(App-Rechte, Secrets, permissions:)"]
    Q2 -->|nein| Q3{"Reagiert es auf ein<br/>GitHub-Ereignis?"}
    Q3 -->|ja| Q4{"Gleich in allen Repos?"}
    Q4 -->|ja| Q5{"Wird es von mehreren<br/>Workflows gebraucht oder<br/>ist es länger als ein paar Zeilen?"}
    Q5 -->|ja| SH["Skript<br/>.github/scripts/"]
    Q5 -->|nein| WF["Workflow-YAML<br/>(Schritt mit run:)"]
    Q4 -->|"nein, projekt-<br/>abhängig"| ACT["Toolchain-Action"]
    Q3 -->|"nein, z. B. Matrix-<br/>Nachrichten empfangen"| BR["Bridge auf dem Pi"]
    Q1 -->|"nein, es ist<br/>Verhalten / Urteil"| Q6{"Gilt es nur in<br/>diesem Workflow?"}
    Q6 -->|ja| PR1["Prompt im Workflow<br/>(--append-system-prompt / prompt:)"]
    Q6 -->|"nein, es beschreibt<br/>das Projekt"| CMD["CLAUDE.md"]
    Q6 -->|"es ist der Prüfmaßstab<br/>von Vibe"| VMD["vibe-review-prompt.md"]
```

Kurz:

| Ort | Wofür | Eigenschaft |
|---|---|---|
| **GitHub-Einstellungen** | Rechte, Identitäten, Secrets | Wird von GitHub durchgesetzt. Nicht im Git, Secrets nie im Git. |
| **Workflow** (`.yml`) | Wann passiert was, mit welchem Token | Wird von GitHub Actions durchgesetzt. In allen Repos identisch. |
| **Composite Action** (`action.yml`) | Projekt-Technik: Installation + erlaubte Befehle | Die einzige projektabhängige Datei. Von zwei Workflows benutzt. |
| **Skript** (`.sh`) | Wiederverwendete Logik | Von mehreren Workflows aufgerufen, lokal testbar |
| **Prompt** (MD oder Text im YAML) | Verhalten und Urteil der Modelle | Nur „weich“: das Modell soll, muss aber nicht |
| **`CLAUDE.md`** | Wissen über das Projekt | Gilt für Claude überall, auch lokal am Rechner |
| **Bridge** (Pi) | Alles, was GitHub Actions nicht kann | Läuft dauerhaft, kann auf Matrix lauschen |

## B.2 Die Entscheidungen im Einzelnen

**Die Rückfragen-Regel steht im Systemprompt von `claude.yml`, nicht in der `CLAUDE.md`.**
Die Überschrift `### Rückfragen` ist ein Vertrag mit der Bridge, die genau nach diesem Text sucht. Dieser Vertrag gehört
zum Workflow und ist in allen Repos gleich. Die `CLAUDE.md` liest Claude auch, wenn du lokal mit Claude Code arbeitest.
Dort wäre die Regel falsch, denn dort fragt Claude dich einfach direkt.

**Die Regel „selbst einen PR öffnen“ steht nur in `claude.yml`.** Claude Fix arbeitet in einem bestehenden PR und darf
keinen neuen öffnen. Deshalb hat `claude-fix.yml` auch kein `gh pr create` in der Befehlsliste. Prompt und Rechte
passen zusammen.

**Die Regel „Befehle einzeln ausführen“ steht in beiden Claude-Workflows.** Sie erklärt dem Modell eine Eigenschaft
der Befehlsliste, die im selben Workflow steht (zusammengesetzte Befehle werden abgelehnt). Ohne diese Regel versucht
Claude `cd src && dotnet build`, scheitert und hält den Befehl für „nicht freigegeben“ (LanguageLearningHub #18).

**Der Auftrag von Claude Fix steht direkt als `prompt:` in `claude-fix.yml`, nicht in einer eigenen MD-Datei.**
Zwei Gründe: Er braucht Werte aus dem Ereignis (PR-Nummer, Review-Text), die GitHub nur im YAML einsetzt. Und
`claude-fix.yml` wird von der Claude-Action gegen `main` geprüft. Eine separate MD-Datei käme dagegen aus dem
PR-Branch und könnte von einem PR verändert werden.

**Der Prüfmaßstab von Vibe steht in `vibe-review-prompt.md`, nicht im YAML.** Er ist langer Freitext, den man je Repo
anpassen will („achte besonders auf Nextcloud-APIs“), ohne die Logik in `vibe-review.yml` anzufassen. So bleibt
`vibe-review.yml` in allen Repos identisch, und Markdown ist besser lesbar als ein eingerückter YAML-Block.
(Nachteil: siehe [3.8](03-rechte.md#38-bekannte-lücken-und-härtung), die Datei kommt aus dem PR.)

**Das Urteil von Vibe setzt ein Shell-Schritt um, nicht Vibe selbst.** So braucht das Modell kein GitHub-Token, und es
gibt genau zwei mögliche Folgen. Ein Modell mit Merge-Recht könnte durch Text im Diff zu allem Möglichen gebracht werden.

**Die Toolchain ist eine Composite Action und kein Teil der Workflows.** Zwei Workflows (`claude.yml`,
`claude-fix.yml`) brauchen exakt dieselbe Installation. Als Action steht sie einmal da. Und weil sie das **einzige**
projektabhängige Teil ist, bleiben alle Workflows in allen Repos identisch: Ein Update der Vorlage ist reines Kopieren.

**Die erlaubten Build-Befehle stehen in der Toolchain-Action, nicht in den Workflows oder in einer Repo-Variable.**
Welche Befehle erlaubt sein müssen, hängt direkt davon ab, was installiert wird (`./verify.sh` braucht PHP **und** Node).
In derselben Datei können beide nicht auseinanderlaufen. Früher stand die Liste in einer Repo-Variable
`CLAUDE_ALLOWED_TOOLS`. Das war unsichtbar im Code, nicht versioniert und nicht per PR prüfbar.

**Das Sync-Skript ist eine eigene Datei, die Warteschlange nicht.** `sync-pr-branch.sh` wird von zwei Workflows
gebraucht (`vibe-review.yml` und `claude-pr-sync.yml`) und enthält Zähl-Logik. Die Warteschlangen-Logik wird nur in
`claude-queue.yml` gebraucht und ist kurz, also bleibt sie dort.

**Die Notbremse steht in `vibe-review.yml`, nicht in `claude-fix.yml`.** Vibe ist das Tor vor jeder Runde. Würde Claude
Fix zählen, liefe bei einem Abbruch trotzdem noch ein Review. Außerdem zählt sie Reviews der Vibe-App, die im
Vibe-Workflow ohnehin abgefragt werden.

**„Kein neuer Commit → needs-human“ steht in `claude-fix.yml`.** Nur dieser Workflow kennt den Stand vor und nach
Claudes Arbeit.

**Projektwissen steht in der `CLAUDE.md`.** Architektur, Prüfskript, Namensregeln gelten für Claude überall:
in der Action und lokal. Bei PRs stellt die Action `CLAUDE.md` außerdem vom Basis-Branch wieder her, ein PR kann
sie also nicht für seinen eigenen Lauf verändern.

**Die Matrix-Anbindung läuft auf dem Pi, nicht in GitHub Actions.** Ein Workflow kann nicht auf Matrix-Nachrichten
warten, er läuft nur kurz und nur auf GitHub-Ereignisse. Die Bridge muss dauerhaft laufen und zuhören. Sie bedient alle
Repos zugleich, braucht keinen offenen Port, und das Matrix-Token bleibt zu Hause.

**Secrets, Variablen und Labels sind Repo-Einstellungen, keine Dateien.** Secrets gehören nie ins Git. Labels sind
Metadaten des Repos. Beides legt `scripts/setup-repo.sh` an, damit kein Schritt vergessen wird.

## B.3 Warum fünf Workflows und nicht einer?

| Grund | Beispiel |
|---|---|
| **Verschiedene Identitäten** | Claude-Workflows brauchen `id-token: write` und das Claude-Abo, Vibe-Workflows das Vibe-App-Token und Mistral. Getrennte Jobs bekommen nur ihre eigenen Secrets. |
| **Verschiedene Rechte** | `vibe-review.yml` kommt mit `contents: read` aus. Wäre es Teil von `claude.yml`, hätte der Review-Job Schreibrechte. |
| **Verschiedene Auslöser** | Ein `pull_request`-Workflow, ein `push`-Workflow, ein `issues`-Workflow. |
| **Verschiedene Nebenläufigkeit** | Vibe bricht veraltete Läufe ab (`cancel-in-progress`), Claude darf nie abgebrochen werden (halbe Pushes). |
| **Validierung durch die Action** | `claude.yml` und `claude-fix.yml` müssen identisch mit `main` sein. Kleine, stabile Dateien ändern sich selten. |
| **Agent- vs. Tag-Modus** | `claude-fix.yml` hat einen festen Auftrag (`prompt:`), `claude.yml` reagiert frei auf `@claude`. Eine Action-Instanz kann nur eins. |

[← Rechte](03-rechte.md) · [Übersicht](README.md) · [Weiter: Einrichtung →](05-einrichtung.md)
