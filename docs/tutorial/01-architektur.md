# Kapitel 1: Architektur, Bausteine und Akteure

[← Übersicht](README.md) · [Weiter: Ablauf →](02-ablauf.md)

In diesem Kapitel geht es darum, **wer** beteiligt ist und **wo** etwas läuft. Wer das verstanden hat, versteht
auch die Rechte in Kapitel 3, denn jede Rechtefrage ist eine Frage nach einer dieser Identitäten.

---

## 1.1 Drei Orte

Das System läuft an genau drei Orten:

```mermaid
flowchart TB
    subgraph GH["☁️ GitHub (pro Repo)"]
        direction TB
        WF["Workflows in .github/workflows/<br/>claude.yml · claude-fix.yml · vibe-review.yml<br/>claude-queue.yml · claude-pr-sync.yml"]
        TC["Toolchain-Action<br/>.github/actions/toolchain/action.yml"]
        SC["Skript<br/>.github/scripts/sync-pr-branch.sh"]
        PM["Prompt für Vibe<br/>.github/vibe-review-prompt.md"]
        CM["Projektregeln für Claude<br/>CLAUDE.md"]
        SEC["Secrets und Variablen<br/>CLAUDE_CODE_OAUTH_TOKEN · MISTRAL_API_KEY<br/>VIBE_APP_PRIVATE_KEY · VIBE_APP_ID"]
        RUN["GitHub-hosted Runner<br/>ubuntu-latest, eine frische VM pro Lauf"]
    end
    subgraph EXT["🌐 Externe Dienste"]
        ANT["Anthropic<br/>Claude-Modell über dein Abo"]
        MIS["Mistral<br/>Modell für Vibe, per API-Key"]
    end
    subgraph PI["🍓 Raspberry Pi (zu Hause)"]
        BR["claude-matrix-bridge<br/>systemd-Dienst, Python"]
    end
    MX["💬 Matrix-Server<br/>matrix.maddin.blog"]

    WF --> RUN
    TC --> RUN
    SC --> RUN
    RUN -->|Claude-Lauf| ANT
    RUN -->|Vibe-Lauf| MIS
    BR -->|"pollt jede Minute (HTTPS, ausgehend)"| GH
    BR <-->|"sendet und liest (HTTPS, ausgehend)"| MX
```

**Wichtig für das Verständnis:**

- **Die eigentliche Arbeit (Programmieren, Testen, Reviewen) passiert komplett auf GitHub-Runnern.** Für jeden Lauf
  startet GitHub eine frische virtuelle Maschine, die danach gelöscht wird. Nichts bleibt liegen, kein Zustand, keine
  Tokens.
- **Der Raspberry Pi macht nur die Brücke zu Matrix.** Er baut ausschließlich ausgehende Verbindungen auf. Am Router muss
  kein Port geöffnet werden, und GitHub muss den Pi nicht erreichen können.
- **Die Modelle laufen bei Anthropic und Mistral.** Der Runner schickt nur die Anfragen dorthin.

> Es gibt eine ältere, optionale Variante, bei der Claude in Docker-Containern auf dem Pi läuft (Variante A).
> Sie ist nicht Teil dieses Tutorials. Sie spart Actions-Minuten, braucht aber mehr Pflege, und Android-Builds gehen
> auf dem Pi nicht. Die Hauptvariante ist die hier beschriebene (Variante C: alles auf GitHub-Runnern).

---

## 1.2 Die Akteure (Identitäten)

Auf GitHub handelt nie „das System“, sondern immer eine bestimmte **Identität** mit eigenen Rechten. Das ist der
wichtigste Gedanke des ganzen Tutorials. Es gibt fünf davon:

```mermaid
flowchart LR
    subgraph Menschen
        U["👤 M4ddinPoe<br/>(du, Repo-Owner)"]
    end
    subgraph Apps["GitHub Apps"]
        C["🤖 claude[bot]<br/>Claude GitHub App<br/>(von Anthropic)"]
        V["🤖 m4ddin-vibe-reviewer[bot]<br/>Vibe GitHub App<br/>(selbst angelegt)"]
    end
    subgraph Tokens["Automatische / persönliche Tokens"]
        G["⚙️ github-actions[bot]<br/>GITHUB_TOKEN<br/>(pro Lauf)"]
        P["🔑 PAT der Bridge<br/>handelt als M4ddinPoe"]
    end
    D["💬 Dev-Bot<br/>Matrix-Benutzer"]

    U -.->|besitzt| P
    U -.->|hat angelegt| V
    P -.->|schreibt Kommentare als| U
```

| Identität | Wer steckt dahinter | Wofür sie im Ablauf benutzt wird |
|---|---|---|
| **M4ddinPoe** (du) | Dein GitHub-Konto | Issues anlegen, Labels setzen, im Notfall selbst mergen. Über das PAT der Bridge: deine Matrix-Antworten als Kommentar. |
| **`claude[bot]`** | Claude GitHub App, gehört Anthropic. Du installierst sie nur. | Alles, was Claude auf GitHub tut: Branch pushen, PR öffnen, kommentieren. |
| **`m4ddin-vibe-reviewer[bot]`** | Deine eigene GitHub App | Reviews abgeben, mergen, Branches aktualisieren, Labels der Warteschlange setzen, `needs-human` setzen. |
| **`github-actions[bot]`** | Das automatische `GITHUB_TOKEN` jedes Laufs | Nur Hilfsarbeiten innerhalb eines Laufs: auschecken, `needs-human` in Claude Fix setzen. Absichtlich **nicht** für Pushes und PRs, siehe unten. |
| **Dev-Bot** | Ein normaler Matrix-Benutzer auf deinem Server | Schreibt die Meldungen in den Matrix-Raum. |

### Warum so viele Identitäten?

Jede Identität hat einen klaren Grund:

1. **`claude[bot]` statt deines eigenen Kontos:** Claude soll nicht mit deinen vollen Rechten arbeiten. Das Token der
   Claude-App gilt nur für ein Repo und nur etwa eine Stunde.
2. **`claude[bot]` statt `GITHUB_TOKEN`:** GitHub hat eine eingebaute Sperre gegen Endlosschleifen: **Ereignisse, die mit
   dem `GITHUB_TOKEN` ausgelöst werden, starten keine weiteren Workflows.** Würde Claude seinen PR mit dem
   `GITHUB_TOKEN` öffnen oder pushen, würde Vibe Review nie starten (oder nur nach manuellem „Approve and run“). Mit
   dem App-Token ist es ein „echtes“ Ereignis, und Vibe läuft automatisch.
3. **Eine eigene Vibe-App statt `GITHUB_TOKEN`:** Aus demselben Grund. Wenn Vibe „Changes requested“ schreibt, soll
   Claude Fix starten. Wenn die Warteschlange das Label `claude` setzt, soll `claude.yml` starten. Beides geht nur mit
   einem App-Token. Außerdem darf das `GITHUB_TOKEN` PRs standardmäßig gar nicht freigeben (Repo-Einstellung
   *Allow GitHub Actions to create and approve pull requests* ist aus und soll aus bleiben), und Vibe soll klar
   erkennbar als „der Reviewer“ in der PR-Historie stehen.
4. **Eine eigene Vibe-App statt der Claude-App:** Vibe soll Claudes Arbeit beurteilen. Hätten beide dieselbe Identität,
   würde Claude „sich selbst“ freigeben, und die Zählung der Review-Runden (Notbremse) wäre nicht möglich, weil man die
   Reviews nicht auseinanderhalten könnte.
5. **PAT für die Bridge statt einer App:** Die Antworten aus Matrix sollen Claude neu starten. Die Claude-Action startet
   nur für Kommentare von Konten **mit Schreibrechten** (oder von ausdrücklich erlaubten Bots). Ein Kommentar in deinem
   Namen erfüllt das ohne Sonderregel.

---

## 1.3 Die Workflows und wer sie auslöst

```mermaid
flowchart TB
    subgraph Ereignisse
        E1["Label claude an Issue"]
        E2["Kommentar mit @claude"]
        E3["Review 'Changes requested'<br/>von Vibe"]
        E4["PR geöffnet / neuer Push /<br/>Ready for review"]
        E5["Label gesetzt/entfernt,<br/>Issue geschlossen, PR geschlossen"]
        E6["Push auf main"]
    end
    subgraph Workflows
        W1["claude.yml<br/>Claude"]
        W2["claude-fix.yml<br/>Claude Fix"]
        W3["vibe-review.yml<br/>Vibe Review"]
        W4["claude-queue.yml<br/>Claude Queue"]
        W5["claude-pr-sync.yml<br/>Claude PR Sync"]
    end
    E1 --> W1
    E2 --> W1
    E3 --> W2
    E4 --> W3
    E5 --> W4
    E6 --> W5
```

| Workflow | Ausgelöst durch | Läuft als | Ergebnis |
|---|---|---|---|
| **Claude** (`claude.yml`) | Label `claude`, `@claude` in Kommentar oder menschlichem Review | `claude[bot]` | Code, Branch, PR oder Rückfragen |
| **Claude Fix** (`claude-fix.yml`) | Review „Changes requested“ von Vibe | `claude[bot]` | Push auf den PR-Branch, PR-Kommentar |
| **Vibe Review** (`vibe-review.yml`) | PR geöffnet, Push, wieder geöffnet, *Ready for review* (keine Drafts) | `m4ddin-vibe-reviewer[bot]` | Freigabe + Merge oder „Changes requested“ |
| **Claude Queue** (`claude-queue.yml`) | Label-Änderung, Issue geschlossen, PR geschlossen, manuell | `m4ddin-vibe-reviewer[bot]` | Label `claude` am nächsten Issue |
| **Claude PR Sync** (`claude-pr-sync.yml`) | Push auf `main` | `m4ddin-vibe-reviewer[bot]` | „Update branch“ oder Konflikt-Hinweis an Claude |

Dazu kommen zwei Bausteine, die selbst nicht ausgelöst werden, sondern **eingebunden**:

- **Toolchain-Action** (`.github/actions/toolchain/action.yml`): von `claude.yml` und `claude-fix.yml` aufgerufen.
  Installiert PHP/.NET/Node/Java und liefert die Liste der erlaubten Build-Befehle.
- **Sync-Skript** (`.github/scripts/sync-pr-branch.sh`): von `vibe-review.yml` und `claude-pr-sync.yml` aufgerufen.
  Bringt einen PR-Branch auf den Stand von `main` oder bittet Claude, einen Konflikt zu lösen.

Und ein Baustein außerhalb von GitHub:

- **Matrix-Bridge** (`matrix-bridge/bridge.py` auf dem Pi): liest GitHub-Ereignisse und Kommentare, schickt Meldungen
  nach Matrix und deine Antworten zurück.

---

## 1.4 Die Kette der Auslöser

Das ganze System funktioniert nur, weil jedes Ergebnis mit der **richtigen Identität** erzeugt wird und dadurch den
nächsten Schritt auslöst. Diese Kette ist das Herzstück:

```mermaid
flowchart LR
    A["claude-queue.yml<br/>setzt Label 'claude'<br/>(Vibe-App)"] -->|issues: labeled| B["claude.yml"]
    B -->|"gh pr create<br/>(Claude-App)"| C["pull_request: opened"]
    C --> D["vibe-review.yml"]
    D -->|"Review CHANGES<br/>(Vibe-App)"| E["pull_request_review:<br/>submitted"]
    E --> F["claude-fix.yml"]
    F -->|"git push<br/>(Claude-App)"| G["pull_request:<br/>synchronize"]
    G --> D
    D -->|"gh pr merge<br/>(Vibe-App)"| H["push auf main +<br/>pull_request: closed"]
    H --> A
    H --> I["claude-pr-sync.yml"]
```

Würde an **irgendeiner** Stelle das `GITHUB_TOKEN` statt eines App-Tokens benutzt, risse die Kette dort ab.
Genau so sind mehrere der früheren Fehler entstanden (siehe [Kapitel 6](06-betrieb-und-fehlersuche.md#63-woraus-die-heutigen-regeln-entstanden-sind)).

---

## 1.5 Was du brauchst (Zusammenfassung)

| Was | Einmal oder pro Repo | Kapitel |
|---|---|---|
| Claude-Abo (Pro/Max) und Token aus `claude setup-token` | einmal (gilt 1 Jahr) | [5.1](05-einrichtung.md#51-claude-token-erzeugen) |
| Claude GitHub App installiert | einmal, Repo pro Repo freigeben | [5.2](05-einrichtung.md#52-claude-github-app-installieren) |
| Vibe GitHub App angelegt und installiert | einmal, Repo pro Repo freigeben | [5.3](05-einrichtung.md#53-vibe-github-app-anlegen) |
| Mistral-API-Key | einmal | [5.4](05-einrichtung.md#54-mistral-api-key) |
| Matrix-Raum (unverschlüsselt) und Dev-Bot-Token | einmal | [5.5](05-einrichtung.md#55-matrix-raum-und-dev-bot) |
| Fine-grained PAT für die Bridge | einmal, Repo pro Repo ergänzen | [5.6](05-einrichtung.md#56-github-token-für-die-bridge) |
| Bridge auf dem Pi | einmal, Repo pro Repo in `GH_REPOS` | [5.7](05-einrichtung.md#57-bridge-auf-dem-pi-installieren) |
| Workflows, Toolchain, Secrets, Labels, `CLAUDE.md` | pro Repo | [5.8](05-einrichtung.md#58-ein-repo-anschließen) |

[← Übersicht](README.md) · [Weiter: Ablauf →](02-ablauf.md)
