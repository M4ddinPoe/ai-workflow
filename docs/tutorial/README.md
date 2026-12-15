# Tutorial: Der Claude-Vibe-Workflow

Dieses Tutorial erklärt Schritt für Schritt, wie in meinen GitHub-Repos ein KI-Entwicklungsablauf läuft:
**Claude** setzt Issues um und öffnet Pull Requests, **Vibe** prüft sie und mergt sie oder fordert Änderungen an,
und eine **Matrix-Bridge** auf dem Raspberry Pi meldet Rückfragen und Ergebnisse in einen Chat-Raum.

Es ist so geschrieben, dass du (oder jemand anderes) das komplette System damit neu aufbauen kann, und dass
man versteht, **warum** es so gebaut ist: wer was darf, wer was auf keinen Fall darf, und warum jede Regel
genau in der Datei steht, in der sie steht.

Stand: 15.12.2026, entspricht `main` von `M4ddinPoe/ai-workflow` nach PR #7.

---

## Kapitel

| Nr. | Datei | Inhalt | Für wen |
|---|---|---|---|
| 1 | [01-architektur.md](01-architektur.md) | Die Bausteine, die Akteure (Identitäten) und wie sie zusammenhängen | Alle, zuerst lesen |
| 2 | [02-ablauf.md](02-ablauf.md) | Der Ablauf von Issue bis Merge im Detail, mit Sequenz- und Zustandsdiagrammen | Alle |
| 3 | [03-rechte.md](03-rechte.md) | Rechte von Claude, Vibe, GitHub-Tokens, Bridge: was sie dürfen, was nie, und wo man das einstellt | Pflicht vor dem Einrichten |
| 4 | [04-dateien.md](04-dateien.md) | Jede Datei erklärt, und warum ein Ablauf in einem Prompt (MD), einem Workflow, einer Action oder einem Skript steht | Wer etwas ändern will |
| 5 | [05-einrichtung.md](05-einrichtung.md) | Einrichtung Schritt für Schritt: einmalig und für jedes Repo, mit Prüfschritten | Wer es aufbaut |
| 6 | [06-betrieb-und-fehlersuche.md](06-betrieb-und-fehlersuche.md) | Täglicher Gebrauch, Fehlersuche und die Fehler, aus denen die heutigen Regeln entstanden sind | Im Betrieb |

Die bisherige [README des Repos](../../README.md) bleibt die kompakte Referenz (Tabellen, Befehle).
Dieses Tutorial ist die ausführliche Erklärung dazu.

---

## Das Ganze auf einen Blick

```mermaid
flowchart LR
    Ich(["👤 Ich"])
    subgraph GitHub
        Issue["Issue<br/>Label claude-queue"]
        Queue["Claude Queue<br/>claude-queue.yml"]
        Claude["Claude<br/>claude.yml"]
        PR["Pull Request<br/>von claude[bot]"]
        Vibe["Vibe Review<br/>vibe-review.yml"]
        Fix["Claude Fix<br/>claude-fix.yml"]
        Main[("main")]
    end
    subgraph Pi["Raspberry Pi"]
        Bridge["Matrix-Bridge<br/>bridge.py"]
    end
    Matrix["💬 Matrix-Raum<br/>Dev-Bot"]

    Ich -->|legt an| Issue
    Issue --> Queue -->|setzt Label claude| Claude
    Claude -->|öffnet| PR
    PR --> Vibe
    Vibe -->|APPROVE: mergt| Main
    Vibe -->|CHANGES: @claude| Fix
    Fix -->|pusht| PR
    Claude -. "### Rückfragen" .-> Bridge
    Bridge -->|meldet| Matrix
    Matrix -->|Antwort| Bridge
    Bridge -. "@claude Antwort" .-> Claude
    Main -->|merged| Queue
```

In einem Satz: **Ich schreibe Issues, Claude programmiert, Vibe prüft, und ich werde nur gerufen, wenn
Claude eine Frage hat oder sich Claude und Vibe nicht einigen.**

---

## Wie man das Tutorial nutzt

**Zum Nachbauen:** Kapitel 1 und 3 lesen (Verständnis und Rechte), dann Kapitel 5 abarbeiten. Kapitel 5 verweist an
jeder Stelle zurück, warum ein Schritt nötig ist.

**Zum Beibringen:** In dieser Reihenfolge vorgehen:

1. Kapitel 1, Diagramm „Das Ganze auf einen Blick“: Wer ist beteiligt?
2. Kapitel 2, Sequenzdiagramm „Der glückliche Weg“: Ein Issue läuft einmal durch.
3. Kapitel 3, Abschnitt „Die drei Schutzschichten“: Warum Claude nicht einfach alles darf.
4. Live vorführen: ein kleines Issue mit Label `claude` anlegen und im Tab *Actions* zusehen.
5. Kapitel 2, Abschnitt „Wenn es nicht glatt läuft“: Rückfragen, Notbremse, Konflikte.
6. Kapitel 4 nur bei Bedarf: wer selbst etwas ändern will.

Am Ende von Kapitel 5 stehen **Übungen**, mit denen man jeden Zweig des Ablaufs gezielt auslöst.

---

## Begriffe

| Begriff | Bedeutung |
|---|---|
| **Claude** | Claude Code von Anthropic, hier als GitHub Action `anthropics/claude-code-action@v1`. Schreibt Code. |
| **Vibe** | `mistral-vibe`, ein Kommandozeilen-Agent von Mistral. Hier nur als Reviewer, er darf nur Dateien lesen. |
| **Workflow** | Eine YAML-Datei unter `.github/workflows/`. GitHub startet sie bei bestimmten Ereignissen (Label, Kommentar, Push …). |
| **Composite Action** | Eine wiederverwendbare Folge von Schritten (`action.yml`), die Workflows mit `uses:` einbinden. Hier: die Toolchain. |
| **GitHub App** | Eine eigene Identität auf GitHub mit fest eingestellten Rechten. Sie erzeugt kurzlebige Tokens. Hier: Claude-App und Vibe-App. |
| **`GITHUB_TOKEN`** | Das Token, das GitHub jedem Workflow-Lauf automatisch gibt. Es läuft am Ende des Jobs ab. Aktionen damit starten **keine** weiteren Workflows. |
| **PAT** | Personal Access Token: ein Token, das in deinem Namen handelt. Hier nur für die Matrix-Bridge. |
| **Tag-Modus / Agent-Modus** | Die zwei Betriebsarten der Claude-Action. Tag-Modus: ausgelöst durch `@claude` oder Label, Claude führt einen Fortschrittskommentar. Agent-Modus: der Workflow gibt einen festen `prompt` vor. |
| **`needs-human`** | Label, das der Ablauf setzt, wenn er nicht mehr allein weiterkommt. Es löst die Matrix-Meldung aus. |
| **Notbremse** | Nach 3 Review-Runden mit „Changes requested“ bricht Vibe ab und ruft den Menschen. |
