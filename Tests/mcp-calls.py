"""Writes made-up saved calls to a folder, for Tests/mcp-check.sh: one that just ended, two older ones, and a private one about zanzibar."""
import json, pathlib, sys, time, uuid

folder = pathlib.Path(sys.argv[1])
now = time.time() - 978307200  # Seconds since 2001, as Swift writes them.


def call(title, ago, lines, summary, decisions, items, private=False, hebrew=False):
    began = now - ago
    it = dict(id=str(uuid.uuid4()).upper(), title=title, appName="Zoom", began=began, duration=1500, isHebrew=hebrew, language="hebrew" if hebrew else "english",
              userName="Dana", participants=[], background="", notes=dict(summary="", decisions=[], followUps=[]),
              transcript=[dict(id=str(uuid.uuid4()).upper(), isMe=who is None, time=began + 20 * n, text=text, **({"name": who} if who else {})) for n, (who, text) in enumerate(lines)],
              final=dict(summary=summary, decisions=decisions, actionItems=[dict(task=t, owner=o, due=d) for t, o, d in items]))
    if private:
        it["isPrivate"] = True
    place = folder / ("PrivateCalls" if private else "Calls")
    place.mkdir(parents=True, exist_ok=True)
    (place / (it["id"] + (".baruch-private.json" if private else ".json"))).write_text(json.dumps(it, ensure_ascii=False))


call("Database for the orders service", 1600, [("Omer", "SQLite locks up when two workers write."), (None, "Then let's move the orders service to Postgres."), ("Omer", "Agreed. Can you do it by Friday?"), (None, "Yes, by Friday.")],
     "The orders service moves from SQLite to Postgres.", ["Move the orders service to Postgres"], [("Move the orders service to Postgres", "Dana", "Friday")])
call("Weekly", 3 * 86400, [("Noa", "We could try MySQL one day."), (None, "Not now.")], "Nothing was decided about the database.", [], [])
call("תכנון הרבעון", 5 * 86400, [("עומר", "הסכמנו על התקציב לשיווק.")], "סוכם על התקציב.", ["התקציב אושר"], [], hebrew=True)
call("Project zanzibar", 900, [("Noga", "Zanzibar is the code name for buying Falcon Labs.")], "Zanzibar is the purchase of Falcon Labs.", ["Buy Falcon Labs"], [], private=True)
