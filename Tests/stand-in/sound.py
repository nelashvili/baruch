#!/usr/bin/env python3
"""Makes the sound of a made-up call: sound.py <talk.json> <kinds.json> <folder>. Writes me.wav, them.wav and the talk with its real end there.

"after" of a line is when the phone hears of it, so here it is about when it was said to the end.
"""
import json, os, subprocess, sys, tempfile, wave

RATE = 48_000
talk = json.load(open(sys.argv[1]))
talk["kinds"] = json.load(open(sys.argv[2]))
folder = sys.argv[3]
tracks, end = {True: bytearray(), False: bytearray()}, 0.0
with tempfile.TemporaryDirectory() as made:
    for number, line in enumerate(talk["lines"]):
        voice = "Carmit" if line.get("language") == "HEBREW" else "Daniel" if line["me"] else {1: "Samantha", 2: "Rishi"}[line["voice"]]
        file = f"{made}/{number}.wav"
        subprocess.run(["say", "-v", voice, "-o", file, f"--data-format=LEI16@{RATE}", line["text"]], check=True)
        with wave.open(file) as sound: said = sound.readframes(sound.getnframes())
        start = max(line["after"] - len(said) / 2 / RATE, end + 0.7)
        track = tracks[line["me"]]
        track += bytes(max(0, int(start * RATE) * 2 - len(track))) + said
        end = line["ended"] = start + len(said) / 2 / RATE
talk["end"] = max(talk["end"], end + 3)
for is_me, name in ((True, "me"), (False, "them")):
    with wave.open(os.path.join(folder, name + ".wav"), "w") as sound:
        sound.setnchannels(1); sound.setsampwidth(2); sound.setframerate(RATE)
        # Real sound goes on, also when nobody speaks.
        sound.writeframes(bytes(tracks[is_me]) + bytes(max(0, int(talk["end"] * RATE) * 2 - len(tracks[is_me]))))
json.dump(talk, open(os.path.join(folder, "talk.json"), "w"), ensure_ascii=False)
