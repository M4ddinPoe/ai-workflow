# Kapitel 5: Einrichtung Schritt für Schritt

[← Dateien](04-dateien.md) · [Übersicht](README.md) · [Weiter: Betrieb und Fehlersuche →](06-betrieb-und-fehlersuche.md)

Jeder Schritt hat drei Teile: **Tun**, **Warum** (mit Verweis auf die Rechte in Kapitel 3) und **Prüfen**.
Teil 1 (5.1–5.7) ist einmalig. Teil 2 (5.8) wiederholt sich für jedes Repo.

```mermaid
flowchart LR
    subgraph Einmalig
        direction TB
        A["5.1 Claude-Token"] --> B["5.2 Claude-App"]
        B --> C["5.3 Vibe-App"]
        C --> D["5.4 Mistral-Key"]
        D --> E["5.5 Matrix-Raum<br/>+ Dev-Bot"]
        E --> F["5.6 PAT für Bridge"]
        F --> G["5.7 Bridge auf Pi"]
    end
    subgraph ProRepo["Pro Repo (5.8)"]
        direction TB
        H["CLAUDE.md"] --> I["setup-repo.sh"]
        I --> J["Apps freigeben"]
        J --> K["Toolchain anpassen"]
        K --> L["PR als Draft,<br/>selbst mergen"]
        L --> M["Bridge erweitern"]
        M --> N["Test-Issue"]
    end
    Einmalig --> ProRepo
```

**Was du vorher brauchst:**

- ein GitHub-Konto, auf dem die Repos liegen (hier `M4ddinPoe`), und Admin-Rechte darauf
- ein Claude-Abo (Pro oder Max) und Claude Code auf einem Rechner
- ein Mistral-Konto
- einen Matrix-Server mit einem Konto für dich und einem für den Bot
- einen Raspberry Pi (oder jeden anderen Linux-Rechner, der dauerhaft läuft) mit Python 3
- lokal: `git` und `gh` (GitHub CLI, angemeldet mit `gh auth login`)

---

# Teil 1: Einmalig

## 5.1 Claude-Token erzeugen

**Tun:**

```bash
claude setup-token
```

Im Browser anmelden. Das ausgegebene Token (`sk-ant-oat01-…`) im Passwortmanager ablegen.

**Warum:** Damit laufen die Claude-Workflows über dein Abo statt über API-Guthaben. Das Token kommt später als
Secret `CLAUDE_CODE_OAUTH_TOKEN` in jedes Repo. Es berechtigt **nur** zur Nutzung des Modells, nicht zu GitHub.

**Prüfen:** Das Token beginnt mit `sk-ant-oat01-`. Gültigkeit: ein Jahr. **Erinnerung im Kalender eintragen.**

---

## 5.2 Claude GitHub App installieren

**Tun:** <https://github.com/apps/claude> → **Install** (bzw. **Configure**) → dein Konto →
**Only select repositories** → die Repos auswählen.

**Warum:** Über diese App bekommt Claude im Workflow ein eigenes, kurzlebiges Token und handelt als `claude[bot]`.
Nur so starten Claudes Pushes und PRs den Vibe-Review ([1.2](01-architektur.md#warum-so-viele-identitäten)).
Die Rechte der App legt Anthropic fest (Contents, Issues, Pull requests: Lesen und Schreiben). **Du** legst nur fest,
**für welche Repos** sie gilt. Darum nie *All repositories* wählen.

**Prüfen:** GitHub → Settings → Applications → Installed GitHub Apps → *Claude* → die Repos stehen in der Liste.

---

## 5.3 Vibe GitHub App anlegen

**Tun:**

1. GitHub → Settings → Developer settings → GitHub Apps → **New GitHub App**
2. Name: z. B. `m4ddin-vibe-reviewer`. Homepage-URL: beliebig (z. B. das Repo `ai-workflow`).
3. **Webhook → Active: aus.**
4. **Repository permissions:**

   | Permission | Zugriff | Wofür (siehe [3.3](03-rechte.md#33-vibe)) |
   |---|---|---|
   | Contents | Read and write | mergen, „Update branch“ |
   | Pull requests | Read and write | Reviews, PR-Kommentare, Labels an PRs |
   | Issues | Read and write | Warteschlangen-Labels, `needs-human`, Konflikt-Hinweise |
   | Metadata | Read-only | automatisch |
   | *alles andere* | **No access** | |

5. *Where can this GitHub App be installed?* → **Only on this account** → **Create GitHub App**
6. Die **App ID** notieren (wird Repo-Variable `VIBE_APP_ID`).
7. **Generate a private key** → `.pem` herunterladen, sicher ablegen (wird Secret `VIBE_APP_PRIVATE_KEY`).
8. Links **Install App** → dein Konto → **Only select repositories** → Repos auswählen.

**Warum:** Siehe [3.3](03-rechte.md#33-vibe). Kurz: Die Vibe-Workflows brauchen eine Identität, deren Aktionen weitere
Workflows starten und die als Reviewer von Claude unterscheidbar ist. Kein Webhook, weil die App nichts empfangen
muss. Nur auf deinem Konto installierbar, damit niemand sonst sie nutzen kann.

**Heißt die App anders**, muss der Login an diesen Stellen angepasst werden:
`claude.yml` (`allowed_bots`), `claude-fix.yml` (`if:` und `allowed_bots`), `vibe-review.yml` (Rundenzählung),
`sync-pr-branch.sh` (Hinweise zählen).

**Prüfen:** Settings → Applications → Installed GitHub Apps → deine App → richtige Repos.
Die erste Zeile der `.pem` lautet `-----BEGIN RSA PRIVATE KEY-----`.

> Ändert man später die Rechte der App, muss man die Änderung in der Installation (Configure) **bestätigen**,
> sonst gelten weiter die alten Rechte.

---

## 5.4 Mistral-API-Key

**Tun:** <https://console.mistral.ai> → API Keys → neuen Key anlegen, ablegen.
Optional: im Mistral-Konto ein monatliches Ausgabenlimit setzen.

**Warum:** Vibe ruft das Mistral-Modell auf. Der Key kommt als Secret `MISTRAL_API_KEY` in jedes Repo und steht im Workflow
nur im Schritt „Vibe Review ausführen“ zur Verfügung.

---

## 5.5 Matrix-Raum und Dev-Bot

**Tun:**

1. **Bot-Konto** auf dem Matrix-Server anlegen (hier `dev-bot`).
2. **Access-Token des Bots holen** (nicht das Admin- oder Registrierungs-Token):

   ```bash
   curl -s -X POST https://matrix.maddin.blog/_matrix/client/v3/login \
     -H 'Content-Type: application/json' \
     -d '{"type":"m.login.password",
          "identifier":{"type":"m.id.user","user":"dev-bot"},
          "password":"PASSWORT_VON_DEV_BOT",
          "initial_device_display_name":"claude-matrix-bridge"}'
   ```

   Aus der Antwort `access_token` (→ `MATRIX_TOKEN`) und `user_id` (→ `MATRIX_USER`) übernehmen.
3. **Raum anlegen** in Element: *Ende-zu-Ende-Verschlüsselung* **ausschalten**.
4. `dev-bot` einladen. Beitreten macht die Bridge beim Start selbst.
5. **Raum-ID** kopieren: Raum → Einstellungen → Erweitert → *Interne Raum-ID*. **Genau so** übernehmen. Ab Raumversion 12
   hat sie keinen `:server`-Teil mehr.

**Warum:** Die Bridge (mit `matrix-nio` ohne E2E) kann verschlüsselte Nachrichten nicht lesen. Verschlüsselung lässt sich
nachträglich nicht abschalten. Ein eigener Bot-Benutzer, damit Meldungen klar erkennbar sind und das Token nur für
diesen Zweck existiert.

**Rechte:** Wer im Raum ist, liest alle Meldungen mit (Issue-Titel, Fragen). Nur du und Dev-Bot gehören hinein.
Weitergeleitet werden ohnehin nur deine Antworten (`MATRIX_OWNER`).

---

## 5.6 GitHub-Token für die Bridge

**Tun:** GitHub → Settings → Developer settings → Personal access tokens → **Fine-grained tokens** → *Generate new token*

| Feld | Wert |
|---|---|
| Expiration | z. B. 1 Jahr (Kalendereintrag!) |
| Repository access | **Only select repositories** → alle Repos mit dem Workflow |
| Repository permissions → Issues | **Read and write** |
| Repository permissions → Pull requests | **Read-only** |
| Metadata | Read-only (automatisch) |
| alles andere | No access |

**Warum:** Siehe [3.5](03-rechte.md#35-die-matrix-bridge). Ein Fine-grained Token, kein klassisches, weil man nur damit
Repos und Rechte einzeln wählen kann. *Issues: write* reicht für Kommentare in Issues **und** in PR-Unterhaltungen.

---

## 5.7 Bridge auf dem Pi installieren

**Tun:** Die Dateien aus `matrix-bridge/` auf den Pi kopieren, dann:

```bash
sudo apt install -y python3-venv
sudo mkdir -p /opt/claude-matrix-bridge /etc/claude-matrix-bridge
sudo cp bridge.py requirements.txt /opt/claude-matrix-bridge/
sudo python3 -m venv /opt/claude-matrix-bridge/venv
sudo /opt/claude-matrix-bridge/venv/bin/pip install -r /opt/claude-matrix-bridge/requirements.txt

sudo cp env.example /etc/claude-matrix-bridge/env
sudo chmod 600 /etc/claude-matrix-bridge/env
sudo nano /etc/claude-matrix-bridge/env

sudo cp claude-matrix-bridge.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now claude-matrix-bridge
journalctl -u claude-matrix-bridge -f
```

Werte in `/etc/claude-matrix-bridge/env`:

| Variable | Wert |
|---|---|
| `GH_TOKEN` | PAT aus 5.6 |
| `GH_OWNER` | `M4ddinPoe` |
| `GH_REPOS` | `"nextcloud_household_account_book LanguageLearningHub"` (Leerzeichen-getrennt) |
| `CLAUDE_LOGIN` | `claude[bot]` |
| `NEEDS_HUMAN_LABEL` | `needs-human` |
| `QUESTION_MARKER` | `"### Rückfragen"` (muss zum Systemprompt in `claude.yml` passen) |
| `POLL_SECONDS` | `60` |
| `MATRIX_HS` | `https://matrix.maddin.blog` |
| `MATRIX_USER` | `user_id` aus 5.5 |
| `MATRIX_TOKEN` | `access_token` aus 5.5 |
| `MATRIX_ROOM` | Raum-ID aus 5.5 |
| `MATRIX_OWNER` | deine Matrix-ID |

**Warum so:** eigenes venv (keine Konflikte mit System-Python), `env` nur für root lesbar, Dienst mit
`DynamicUser=yes` (läuft nicht als root, kann nichts außerhalb seines Zustandsordners schreiben).

**Prüfen:**

1. Im Log steht `INFO Bridge laeuft fuer nextcloud_household_account_book, LanguageLearningHub`.
   Kein `ERROR Dev-Bot ist nicht im Raum`, kein `WARNING Raum … ist verschluesselt`.
2. In einem Repo ein Test-Issue anlegen und Label `needs-human` setzen. Innerhalb einer Minute muss
   „⚠️ Claude und Vibe einigen sich nicht…“ im Raum stehen. Danach Label und Issue entfernen.

---

# Teil 2: Für jedes Repo

## 5.8 Ein Repo anschließen

### Schritt 1: `CLAUDE.md` schreiben

Ins Repo-Wurzelverzeichnis. Inhalt: Was ist das Projekt, Architektur und Ordner, wie wird gebaut und getestet
(**ein** Prüfskript wie `./verify.sh` oder `./build.sh` ist ideal), Code-Konventionen, was Claude nicht anfassen soll.

**Warum:** Je besser diese Datei, desto weniger Rückfragen und Review-Runden. Siehe [B.2](04-dateien.md#b2-die-entscheidungen-im-einzelnen):
Projektwissen gehört hierher, Ablaufregeln nicht.

### Schritt 2: Vorlagen kopieren, Labels, Secrets

```bash
cd ai-workflow
VIBE_APP_ID=123456 VIBE_KEY_FILE=~/keys/m4ddin-vibe-reviewer.pem \
  scripts/setup-repo.sh M4ddinPoe/NeuesRepo dotnet ~/code/NeuesRepo
```

Das Skript legt im Klon den Branch `chore/ai-workflow` an, kopiert `templates/common/.github` und
`templates/stacks/<stack>/.github` hinein, legt die Labels `claude`, `claude-queue`, `needs-human` an, setzt
`VIBE_APP_ID` und fragt fehlende Secrets ab. Vorhandene Secrets bleiben unverändert, es ist also wiederholbar.

**Rechte:** Das Skript nutzt **dein** `gh`-Login. Secrets und Variablen setzen erfordert Admin-Rechte am Repo.

### Schritt 3: Apps für das Repo freigeben

- Claude-App: <https://github.com/apps/claude> → Configure → Repo hinzufügen
- Vibe-App: Settings → Applications → Installed GitHub Apps → `m4ddin-vibe-reviewer` → Configure → Repo hinzufügen

### Schritt 4: Toolchain anpassen

`.github/actions/toolchain/action.yml` im Klon öffnen:

- Versionen (PHP, `dotnet-version` oder `global-json-file`, Java, Node) an das Projekt anpassen
- Ordner (z. B. Angular-Frontend) anpassen
- Zeile `allowed=…`: Prüfskript ergänzen, z. B. `Bash(./verify.sh),Bash(./verify.sh *)`. **So eng wie möglich**: nur, was
  Claude zum Bauen, Testen und Formatieren braucht. Kein `Bash(bash *)`, kein `Bash(curl *)`, kein `Bash(npx *)`.

### Schritt 5: Als Draft-PR einreichen und selbst mergen

```bash
cd ~/code/NeuesRepo
git add .github && git commit -m "Claude/Vibe-Workflow einrichten"
git push -u origin chore/ai-workflow
```

PR auf GitHub **als Draft** öffnen, prüfen, dann selbst mergen.

**Warum Draft:** Vibe würde einen normalen PR prüfen und sofort mergen. Bei Workflow-Änderungen willst du selbst
entscheiden. **Warum erst nach dem Merge testen:** Die Claude-Action läuft nur, wenn ihre Workflow-Datei identisch mit
der auf `main` ist („workflow validation skip“).

### Schritt 6: Repo-Einstellungen prüfen

Repo → Settings → Actions → General:
- *Actions permissions*: Actions erlauben
- *Workflow permissions*: **Read repository contents and packages permissions** genügt (die Workflows fordern selbst an, was sie brauchen)
- *Allow GitHub Actions to create and approve pull requests*: **aus**

### Schritt 7: Bridge erweitern

1. Im Fine-grained PAT aus 5.6 unter *Repository access* das Repo hinzufügen (Token bearbeiten, es bleibt dasselbe).
2. Auf dem Pi in `/etc/claude-matrix-bridge/env` das Repo an `GH_REPOS` anhängen.
3. `sudo systemctl restart claude-matrix-bridge` und im Log prüfen, dass das Repo genannt wird.

### Schritt 8: Test-Issue

Ein kleines, klar beschriebenes Issue anlegen, z. B. „Füge in der README einen Abschnitt ‚Entwicklung‘ mit dem
Prüfbefehl hinzu“, Label `claude` setzen. Unter *Actions* läuft „Claude“, danach erscheint ein PR von `claude[bot]`,
„Vibe Review“ läuft, und in Matrix kommt „✅ PR gemerged“.

### Checkliste pro Repo

- [ ] `CLAUDE.md` im Repo
- [ ] Claude-App und Vibe-App für das Repo freigegeben
- [ ] Secrets `CLAUDE_CODE_OAUTH_TOKEN`, `MISTRAL_API_KEY`, `VIBE_APP_PRIVATE_KEY`
- [ ] Variable `VIBE_APP_ID`
- [ ] Labels `claude`, `claude-queue`, `needs-human`
- [ ] Toolchain angepasst, erlaubte Befehle eng gehalten
- [ ] Workflows und Toolchain auf `main` (selbst gemergt)
- [ ] Actions-Einstellungen geprüft
- [ ] Repo im Bridge-Token und in `GH_REPOS`, Bridge neu gestartet
- [ ] Test-Issue durchgelaufen

---

## 5.9 Übungen: jeden Zweig einmal auslösen

Zum Lernen oder Vorführen. Jede Übung zeigt einen Teil des Ablaufs aus [Kapitel 2](02-ablauf.md).

| # | Übung | Erwartung | Zeigt |
|---|---|---|---|
| 1 | Klares Mini-Issue, Label `claude` | PR von `claude[bot]`, Vibe-Freigabe, Merge, ✅ in Matrix | [2.2](02-ablauf.md#22-der-glückliche-weg-sequenzdiagramm) |
| 2 | Bewusst unklares Issue („Mach die Farben schöner“), Label `claude` | Kommentar mit `### Rückfragen`, ❓ in Matrix. Mit *Antworten* reagieren → ✅ an deiner Nachricht, Claude startet erneut | [2.3](02-ablauf.md#23-wenn-claude-rückfragen-hat) |
| 3 | Drei kleine Issues, alle Label `claude-queue` | Nur das älteste startet; die anderen folgen jeweils nach dem Merge | [2.7](02-ablauf.md#27-die-warteschlange-im-detail) |
| 4 | Issue, das absichtlich eine Lücke lässt („ohne Tests“) | Vibe schreibt „Changes requested“, Claude Fix ergänzt, zweite Runde | [2.4](02-ablauf.md#24-wenn-vibe-änderungen-verlangt-review-schleife) |
| 5 | Während ein PR von Claude offen ist, selbst dieselbe Datei auf `main` ändern | PR Sync: „Update branch“ oder „@claude Merge-Konflikt mit main“, Claude löst ihn | [2.6](02-ablauf.md#26-merge-konflikte-und-veraltete-branches) |
| 6 | In einem PR von Claude selbst `@claude bitte benenne X in Y um` kommentieren | Claude pusht auf denselben Branch, Vibe prüft neu | [2.8](02-ablauf.md#28-nachsteuern-von-hand) |
| 7 | Label `needs-human` an einem Test-Issue | ⚠️ in Matrix, sonst passiert nichts | [5.7](#57-bridge-auf-dem-pi-installieren) |
| 8 | Einen eigenen PR als Draft öffnen | Vibe Review wird übersprungen | [3.6](03-rechte.md#36-du) |

[← Dateien](04-dateien.md) · [Übersicht](README.md) · [Weiter: Betrieb und Fehlersuche →](06-betrieb-und-fehlersuche.md)
