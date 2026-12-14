#!/usr/bin/env python3
"""claude-matrix-bridge: verbindet den Claude-Workflow auf GitHub mit einem Matrix-Raum.

GitHub -> Matrix (Polling alle POLL_SECONDS, kein offener Port noetig):
  * Rueckfragen von Claude: Kommentar von claude[bot] mit dem Abschnitt "### Rückfragen"
  * Label "needs-human" an Issue oder PR: Claude und Vibe einigen sich nicht
  * PR gemerged oder ohne Merge geschlossen
Matrix -> GitHub:
  * Deine Antwort (Matrix-"Antworten" auf eine Rueckfrage) wird als "@claude ..."-Kommentar
    ins Issue geschrieben. Das startet Claude mit deiner Antwort neu.

Konfiguration ueber Umgebungsvariablen, siehe env.example.
"""
import asyncio
import json
import logging
import os
import time
from pathlib import Path

import requests
from nio import AsyncClient, MegolmEvent, RoomMessageText

log = logging.getLogger("bridge")

GH_TOKEN = os.environ["GH_TOKEN"]
OWNER = os.environ.get("GH_OWNER", "M4ddinPoe")
REPOS = os.environ["GH_REPOS"].split()
CLAUDE_LOGIN = os.environ.get("CLAUDE_LOGIN", "claude[bot]")
NEEDS_HUMAN = os.environ.get("NEEDS_HUMAN_LABEL", "needs-human")
QUESTION_MARKER = os.environ.get("QUESTION_MARKER", "### Rückfragen")
POLL_SECONDS = int(os.environ.get("POLL_SECONDS", "60"))

MATRIX_HS = os.environ["MATRIX_HS"]          # https://matrix.example.org
MATRIX_USER = os.environ["MATRIX_USER"]      # @dev-bot:example.org
MATRIX_TOKEN = os.environ["MATRIX_TOKEN"]
MATRIX_ROOM = os.environ["MATRIX_ROOM"]      # !raumid (unverschluesselt; ab Raumversion 12 ohne :server)
MATRIX_OWNER = os.environ["MATRIX_OWNER"]    # @maddin:example.org, nur dessen Antworten zaehlen

STATE_DIR = Path(os.environ.get("STATE_DIRECTORY", "/var/lib/claude-matrix-bridge"))
STATE_FILE = STATE_DIR / "state.json"

API = "https://api.github.com"
gh = requests.Session()
gh.headers.update({
    "Authorization": f"Bearer {GH_TOKEN}",
    "Accept": "application/vnd.github+json",
    "X-GitHub-Api-Version": "2022-11-28",
})

state = {"repos": {}, "seen_questions": {}, "map": {}}
client: AsyncClient


def load_state():
    global state
    if STATE_FILE.exists():
        state = json.loads(STATE_FILE.read_text())
    for key in ("repos", "seen_questions", "map"):
        state.setdefault(key, {})


def save_state():
    # Mapping Matrix-Nachricht -> Issue auf die letzten 500 begrenzen
    if len(state["map"]) > 500:
        state["map"] = dict(list(state["map"].items())[-500:])
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    tmp = STATE_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(state, ensure_ascii=False, indent=1))
    tmp.replace(STATE_FILE)


def gh_get(path, **params):
    r = gh.get(API + path, params=params, timeout=30)
    r.raise_for_status()
    return r.json()


def gh_post(path, body):
    r = gh.post(API + path, json=body, timeout=30)
    r.raise_for_status()
    return r.json()


def poll_repo(repo):
    """Liefert neue Meldungen als Liste von (text, (repo, nummer) oder None)."""
    full = f"{OWNER}/{repo}"
    rs = state["repos"].setdefault(repo, {})
    msgs = []

    # 1) Issue-/PR-Events: Labels, Merge, Schliessen
    events = gh_get(f"/repos/{full}/issues/events", per_page=100)
    last = rs.get("last_event_id")
    if events:
        newest = max(e["id"] for e in events)
        rs["last_event_id"] = max(newest, last or 0)
    if last is not None:  # beim allerersten Lauf nur den Stand merken
        for e in sorted((e for e in events if e["id"] > last), key=lambda e: e["id"]):
            issue = e.get("issue") or {}
            num, title, url = issue.get("number"), issue.get("title", ""), issue.get("html_url", "")
            is_pr = "pull_request" in issue
            if e["event"] == "labeled" and (e.get("label") or {}).get("name") == NEEDS_HUMAN:
                msgs.append((f"⚠️ Claude und Vibe einigen sich nicht, bitte eingreifen:\n"
                             f"{full}#{num} {title}\n{url}", None))
            elif e["event"] == "merged" and is_pr:
                msgs.append((f"✅ PR gemerged: {full}#{num} {title}\n{url}", None))
            elif e["event"] == "closed" and is_pr:
                pr = gh_get(f"/repos/{full}/pulls/{num}")
                if not pr.get("merged_at"):
                    msgs.append((f"🚫 PR ohne Merge geschlossen: {full}#{num} {title}\n{url}", None))

    # 2) Rueckfragen von Claude in Kommentaren (auch nachtraeglich bearbeitete)
    since = rs.get("comments_since")
    started = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() - 10))
    if since:
        comments = gh_get(f"/repos/{full}/issues/comments", since=since,
                          sort="updated", direction="asc", per_page=100)
        for c in comments:
            if (c.get("user") or {}).get("login") != CLAUDE_LOGIN:
                continue
            body = c.get("body") or ""
            idx = body.find(QUESTION_MARKER)
            if idx < 0:
                continue
            questions = body[idx + len(QUESTION_MARKER):].strip()
            key = str(c["id"])
            if not questions or state["seen_questions"].get(key) == questions:
                continue
            state["seen_questions"][key] = questions
            num = int(c["issue_url"].rsplit("/", 1)[1])
            msgs.append((f"❓ Rückfrage von Claude zu {full}#{num}:\n\n{questions}\n\n"
                         f"{c['html_url']}\n↩️ Antworte direkt auf diese Nachricht.", (repo, num)))
    rs["comments_since"] = started
    return msgs


async def send(text):
    resp = await client.room_send(MATRIX_ROOM, "m.room.message", {"msgtype": "m.text", "body": text},
                                  ignore_unverified_devices=True)
    event_id = getattr(resp, "event_id", None)
    if event_id:
        log.info("Gesendet: %s", text.splitlines()[0])
    else:
        log.error("Senden in %s fehlgeschlagen: %s", MATRIX_ROOM, resp)
    return event_id


async def poll_loop():
    while True:
        for repo in REPOS:
            # Stand vor dem Abfragen sichern: Scheitert das Senden, wird er zurueckgesetzt und
            # die Meldungen kommen beim naechsten Durchlauf erneut.
            before = json.loads(json.dumps({"repo": state["repos"].get(repo, {}),
                                            "seen": state["seen_questions"]}))
            try:
                msgs = await asyncio.to_thread(poll_repo, repo)
                if msgs:
                    log.info("%s: %d neue Meldung(en)", repo, len(msgs))
                for index, (text, link) in enumerate(msgs):
                    event_id = await send(text)
                    if not event_id:
                        # Lieber eine Meldung doppelt als gar nicht: schon gesendete dieses
                        # Durchlaufs (index > 0) kommen beim naechsten Mal noch einmal.
                        state["repos"][repo] = before["repo"]
                        state["seen_questions"] = before["seen"]
                        log.warning("%s: Senden fehlgeschlagen, neuer Versuch in %d s (%d davon schon gesendet)",
                                    repo, POLL_SECONDS, index)
                        break
                    if link:
                        state["map"][event_id] = list(link)
                save_state()
            except Exception:
                log.exception("Fehler beim Abfragen von %s", repo)
        await asyncio.sleep(POLL_SECONDS)


def strip_reply_fallback(body):
    """Entfernt das von Matrix-Clients vorangestellte Zitat ("> ...") einer Antwort."""
    lines = body.splitlines()
    while lines and lines[0].startswith(">"):
        lines.pop(0)
    return "\n".join(lines).strip()


def reply_target(event):
    """Event-ID der Nachricht, auf die geantwortet wurde (normale Antwort oder Thread)."""
    relates = event.source.get("content", {}).get("m.relates_to", {}) or {}
    target = (relates.get("m.in_reply_to") or {}).get("event_id")
    if relates.get("rel_type") == "m.thread":
        # Antwort im Thread: der Thread-Start ist die Rueckfrage
        return relates.get("event_id") or target
    return target


async def on_message(room, event):
    if room.room_id != MATRIX_ROOM or event.sender == MATRIX_USER:
        return
    if event.sender != MATRIX_OWNER:
        log.info("Nachricht von %s ignoriert: nur %s (MATRIX_OWNER) wird weitergeleitet",
                 event.sender, MATRIX_OWNER)
        return
    target = reply_target(event)
    if not target:
        log.info("Nachricht ignoriert: keine Antwort auf eine Rueckfrage (bitte \"Antworten\" benutzen)")
        return
    if target not in state["map"]:
        log.info("Antwort ignoriert: %s ist keine bekannte Rueckfrage", target)
        return
    repo, num = state["map"][target]
    answer = strip_reply_fallback(event.body)
    if not answer:
        return
    try:
        await asyncio.to_thread(gh_post, f"/repos/{OWNER}/{repo}/issues/{num}/comments",
                                {"body": f"@claude Antwort auf deine Rückfragen:\n\n{answer}"})
        log.info("Antwort an %s#%s weitergeleitet", repo, num)
        key = "✅"
    except Exception:
        log.exception("Kommentar an %s#%s fehlgeschlagen", repo, num)
        key = "❌"
    await client.room_send(MATRIX_ROOM, "m.reaction", {
        "m.relates_to": {"rel_type": "m.annotation", "event_id": event.event_id, "key": key}})


async def on_encrypted(room, event):
    if room.room_id == MATRIX_ROOM:
        log.warning("Verschluesselte Nachricht von %s kann nicht gelesen werden. "
                    "Der Raum muss unverschluesselt sein.", event.sender)


async def main():
    global client
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    logging.getLogger("nio").setLevel(logging.WARNING)
    load_state()
    client = AsyncClient(MATRIX_HS, MATRIX_USER)
    client.access_token = MATRIX_TOKEN
    client.user_id = MATRIX_USER
    await client.join(MATRIX_ROOM)
    await client.sync(timeout=10000, full_state=True)  # alte Nachrichten nicht erneut verarbeiten
    client.add_event_callback(on_message, RoomMessageText)
    client.add_event_callback(on_encrypted, MegolmEvent)
    room = client.rooms.get(MATRIX_ROOM)
    if room is None:
        log.error("Dev-Bot ist nicht im Raum %s", MATRIX_ROOM)
    elif room.encrypted:
        log.warning("Raum %s ist verschluesselt: Antworten darin kann die Bridge nicht lesen. "
                    "Bitte einen unverschluesselten Raum verwenden.", MATRIX_ROOM)
    poller = asyncio.create_task(poll_loop())
    poller.add_done_callback(lambda t: t.cancelled() or log.error("Abfrage beendet: %r", t.exception()))
    log.info("Bridge laeuft fuer %s", ", ".join(REPOS))
    await client.sync_forever(timeout=30000)


if __name__ == "__main__":
    asyncio.run(main())
