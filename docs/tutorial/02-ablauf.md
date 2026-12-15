# Kapitel 2: Der Ablauf im Detail

[← Architektur](01-architektur.md) · [Übersicht](README.md) · [Weiter: Rechte →](03-rechte.md)

Dieses Kapitel verfolgt ein Issue vom Anlegen bis zum Merge. Zuerst der glückliche Weg, dann jede Abzweigung:
Rückfragen, Änderungswünsche, Notbremse, Merge-Konflikte und die Warteschlange.

---

## 2.1 Gesamtablauf als Flussdiagramm

```mermaid
flowchart TD
    Start(["Ich lege ein Issue an"]) --> L{"Welches Label?"}
    L -->|claude-queue| Q["Claude Queue wartet,<br/>bis Claude frei ist"]
    L -->|claude| C
    Q -->|"setzt 'claude'<br/>(ältestes Issue zuerst)"| C["Claude liest Issue,<br/>CLAUDE.md und Code"]
    C --> I{"Infos<br/>ausreichend?"}
    I -->|nein| RF["Kommentar mit<br/>### Rückfragen"]
    RF --> MX["Bridge: ❓ in Matrix"]
    MX --> ANS["Ich antworte in Matrix<br/>(Antworten-Funktion)"]
    ANS --> AC["Bridge: '@claude Antwort …'<br/>als Kommentar im Issue"]
    AC --> C
    I -->|ja| IMPL["Claude setzt um, baut, testet,<br/>pusht Branch claude/issue-N-…"]
    IMPL --> PR["Claude öffnet PR<br/>'Closes #N'"]
    PR --> VR["Vibe Review"]
    VR --> NB{"Schon 3×<br/>'Changes requested'?"}
    NB -->|ja| NH["Label needs-human<br/>⚠️ Matrix-Meldung"]
    NB -->|nein| BH{"Branch hinter main?"}
    BH -->|ja| UB["Update branch"]
    UB -->|Konflikt| KF["'@claude Merge-Konflikt mit main'"]
    KF --> C
    UB -->|ok, neuer Push| VR
    BH -->|nein| VD{"Urteil von Vibe"}
    VD -->|APPROVE| MG["Freigabe + Squash-Merge,<br/>Branch gelöscht"]
    MG --> OK["✅ Matrix-Meldung<br/>Issue geschlossen"]
    OK --> Q
    VD -->|CHANGES| CR["Review 'Changes requested'<br/>'@claude bitte …'"]
    CR --> FX["Claude Fix setzt um und pusht"]
    FX --> PU{"Neuer Commit?"}
    PU -->|ja| VR
    PU -->|nein| NH
    NH --> ME(["Ich greife ein"])
```

---

## 2.2 Der glückliche Weg (Sequenzdiagramm)

So läuft ein Issue durch, wenn alles klappt. Links die Menschen und Dienste, rechts die Workflows.

```mermaid
sequenceDiagram
    autonumber
    actor Ich
    participant GH as GitHub
    participant Q as Claude Queue
    participant C as Claude (claude.yml)
    participant V as Vibe Review
    participant B as Bridge (Pi)
    participant M as Matrix

    Ich->>GH: Issue #42 anlegen, Label claude-queue
    GH->>Q: issues: labeled
    Q->>GH: Kein Issue mit 'claude', kein PR von claude[bot] offen?
    Q->>GH: Label claude-queue → claude (Token: Vibe-App)
    GH->>C: issues: labeled 'claude'
    C->>GH: Fortschrittskommentar "Claude is working…"
    Note over C: Toolchain installieren,<br/>Code lesen, umsetzen,<br/>bauen und testen
    C->>GH: git push claude/issue-42-… (Token: Claude-App)
    C->>GH: gh pr create … "Closes #42"
    GH->>V: pull_request: opened
    V->>V: Runden zählen (0), Branch aktuell
    V->>V: Diff → Vibe (Mistral), nur read_file
    V->>GH: Review APPROVE + gh pr merge --squash
    GH->>GH: Issue #42 geschlossen (Closes #42)
    GH->>Q: pull_request: closed
    Q->>GH: nächstes Issue mit claude-queue?
    B->>GH: Ereignisse abfragen (jede Minute)
    B->>M: ✅ PR gemerged: repo#43 …
```

### Was in den einzelnen Schritten genau passiert

**Schritte 1–4: Warteschlange.** `claude-queue.yml` prüft zwei Dinge über die GitHub-API:
offene Issues mit Label `claude` und offene PRs von `claude[bot]`. Ist beides null, nimmt es das **älteste** Issue
mit `claude-queue`, entfernt dieses Label und setzt `claude`. Das macht es mit dem Token der Vibe-App, damit das
Label-Ereignis `claude.yml` startet (mit `GITHUB_TOKEN` würde es das nicht, siehe [1.2](01-architektur.md#warum-so-viele-identitäten)).

**Schritt 5–6: Claude startet.** `claude.yml` prüft im `if:`, ob das Label `claude` heißt. Dann:

1. `actions/checkout@v6` mit `persist-credentials: false` und voller Historie.
2. Ein Schritt schreibt das Workflow-Token kurz in `.git/config`, damit die Action den Branch vorbereiten kann.
   Die Action entfernt es danach selbst wieder.
3. Die Toolchain-Action installiert PHP/.NET/Node und gibt die erlaubten Befehle aus.
4. `anthropics/claude-code-action@v1` tauscht per OIDC (`id-token: write`) ein Token der Claude-App ein, prüft, ob
   der Auslöser Schreibrechte hat (oder in `allowed_bots` steht), legt einen Fortschrittskommentar an und
   einen Branch `claude/issue-42-<zeitstempel>`.

**Schritt 7: Die Arbeit.** Claude liest das Issue, die `CLAUDE.md` und den Code, ändert Dateien, ruft die
freigegebenen Build- und Testbefehle auf und aktualisiert seinen Fortschrittskommentar.

**Schritte 8–9: Push und PR.** Committen und pushen erledigt Claude über Hilfsskripte der Action, die **nur den
eigenen Branch** pushen dürfen. Den PR öffnet Claude selbst mit `gh pr create`, weil die Action von sich aus nur einen
„Create PR“-Link anbietet. Das ist eine Regel aus dem Systemprompt in `claude.yml`.

**Schritte 10–12: Review.** `vibe-review.yml` erzeugt ein Token der Vibe-App, zählt die bisherigen Runden,
prüft, ob der Branch aktuell ist, schreibt den Diff nach `.vibe-review/pr.diff` und lässt Vibe mit dem Prompt aus
`vibe-review-prompt.md` urteilen. Vibe darf dabei **nur Dateien lesen**. Die erste Zeile der Antwort ist
`VERDICT: APPROVE` oder `VERDICT: CHANGES`. Den Rest erledigt ein Shell-Skript im Workflow, nicht Vibe selbst.

**Schritte 13–15: Merge und nächstes Issue.** Der Squash-Merge schließt das Issue über `Closes #42`.
Das Schließen des PRs startet die Warteschlange erneut.

**Schritte 16–17: Meldung.** Die Bridge sieht beim nächsten Abfragen das Ereignis `merged` und schreibt in Matrix.

---

## 2.3 Wenn Claude Rückfragen hat

Claude soll nicht raten. Fehlen Informationen, implementiert es **nichts** und beendet seine Antwort mit einem
Abschnitt `### Rückfragen`. Das ist eine feste Regel im Systemprompt von `claude.yml`.

```mermaid
sequenceDiagram
    autonumber
    actor Ich
    participant GH as GitHub (Issue #42)
    participant C as Claude (claude.yml)
    participant B as Bridge (Pi)
    participant M as Matrix-Raum

    C->>GH: Kommentar: "… ### Rückfragen 1. … 2. …"
    loop jede Minute
        B->>GH: neue Kommentare seit letztem Abruf?
    end
    B->>B: Kommentar von claude[bot] mit "### Rückfragen" gefunden
    B->>M: ❓ Rückfrage von Claude zu repo#42 (+ Fragen)
    B->>B: merkt sich: Matrix-Nachricht X ↔ repo#42
    Ich->>M: "Antworten" auf Nachricht X: "1. Ja … 2. …"
    M->>B: Nachricht mit Bezug auf X, Absender = MATRIX_OWNER
    B->>GH: Kommentar (als M4ddinPoe, per PAT):<br/>"@claude Antwort auf deine Rückfragen: …"
    B->>M: Reaktion ✅ an deiner Antwort
    GH->>C: issue_comment: created mit @claude
    C->>GH: setzt mit den Antworten um → PR
```

**Wichtige Details:**

- Die Bridge leitet **nur Antworten** (Matrix-Funktion *Antworten* oder Antwort im Thread) auf eine bekannte
  Rückfrage weiter. Eine normale Nachricht im Raum wird ignoriert. So kann man im Raum auch einfach reden.
- Sie leitet **nur Nachrichten von `MATRIX_OWNER`** (dir) weiter. Andere Raum-Mitglieder können Claude nicht steuern.
- Der Kommentar erscheint auf GitHub **als dein Kommentar**. Das ist Absicht: Nur Kommentare von Konten mit
  Schreibrechten starten Claude.
- Während Claude auf Antworten wartet, trägt das Issue weiter das Label `claude`. Die Warteschlange gilt damit als
  „beschäftigt“ und startet kein weiteres Issue.
- Statt über Matrix kannst du auch direkt im Issue antworten. Der Kommentar muss `@claude` enthalten. Ein
  **bearbeiteter** Kommentar startet Claude nicht, nur ein neuer.

---

## 2.4 Wenn Vibe Änderungen verlangt (Review-Schleife)

```mermaid
sequenceDiagram
    autonumber
    participant V as Vibe Review
    participant GH as GitHub (PR #43)
    participant F as Claude Fix
    participant B as Bridge
    participant M as Matrix

    V->>GH: Review "Changes requested":<br/>"@claude bitte folgende Punkte … 1. … 2. …"
    GH->>F: pull_request_review: submitted<br/>(state = changes_requested, Autor = Vibe-App)
    F->>F: Checkout PR-Branch, Toolchain
    F->>F: Claude bekommt den Review-Text als Auftrag
    alt Claude setzt um
        F->>GH: git push (Claude-App) + gh pr comment "Geändert: …"
        GH->>V: pull_request: synchronize → nächste Runde
    else Claude hält einen Punkt für falsch / Fehler
        F->>GH: gh pr comment "Punkt 2 nicht umgesetzt, weil …"
        F->>GH: kein neuer Commit erkannt → Label needs-human
        B->>M: ⚠️ Claude und Vibe einigen sich nicht
    end
```

**Warum `@claude` im Review-Text, obwohl Claude Fix gar nicht auf `@claude` reagiert?**
Claude Fix reagiert auf den *Review-Status* „Changes requested“ von der Vibe-App, nicht auf den Text. Das `@claude`
steht für Menschen lesbar im PR, und `claude.yml` ignoriert Reviews von Bots ausdrücklich
(`github.event.review.user.type != 'Bot'`), damit nicht beide Workflows gleichzeitig auf dasselbe Review losgehen.

**Warum „kein neuer Commit → needs-human“?** Wenn Claude nichts pusht, gibt es kein `synchronize`-Ereignis, also
startet Vibe nicht neu. Der PR würde stumm liegen bleiben. Der letzte Schritt von `claude-fix.yml` vergleicht daher
den Commit vor und nach dem Lauf und holt im Zweifel den Menschen.

---

## 2.5 Die Notbremse

Zwei KIs können sich endlos im Kreis drehen. Deshalb zählt `vibe-review.yml` **vor** jedem Review, wie oft die
Vibe-App schon „Changes requested“ geschrieben hat.

```mermaid
flowchart LR
    R1["Runde 1<br/>CHANGES"] --> F1["Fix 1"] --> R2["Runde 2<br/>CHANGES"] --> F2["Fix 2"] --> R3["Runde 3<br/>CHANGES"] --> F3["Fix 3"] --> X{"Zählung = 3"}
    X --> NH["needs-human<br/>+ Kommentar<br/>+ Job rot"]
    R1 -.->|APPROVE| OK["Merge"]
    R2 -.->|APPROVE| OK
    R3 -.->|APPROVE| OK
```

- Gezählt werden nur Reviews mit Status `CHANGES_REQUESTED` von einem Login, das mit `m4ddin-vibe-reviewer` beginnt.
- Freigaben zählen nicht, weil ein PR nach „Update branch“ erneut geprüft und eventuell erneut freigegeben wird.
- Die Notbremse greift bei **jedem** weiteren Push erneut. Willst du nach `needs-human` Claude noch einmal ranlassen,
  musst du danach selbst mergen oder die Zählung umgehen (z. B. PR schließen und neu anlegen).

---

## 2.6 Merge-Konflikte und veraltete Branches

Wenn mehrere PRs offen sind oder du selbst auf `main` pushst, liegt ein PR-Branch irgendwann hinter `main`.

```mermaid
sequenceDiagram
    autonumber
    participant Main as main
    participant S as Claude PR Sync
    participant Sh as sync-pr-branch.sh
    participant GH as GitHub (PR #43)
    participant C as Claude (claude.yml)
    participant V as Vibe Review

    Main->>S: push auf main
    S->>GH: offene, nicht-Draft-PRs von claude[bot], die hinter main liegen?
    S->>Sh: sync-pr-branch.sh 43
    Sh->>GH: PUT /pulls/43/update-branch
    alt kein Konflikt
        GH->>V: synchronize → Vibe prüft gegen aktuelles main
    else Konflikt
        Sh->>GH: schon 2 Konflikt-Hinweise?
        alt weniger als 2
            Sh->>GH: Kommentar (Vibe-App): "@claude Merge-Konflikt mit main: …"
            GH->>C: issue_comment mit @claude (Bot erlaubt über allowed_bots)
            C->>GH: git fetch, git merge origin/main, Konflikte lösen, testen, pushen
            GH->>V: synchronize → Vibe prüft
        else 3. Konflikt
            Sh->>GH: Label needs-human + Kommentar
        end
    end
```

**Warum braucht es `claude-pr-sync.yml` überhaupt, wenn `vibe-review.yml` den Branch auch aktualisiert?**
Vibe läuft nur, wenn am PR etwas passiert. Ein PR mit Merge-Konflikt bekommt von GitHub kein
`synchronize`-Ereignis, wenn sich `main` ändert. Ohne den Sync-Workflow würde niemand den Konflikt bemerken.
Umgekehrt prüft Vibe vor jedem Review, ob der Branch aktuell ist. So wird immer der Stand bewertet, der nach dem Merge
tatsächlich auf `main` landen würde.

---

## 2.7 Die Warteschlange im Detail

```mermaid
stateDiagram-v2
    [*] --> Wartet: Ich setze claude-queue
    Wartet --> InArbeit: Queue — Claude frei,<br/>ältestes Issue
    [*] --> InArbeit: Ich setze claude direkt<br/>(überholt die Schlange)
    InArbeit --> Rückfrage: ### Rückfragen
    Rückfrage --> InArbeit: @claude Antwort
    InArbeit --> PROffen: PR von claude[bot]
    PROffen --> PROffen: Vibe CHANGES / Claude Fix
    PROffen --> Erledigt: Merge (Closes #N)
    PROffen --> Mensch: needs-human
    Mensch --> Erledigt: ich merge oder schließe
    Erledigt --> [*]

    note right of InArbeit
        Label 'claude' am Issue
        Queue ist blockiert
    end note
    note right of PROffen
        offener PR von claude[bot]
        Queue ist blockiert
    end note
```

**Wann gilt Claude als „frei“?** Wenn **gleichzeitig**

1. kein offenes Issue das Label `claude` trägt und
2. kein offener PR von `claude[bot]` existiert (auch keiner mit `needs-human`, auch kein Draft).

**Warum so streng?** Jedes Issue soll auf dem aktuellen `main` beginnen, das bereits die Änderungen des
vorherigen Issues enthält. Das vermeidet die meisten Merge-Konflikte und macht die Reviews leichter.

**Wann läuft die Warteschlange?** Bei jedem Label-Wechsel, beim Schließen eines Issues, beim Schließen oder Mergen eines
PRs und von Hand (*Actions → Claude Queue → Run workflow*). Die `concurrency`-Gruppe sorgt dafür, dass nie zwei
Durchläufe gleichzeitig entscheiden.

**Typischer Hänger:** Ein Issue trägt noch `claude`, obwohl es erledigt ist (z. B. PR ohne `Closes #N` gemergt).
Label entfernen oder Issue schließen, dann läuft die Schlange weiter.

---

## 2.8 Nachsteuern von Hand

Du kannst jederzeit eingreifen:

| Was du tust | Was passiert |
|---|---|
| Kommentar `@claude …` im Issue | Claude startet im Issue (Tag-Modus) |
| Kommentar `@claude …` im PR | Claude arbeitet auf dem PR-Branch und pusht dorthin, Vibe prüft danach neu |
| Eigenes Review mit `@claude …` | wie oben (`claude.yml`, weil der Autor kein Bot ist) |
| PR auf **Draft** stellen | Vibe überspringt ihn, PR Sync auch |
| Label `needs-human` entfernen | Nur die Markierung weg. Die Notbremse zählt trotzdem weiter. |
| Selbst mergen | Queue startet das nächste Issue |

[← Architektur](01-architektur.md) · [Übersicht](README.md) · [Weiter: Rechte →](03-rechte.md)
