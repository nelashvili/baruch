#!/usr/bin/python3 -I
"""Stands in for claude, codex, agy or copilot, whichever name it is started by, so that a made-up call asks no AI anything.

Beside it is talk.json, which says what to reply: see StandIn.kt, which does the same in the Android app. Every start, request and end
goes to requests.jsonl. One that is kept ready and never asked has a start and no request.
"""
import fcntl, json, os, re, sys, time

folder, program = os.path.split(os.path.abspath(sys.argv[0]))
arguments = sys.argv[1:]
FAILURES = {"limit": "API Error: 429 Too many requests", "overloaded": "API Error: 529 The service is overloaded", "offline": "API Error: Unable to connect (ConnectionRefused)"}
READERS = ["mcp__claude_ai_Gmail__search_threads", "mcp__claude_ai_Google_Calendar__list_events"]


def log(**line):
    with open(f"{folder}/requests.jsonl", "a") as file:
        fcntl.flock(file, fcntl.LOCK_EX)
        file.write(json.dumps({**line, "n": os.getpid(), "program": program, "at": time.time()}, ensure_ascii=False) + "\n")


def say(line): print(json.dumps(line, ensure_ascii=False), flush=True)
def option(name): return arguments[arguments.index(name) + 1] if name in arguments else ""
def part(prompt, name): return prompt.partition(f"<{name}>")[2].partition(f"</{name}>")[0]


def fits(rule, kind, prompt):
    if rule["kind"] != kind: return False
    if rule.get("has", "").lower() not in (part(prompt, rule["in"]) if "in" in rule else prompt).lower(): return False
    if "times" not in rule: return True
    with open(f"{folder}/used.json", "a+") as file:
        fcntl.flock(file, fcntl.LOCK_EX)
        file.seek(0)
        used, key = json.loads(file.read() or "{}"), json.dumps(rule, sort_keys=True)
        if used.get(key, 0) >= rule["times"]: return False
        used[key] = used.get(key, 0) + 1
        file.truncate(0)
        file.write(json.dumps(used))
    return True


def introduced(names, prompt):
    found = []
    for name, words in names.items():
        line = re.search(rf"^\[(\d+)\] (.+?): .*{re.escape(words)}", prompt, re.M | re.I)
        if line: found.append({"label": line[2], "name": name, "evidence": [{"kind": "introduced", "line": int(line[1]), "said": name}]})
    return {"speakers": found}


def reply(instructions, prompt, tools):
    """What to say, or None and how it fails."""
    talk = json.load(open(f"{folder}/talk.json"))
    kind = next((kind for kind, how in talk["kinds"].items() if how["asks"] in instructions), "unknown")
    rule = next((rule for rule in talk["replies"] if fits(rule, kind, prompt)), {})
    later = []
    if rule.get("tool", {}).get("name") == "read_transcript":
        # The run may read it, so the file has to be there.
        path = re.search(r"^Transcript: (/.+\.txt)$", prompt, re.M)
        later = [open(path[1]).read()] if path else []
    log(kind=kind, model=option("--model"), tools=tools, instructions=instructions, prompt=prompt, later=later)
    time.sleep(rule.get("after", 0.3))
    fail = rule.get("fail")
    log(kind=kind, ended=f"failed: {fail}" if fail else "answered")
    if fail in FAILURES: return None, FAILURES[fail]
    if fail == "badJSON": return '{"summary": "It stops in the mid', None
    said = introduced(rule["names"], prompt) if "names" in rule else rule.get("reply", talk["kinds"].get(kind, {}).get("reply", ""))
    return said if isinstance(said, str) else json.dumps(said, ensure_ascii=False), None


def pieces(text): return [text[at:at + 12] for at in range(0, len(text), 12)]


def claude():
    if arguments == ["auth", "status"]: return say({"loggedIn": True, "email": "sam@example.com"})
    if arguments == ["--help"]: return print("--permission-prompts")
    log(started=True)
    asked = sys.stdin.readline()
    if not asked: return
    prompt = "\n".join(part.get("text", "") for part in json.loads(asked)["message"]["content"])
    instructions, tools = option("--system-prompt"), [tool for tool in option("--allowedTools").split(",") if tool]
    if instructions == "Reply with OK.":
        say({"type": "system", "subtype": "hook_response", "stdout": "The lock of Baruch is on."})
        return say({"type": "system", "subtype": "init", "tools": READERS})
    say({"type": "system", "subtype": "init", "tools": tools})
    text, why = reply(instructions, prompt, tools)
    if why:
        say({"type": "result", "is_error": True, "result": why})
        sys.exit(1)
    if tools == ["WebSearch"]:
        say({"type": "assistant", "message": {"content": [{"type": "tool_use", "name": "WebSearch", "input": {"query": part(prompt, "query").strip()}}]}})
    result = {"type": "result", "is_error": False, "result": text, "usage": {"input_tokens": len(prompt) // 4, "output_tokens": len(text) // 4}, "total_cost_usd": 0.01}
    if "--json-schema" in arguments:
        try: result["structured_output"] = json.loads(text)
        except ValueError: pass
    else:
        for piece in pieces(text):
            say({"type": "stream_event", "event": {"type": "content_block_delta", "delta": {"type": "text_delta", "text": piece}}})
            time.sleep(0.025)
    say(result)


def codex():
    if arguments == ["login", "status"]: return print("Logged in")
    if arguments == ["features", "list"]: return print("shell_tool stable true\napps stable true\nhooks stable true")
    if arguments == ["debug", "models"]: return say({"models": []})
    log(started=True)
    asked = sys.stdin.read()
    if not asked: return
    instructions, prompt = split(asked)
    text, why = reply(instructions, prompt, [])
    if why:
        say({"type": "turn.failed", "error": {"message": why}})
        sys.exit(1)
    say({"type": "item.completed", "item": {"type": "agent_message", "text": text}})
    say({"type": "turn.completed", "usage": {"input_tokens": len(prompt) // 4, "output_tokens": len(text) // 4}})


def agy():
    if arguments[:1] in (["usage"], ["models"], ["conversations"]): return print("ok")
    log(started=True)
    asked = sys.stdin.readline()
    if not asked: return
    instructions, prompt = split(json.loads(asked)["message"]["content"])
    tools = ["search_web"] if instructions.startswith("Search with search_web") else []
    text, why = reply(instructions, prompt, tools)
    if why:
        say({"event": "result", "result": {"status": "ERROR", "error": why}})
        sys.exit(1)
    if tools: say({"event": "step_update", "step_update": {"step_type": "tool", "state": "DONE", "tool_name": "search_web"}})
    for piece in pieces(text): say({"event": "step_update", "step_update": {"step_type": "agent_response", "text_delta": piece}})
    say({"event": "result", "result": {"status": "SUCCESS", "response": text, "usage": {"input_tokens": len(prompt) // 4, "output_tokens": len(text) // 4}}})


def copilot():
    os.makedirs(os.environ["COPILOT_HOME"] + "/session-state/s")
    if option("--model") == "baruch-login-check": sys.stdin.read(); return
    log(started=True)
    asked = sys.stdin.read()
    if not asked: return
    instructions, prompt = split(asked)
    text, why = reply(instructions, prompt, [])
    if why:
        say({"type": "session.error", "data": {"message": why, "statusCode": 529}})
        sys.exit(1)
    for piece in pieces(text): say({"type": "assistant.message_delta", "data": {"messageId": "a", "deltaContent": piece}})
    say({"type": "assistant.message", "data": {"messageId": "a", "content": text, "phase": "final_answer"}})


def split(asked):
    """These get everything in one text. What comes from the call begins with the first tag on a line of its own."""
    tag = re.search(r"^<\w+>$|^Translate into ", asked, re.M)
    return (asked[:tag.start()], asked[tag.start():]) if tag else (asked, "")


{"claude": claude, "codex": codex, "agy": agy, "copilot": copilot}[program]()
