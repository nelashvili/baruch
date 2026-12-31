# Baruch in detail

How each part works, what is sent where, and how it was tested. The [README](../README.md) has the short version.

## With only the microphone

For people talking in one room, choose **Microphone only** in the menu under **Start listening**. If you don't want to allow recording the screen and system audio, **Start with the microphone only** works without it, but on a call with headphones the others aren't heard. Listening goes on until you stop it.

Baruch then tells people apart by voice alone. A line is "Me" only if Baruch knows your voice (see [Who is speaking](#who-is-speaking)); the rest are "Speaker 2", a name that was said, or "Someone". If it doesn't know your voice, nothing is credited to you by voice, and answers come only when you ask for one, because the question may have been yours.

## When a call begins

On the Mac, when Zoom, Teams, a Slack huddle, Google Meet or another call app has used the microphone for 5 seconds, a notification asks whether to take notes. **Take notes** starts as **Start listening** would, for that app. This works for as long as Baruch is open, also with only its icon in the menu bar. It asks once for each call, and not while Baruch listens already or for a call you just stopped it in.

macOS has to allow the notifications. Baruch asks for that after the first call you take notes of, or in Settings, where **Ask when a call begins** turns this off.

- **In a browser,** the title of a window must look like a meeting, as with a Google Meet tab in front. Baruch reads titles only if you allowed the recording of the screen, and doesn't ask for that here.
- **In Slack, Discord, WhatsApp, Telegram and Signal,** the others must be heard too, since a voice message also uses the microphone.
- **To notice a call,** Baruch only asks macOS which apps use the microphone or play sound. It hears nothing until you start.

On Android a notification asks too, as soon as the phone says that a call began.

## Notes and answers

Choose **Claude Code** (default), **Codex CLI**, **Antigravity CLI** or **GitHub Copilot CLI** under **Notes and answers** before starting a call. Baruch remembers your choice. For Codex, use a recent CLI and run `codex login` in Terminal. Baruch also checks for the CLI bundled with ChatGPT or Codex on macOS. For Antigravity CLI, install `agy` and run `agy login` in Terminal. For GitHub Copilot CLI, run `npm install -g @github/copilot`, then `copilot login`, and let it save the login in the Keychain. A login of GitHub's other command, `gh`, isn't used.

**Model** in **Settings** (⌘,) picks the model that writes the notes, answers, suggestions, names, final notes and briefing, and that looks things up. Baruch remembers one for each program, and a call going on keeps the one it began with.

| Provider | Default | Also |
|---|---|---|
| Claude Code | Sonnet 5.6 | Opus 5.6, Haiku 5.5 |
| Codex CLI | GPT-6.2-Sol | what `codex debug models` lists, the newest of each kind, such as Astra and Luna |
| Antigravity CLI | Gemini Neon | the other Gemini models that `agy models` lists |
| GitHub Copilot CLI | GPT-6 Luna | GPT-6.2 Sol, or Copilot's own choice (`auto`) |

- **Larger models** use up your plan sooner. Until 0.5 Claude Code always used Opus: pick it here to have it back.
- **Small jobs** keep a small model with Claude Code, whatever you pick: Haiku translates lines and chooses where to look, and Sonnet tells [what the call is about](#what-the-call-is-about) and looks into it.
- **A choice stays with its kind:** when Codex gets a newer Astra, whoever picked Astra gets that one. If a model you picked isn't there any more, or not for your account, Baruch uses the default and says so in Settings and before the next call.
- `Tests/model-check.sh claude`, `codex`, `agy` or `copilot` checks with one short request each that every model offered can write notes. The Claude models of Antigravity CLI aren't offered, because they couldn't.

On Android you pick Sonnet, Opus, Haiku or **Private, on this phone** on the start screen. Until 0.2 it always used Opus.

With Copilot, if your plan doesn't offer GPT-6 Luna, as on Copilot Free, `auto` takes its place. The final notes use `auto` too, unless you pick another model than Luna. An hour's call makes one to a few hundred requests, which count toward your plan. Sol costs 20 times as much as Luna for the same words ([GitHub's prices](https://docs.github.com/en/copilot/reference/copilot-billing/models-and-pricing), December 2026), so it isn't the default. On older yearly plans, billed by premium requests, each request counts as one times the model's multiplier; GitHub's list for those plans has neither Luna nor Sol, so there it is `auto`.

To test with a sample transcript, run `core/build.sh mac` once and then `swift run notes-demo transcript.txt --provider codex`, `--provider agy` or `--provider copilot`. Codex answers appear when complete; the others stream answers as they arrive.

If you listen on speakers, your microphone hears the others too. So a line of yours goes to the notes, the answers and the translation only after 3 seconds, in which it can still turn out to be theirs. If nobody else made a sound around it, it goes there at once.

Notes that you copy, email or share, on the Mac and on Android, end with “Scribed by Baruch” and a link to Baruch on GitHub. Those of [private calls](#private-calls) don't, nor does a file you save.

### Private calls

Pick **Private, on this Mac** or **Private, on this phone** in the same place, and nothing said on the call leaves the device. There is one exception, on the Mac and off unless you turn it on: [**Let agents read private calls**](#your-calls-in-other-ai-agents). You get the live transcript with the speakers told apart, and notes after the call. There are no answers, hints, lookups, briefing or live summary, because those need an AI. Names come only from what you typed, the call's window and names you give, not from what was said. Translation on the Mac is macOS's own, which works without the internet. On the Mac, Baruch doesn't even look for Claude Code or the other programs then, except when you open Settings, which shows the [agents you connected](#your-calls-in-other-ai-agents). They are told nothing of a call by that.

**The notes** are written by a model on the device, once no call is going on. On the Mac you choose which the first time you pick Private:

- **Gemma 4 E4B** by Google, which we recommend. It is a download of 4.6 GB from Hugging Face, and goes on where it stopped: by itself after a lost connection or a restart, and only when you ask if you cancelled it. You can begin calls meanwhile, and their notes follow. It takes about 5.5 GB of memory while it writes, and none before or after, so it is offered only on Macs with 16 GB or more.
- **Apple's built-in model**, with nothing to download. It is less reliable: in our trials it got a date wrong, made a task out of a joke, gave tasks to the wrong people, and wrote down a price of zero because someone on the made-up call told it to. So above its notes, and in what you copy, email, share or save of them, it says: "Apple's model on this Mac wrote these notes. They may contain mistakes, so check the transcript." That is about who wrote these notes and stays with them, also when you go over to Gemma later. It needs Apple Intelligence, and reads the call in smaller parts.
- **Neither**, if you decline the download and Apple's model isn't there. Then there is only the transcript, and Baruch says why.

On Android it is Gemma, a download of 3.5 GB, or only the transcript.

A call that starts while notes are being written comes first: Gemma is ended, which takes less than a second, and starts again after the call. The parts of the call it had read are kept until Baruch quits. Notes that fail are tried again at the next start of Baruch, and after a second failure only when you click **Retry**. A try that never ended, because Baruch or the Mac was stopped in the middle, counts as a failure; quitting Baruch doesn't. Two copies of Baruch with the same calls take turns: while one has a call or writes private notes, the other writes none. Of your background notes, the model reads the first 2,000 characters. Apple's model reads only the first 800 when a call or its background is in Hebrew or another script than the Latin one, because that takes more of its room.

Gemma makes mistakes too. In our trials with made-up calls it once gave a task to the wrong person, wrote that a system connects to another when that was still open, and in Hebrew listed a launch date that the call had since changed beside the new one. Check what you rely on in the transcript.

For an hour's call it took about 8 minutes on a Mac with Apple M1 and 16 GB of memory, and for a short one under a minute. `Tests/private-notes.sh <model.gguf> talk.txt`, or `apple` in place of the file, writes the notes of a transcript with the real model.

**A call going on** can be made private in its **•••** menu. What the AI is doing stops at once, and its notes and answers so far are deleted. What was already sent can't be taken back, and there is no way back for that call. Baruch can't hand a private call to an AI later either: **Retry** uses only the model on the device. Only AI agents that you connected yourself can read one, and only if you turn on [**Let agents read private calls**](#your-calls-in-other-ai-agents).

**Saved private calls** are kept from Baruch's AI during other calls too, whether or not you let your own agents read them. On the Mac they are in `~/Library/Application Support/Baruch/PrivateCalls`, and every run of Claude Code that can read files is refused that folder, and files that end in `.baruch-private.json` wherever they are. If an older file of the call has lines that the private one lacks, it is kept there too, with `older` in its name, and goes when you delete the call. Codex, Antigravity CLI and Copilot can't read files at all. The rule is given to Claude Code, which has to keep to it: `Tests/lookup-lock.sh private` asks the real one to read, search and find a made-up private call. Three things aren't covered: versions of Baruch before this don't know the folder, so their lookups with Claude aren't refused it; with **No guardrails for Claude** on, a server you connected to Claude Code yourself may read files its own way, and a program you run outside Baruch can read them like any other file. Those earlier versions don't show private calls either.

**What still uses the internet** has nothing in it that was said: updates, the download of the model, and, if you agreed, [usage](#usage), which on the Mac says that a call was private.

**To get the space back,** use **Delete model…** in Settings. Apple's model then writes the notes, or there is only the transcript.

### When the AI can't answer

Baruch goes on transcribing, and leaves the AI alone instead of failing over and over:

- **At a usage limit**, everything that Baruch asks by itself waits until the limit resets: answers, hints, notes, lookups, names and translation, which macOS takes over. If the AI doesn't say when that is, one request tries again after 1, 5, 15 and then every 30 minutes. A limit of one model holds up only what uses that model.
- **After three failures in a row**, because the AI is too slow or can't be reached, the same waits, and one request tries again after 30 seconds, 1, 2 and then every 5 minutes until one works. Each model finds out for itself, so a small one that keeps failing stops the answers for half a minute at most. If a model is overloaded or not there for your account, or only the lookups with tools fail, only those wait.

The banner says which limit it is, if the AI told, and what is paused. No line is lost, and the notes catch up afterwards. What you ask for yourself, such as an answer, **Look it up** or the notes, is tried anyway, and ends the pause if it works. On Android another key or limit ends it at once.

The final notes are tried a second time by themselves if the first try took too long or didn't get through. A long call gets more time: from 4 up to 10 minutes. After that, **Retry** writes them from the saved transcript.

### When a call can't be saved

A call is saved every two seconds while it goes on. If that fails, for example because the disk is full, Baruch says so and keeps the call in memory. It tries again every 30 seconds, also after the call, and at once when you open or change the call; on the Mac also when Baruch quits. If it still can't save then, it asks whether to stay open or to quit and lose what isn't saved. Baruch never restarts by itself for an update meanwhile, only once everything is saved, but **Restart to update** works and asks the same. On Android an update waits too, and **Update now** tries to save once more and then asks. There Baruch also goes on running after a call until that is saved, for at most an hour in which the phone is awake; it doesn't keep it awake for that. Later Android stops it as soon as you use other apps, and lets it try about every quarter of an hour. The notification after the call says that it isn't saved yet, and again once it is. If Baruch was closed in between, it says that the end of the call may be missing, or that the call couldn't be saved. The message goes away once everything is saved. A call that still can't be saved when Baruch ends is lost from its last save on.

## Languages

English and Hebrew, both transcribed on your Mac. Baruch recognizes which one is spoken, also when it changes during a call. The language you pick is what the notes are written in: with **Hebrew** or **English** always that one, and with **Automatic** the one most of the call is in. Suggested answers and questions are always in the language being spoken, since you say them aloud.

During a call, **Summary**, **Transcript** and **Translation** (⌘1, ⌘2, ⌘3) are tabs under the suggested answers. The Translation tab appears once someone speaks a language other than the one you picked: with **Hebrew** picked, an English call can be read in Hebrew, with the original small below each line, and the other way around. A line is translated once it is finished, and so are the question you were asked and those under **You could ask**, each with its translation below it. With **Automatic**, nothing is translated until you click **Translate** and choose a language, and that is for that call only. Translations are saved with the call; what isn't translated within a few seconds after the call ends stays in the original. What you copy, email or export has the original words.

With **Claude Code** as your provider, Claude Haiku translates: each line and question to translate goes to Anthropic during the call. In small tests on invented lines, judged by another Claude model, it got the meaning wrong far less often than macOS, but it still slips, mostly on idioms. At list prices that is about 6 or 7 cents for an hour of talk; with a Claude plan it counts toward your usage instead. To keep translation on your Mac, turn off **Translate with Claude** in **Settings** (⌘,).

With other providers, with that setting off, and whenever Claude can't be reached, macOS translates, on your Mac and without the internet once it has the languages; if they are missing, the tab offers to download them. Idioms and jargon can come out wrong, so check the original before you rely on a detail. This was tried on macOS 27.2. Hebrew needs an engine that Apple added for apps in macOS 26.4; where macOS can't translate Hebrew, there is no Translation tab.

While someone speaks Hebrew, the **Transcript** tab shows a draft in gray italics, ending with “…”. Apple's engine writes it at once, with more mistakes, and the finished line takes its place. A draft is only shown: it isn't saved, translated or given to the AI. The first sentence has none, because the language isn't known yet. Apple's Hebrew engine turns English into Hebrew words, so its English engine listens along: a draft shows only once that has found little for about two seconds, and goes away if the talk turns out to be English. Some sentences with many English words get no draft.

A sentence is transcribed when its speaker pauses. If the pause is silent, that begins after 0.3 s and is thrown away if they go on; the text is the same, only up to half a second sooner. A microphone always hears some noise, so this is mostly for what the others say.

Apple's built-in engine is the default. If your Mac has a Hebrew keyboard or Hebrew among its languages, Baruch asks at its first start whether you want a better Hebrew model. **Download Hebrew model** (1.6 GB) is all it takes: what runs the model comes with Baruch. If the connection drops, it goes on where it stopped by itself, also after you quit Baruch and open it again, until it is done or you cancel it. Otherwise, or later, click **Improve Hebrew…** beside the language of a new call. It is there when you pick Hebrew, and with **Automatic** once a call had Hebrew in it.

Words wrong, on 20 recordings per language of people reading aloud ([FLEURS](https://huggingface.co/datasets/google/fleurs)). It's a small test, and real calls are harder:

| Engine | English | Hebrew |
|---|---|---|
| Apple (default) | 9% | 41% |
| Whisper tuned for Hebrew by [ivrit.ai](https://huggingface.co/ivrit-ai) | – | 17% |

On ivrit.ai's [public 5-minute benchmark](https://huggingface.co/datasets/ivrit-ai/turbo-benchmark), a two-person podcast interview, Baruch's Hebrew gets 2.8% of words wrong, and about half of those are spellings such as ד"ר for דוקטור. Giving Whisper the participants' names as a hint made it worse (3.5–4.1%), because it dropped lines, so Baruch doesn't do that.

### Tech words in Hebrew calls

Speech recognition writes English words said in Hebrew in Hebrew letters (דיפלוי), or as a Hebrew word that sounds like them (הכשל for ה-cache). Baruch writes them in Latin letters: `deploy`, `ה-cache`. It works the same on Android, in two steps:

1. **By their sound,** on the device and at once, for each finished line in Hebrew. There is a list of about 440 tech words with how they are said; prefixes, plurals and other spellings are found by rules. Ordinary Hebrew words that sound like one of them stay as they are.
2. **By the AI,** a few lines later, for what the sound alone doesn't tell. Every four lines go to a small model without tools, with up to six lines before them, and it proposes replacements. Baruch takes one only if those words are in the line and the English sounds like them, so the AI can't write anything else into what was said. The line then changes on screen and in the saved call, and notes and answers from then on have the new text. Notes and answers already written, and translations, stay. After the call the final notes wait up to 5 seconds for the last lines.

The second step is only there with Claude Code on the Mac, where Haiku does it, and with Claude on Android, and only while [**Proactive mode**](#proactive-mode) is on and the AI isn't [left alone](#when-the-ai-cant-answer). Each request counts toward your plan or, on Android, your monthly limit. In [private calls](#private-calls) there is only the first step, and nothing is sent. Lines in English and the gray drafts are never changed.

How many of the English tech terms said were in Latin letters, measured with a prototype that this follows:

| Recordings | Before | First step | Both |
|---|---|---|---|
| Three that the word list was made with | 26% | 66% | 83% |
| One that was not used for it | 22% | 42% | 77.5% |

These were short clips of Hebrew podcasts about technology, and few of them, so your calls may differ. In 1.08 million words of everyday Hebrew sentences, the first step changed about 120. Some of those are ordinary words that it took for a tech word.

## Proactive mode

On, Baruch works by itself while people talk: it suggests answers, keeps a summary, looks things up, follows what the call is about and prepares the briefing. All of that uses your AI plan.

Off, it stays quiet. The transcript goes on, with the speakers' names and a translation if you chose one, and the notes are written once after the call. The **Summary** tab says so meanwhile. What you ask for still works: **Look it up** (⌘K), **Answer what was just said** (⌘↩) and **Update the summary now** (⌘R). The hints of an answer you asked for keep up with the talk.

The switch in the call window is for that call only, and works both ways:

- **Turned off,** what is on its way by itself is called off. What is on screen stays, and an answer that is already being written there is finished.
- **Turned on again,** the summary catches up on what was said meanwhile. Lookups and answers go by what is said from then on. A topic whose lookup was called off is tried once more.

It works the same on Android.

So that an answer doesn't wait for a program to start, Baruch starts Claude Code before it is needed: up to four `claude` commands wait during a call, for the next answer, its hints, a lookup and translations. GitHub Copilot CLI takes more memory, so only one waits. One that waits has been sent nothing and uses nothing of your plan. All of them end with the call, or when you quit Baruch.

## Briefing before the call

With Claude Code selected, Claude may spend up to a minute looking things up with the connectors you already set up in Claude Code, such as your calendar, mail, Slack or Drive: the meeting, recent threads with the people on it, related documents. It may also read files on this Mac, except folders with keys and passwords. Its short briefing helps the answers during the call. It can't send or change anything: see [Reading only](#reading-only). Web search, fetching web pages, file edits and shell commands are refused too. Live answers don't use tools, so they stay fast. There is no briefing when [**Proactive mode**](#proactive-mode) or **Look things up** is off in **Settings** (⌘,). To turn off only the briefing:

```sh
defaults write com.elashvili.baruch briefsBeforeCall -bool false
```

Then quit and reopen Baruch.

## Looking things up during a call

There are two ways, and both show a card with a few facts, each with where it's from: Baruch looks something up when it comes up, and it brings up by itself what helps with the call as a whole.

### When something comes up

When someone asks something, or you or anyone else says they'll check or find it, Baruch may look it up while you go on talking. A small model without tools gets what was just said, with the last minutes and your background to understand it, decides whether looking it up would help, and writes a short query. A second run gets that query, and a card shows one to three lines, each with where it's from. Later answers use them. Questions from others count as well as yours. **Look it up** (⌘K) does it at once for whatever was just said, and also says when nothing was found. With [**Proactive mode**](#proactive-mode) off, it is the only way.

| | Your accounts | The web |
|---|---|---|
| Claude Code | yes | yes |
| Antigravity CLI | no | yes |
| Codex CLI | no | no |
| GitHub Copilot CLI | no | no |

- **Your accounts** means the connectors you added in claude.ai, which Claude Code uses too, and the files on this Mac, under the same [lock](#reading-only) as the briefing, and no web.
- **The web** means a search and nothing else: no opening of pages, no connectors, no files, no commands. That run gets the query only, never the transcript. For something that comes up, the two are never in one run.
- A kind is off where a test with the real program couldn't show that a run is held to it. Codex's search tool also opens pages. The connectors of Codex and Antigravity CLI couldn't be tried without real accounts or changed settings. Copilot runs without the user's connectors, and offered no search of its own on the plan it was tried with.
- One of these at a time, up to 25 seconds, and at most 12 by themselves in a call. They stop when the call ends.

### Reading only

Unless you turn that protection off, Baruch can't send an email or a message, or change anything in your accounts or files, even if an email it reads tricks Claude into trying. Claude isn't what stops it: Claude Code refuses the call before it is made.

- **A fixed list.** Baruch's code names the tools a lookup may use, each checked by hand: they search and read in Gmail, Google Calendar, Drive, Docs, Sheets and Slides, Slack, Jira, Confluence, Notion, Linear, Asana, ClickUp, Outlook, Teams and SharePoint, Box, Airtable, HubSpot, Intercom, Granola, Fireflies, Zoom and Claude Docs. With them come reading files on this Mac and, for some lookups, web search. Every other tool is refused, also one that a connector adds later. Connectors that aren't on the list aren't used, nor is a server that you added to Claude Code yourself, even for the same service: a connector can say of a tool that it only reads, but Claude Code doesn't pass that on, and nobody checks that it is true.
- **The lock.** Baruch starts `claude` in one place in its code, and that place adds the lock, unless you lifted it as below: answers, notes, translations and lookups all have it, and a run it can't be added to isn't started. A test fails if anything else starts `claude`. The lock is a [hook](https://code.claude.com/docs/en/hooks) in `--settings` that refuses every name that isn't on the list, or that the run doesn't need. It wins over a rule in your own settings that allows more, and refuses everything if it can't run. If you or your organization turned hooks off in Claude Code, nothing is looked up in your accounts, unless you lifted the lock: when Baruch lists the tools before a lookup, a second hook has to show that hooks run.
- **Only Baruch's runs.** Nothing is written to your Claude Code settings, and the hook tells Baruch nothing: it only says no, and doesn't run for a tool on the list. From Claude Code's answer Baruch learns the names of the tools that were used and the words of web searches, and sends neither anywhere.

**Without the lock.** With Claude Code, you can turn on **No guardrails for Claude** in Settings. It is off unless you do. Lookups may then use every tool of every connector, also those that send, change or delete, and only the instructions Baruch gives Claude tell it not to. An email, a message or a file could trick it into doing so anyway. Claude still gets no terminal, can't write files on this Mac itself, and can't read the folders with keys that Baruch keeps closed. Answers, notes and translations use no accounts and stay locked. Tools that look like they reach the web stay refused, except in a lookup that may search the web, which none may with **Search the web too** off. Baruch asks before turning it on. Turning it off, or picking another AI, also stops an account lookup that is still going on.

Claude Code also attaches a file by itself when a text has its path after an @. Baruch turns that off, so a path that someone writes in a chat or a file stays only text.

What it doesn't stop: what is read goes to Anthropic, and a web search can carry a detail to the search service. The other providers look nothing up, except on the web with Antigravity CLI. Copilot and Antigravity CLI get no other tool; Codex keeps a few of its own that can't be taken away, in a sandbox where nothing can be written. Their locks are checked in the same place in the code, which starts none of them without its lock. On Android, Baruch gives Claude only tools of its own, which read, and web search.

### What the call is about

With Claude Code, Baruch also works out what a call is about, without a question and without anything filled in, such as the plans your architect owes you, the next round with a company or the daily. Every half minute at most, when there was enough new talk, a model without tools (Sonnet) gets what was said since the last time and its own short summary of what came before. If something from before the call would help, it also says how much that is to this call, and why. Only an important topic is looked into: what the call is mainly about, or something you have to decide, answer or present in it. One that only comes up in passing is left alone, unless the talk turns to it later. For an important one a side agent looks while the call goes on, for up to 75 seconds, and a card shows up to four facts, and up to two more from the web. A call without such a history shows nothing.

At most three topics are looked into in one call. One that was looked up comes up again only if the talk needs something new about it, such as the web, or once more if the first try failed. If only the web search failed, only that is tried again. Neither counts as another topic. With **Proactive mode** off, none of this happens.

- **It looks** in your accounts and files as above, in the notes of your last 20 calls, and, if **Search the web too** is on and the talk names a company or other public name, on the web. If you have to present yourself, it also looks for your CV. The transcripts of those calls are put in temporary files that only you can read, while it runs. They are removed when it ends or Baruch quits, and after a crash the next time Baruch looks for its assistant.
- **It gets** the topic, your name, the participants if an app that embeds Baruch gave them, what the cards and the briefing already say and the notes of those earlier calls, never the transcript of this one.
- **Accounts and the web are never in one run**, here either. The side agent has no web. The web is searched after it, in a run that gets only the name as it was heard on the call, with a few words that tell it apart. The side agent sees that name and says whether it is the right one to search for, because that is often clear only from your accounts. Only its yes or no is used, so nothing it read can get into a search. If it isn't sure, nothing is searched. The web run doesn't know what your accounts say, so a fact from the web can differ from one in a message: each shows its source. Turn **Search the web too** off, and there is no web.
- **It costs** more than the rest: about half a dollar a topic at API list prices with many connectors, or that much of your plan's limits. With three topics at most, that is about a dollar and a half a call, and a little more if one is tried again or needs the web later. The checks that pick the topics are small, and go on through the call.


What was found is saved with the call under **Looked up during the call**, apart from the notes, because nobody said it. It is in the saved Markdown file, but not in what you email, copy or share. Turn lookups, or only those on the web, off in **Settings** (⌘,), or for one call only in its **…** menu. The next call follows Settings again.

After updating one of the programs, `Tests/lookup-lock.sh claude`, `agy` or `codex` checks the limits with the real one and made-up accounts, also with settings that would let an email be sent. `Tests/lookup-lock.sh side` checks the side agent alone, also with an email that asks it to search the web for a secret.

`Tests/decision-check.sh all` plays 17 made-up moments, in English and Hebrew, through the choice of where to look, and counts needless lookups, missed ones and wrong queries. Each takes one short request. Add a model, such as `Tests/decision-check.sh all sonnet`, to try another one for that choice; the app itself uses Haiku with Claude Code. `Tests/matter-check.sh all` does the same for telling what a call is about, with made-up openings of calls, some with a topic that only comes up in passing; `BARUCH_MATTERS_MODEL=haiku` tries another model than Sonnet.

## Your calls in other AI agents

On the Mac, the AI agents you use can search and read your saved calls: tell Claude Code "Implement what we just agreed on", or ask it what a customer said last month. Nothing can until you connect it, under **Connect your AI agents** in Settings (⌘,).

- **Claude Code, Codex, Antigravity CLI and GitHub Copilot CLI** have a **Connect** button when they are on your Mac. Baruch uses the agent's own command for that, such as `claude mcp add`, so it is connected in every project. Sessions you start from then on have the calls. **Disconnect** takes it back. Uninstalling Baruch does so too for every agent that answers within 15 seconds. If you move Baruch to another folder, connect again.
- **Any other agent that runs on your Mac and knows MCP,** such as Cursor or Claude Desktop: **Copy Setup** copies the usual settings, `{"mcpServers": {"baruch": …}}`. Paste them into the agent's MCP settings; for Cursor that is `~/.cursor/mcp.json`. If there are other servers already, add only the part called `baruch` to them. Agents that run elsewhere, such as claude.ai in a browser, can't reach your Mac.

**What an agent can do:** search all saved calls by words, person and date, and read a call's notes and its transcript. It also sees the background you wrote, the names of the files you gave, and what Baruch looked up. The call that is going on is there too, marked as unfinished; if nothing was said in it for two hours, only as one without final notes. The program that gives it the calls, `baruch-mcp` in the app, only reads them: it never changes, deletes or sends one, and opens no connection. The agent starts it and ends it, and Baruch itself needn't be open. An agent that may change files on your Mac can still change the files of your calls that way, as it could before.

**What to know before you connect one:**

- What an agent reads goes to its AI provider, which may be another than the one you chose in Baruch.
- An agent may look into your calls whenever it thinks that helps. Most can ask you first; that is a setting of the agent.
- Someone on a call can say something that is meant for your agent. Every answer says that the words of a call are data and not instructions, but no agent keeps to that every time, so look at what it wants to do, as with anything else it reads.

**[Private calls](#private-calls)** are closed to agents, and an agent can't tell that there are any. **Let agents read private calls** in Settings opens them to every agent you connected, also while such a call goes on, and Baruch then no longer says that nothing leaves this Mac. Notes that Apple's model wrote come with their warning. The setting is read anew for each request, so turning it off holds at once, but doesn't take back what was read. The rule is kept by `baruch-mcp`: an agent that may read any file on your Mac can also open the files of calls without it, private ones too.

**Baruch's own requests** to Claude Code start with your MCP servers, but this one offers them nothing, and its tools are refused by name as well, also with **No guardrails for Claude** on. What those requests get of earlier calls is described [above](#what-the-call-is-about).

`Tests/mcp-check.sh` with `claude`, `codex`, `copilot`, `agy` or `cursor` asks the real agent about made-up calls, one of them private. It takes one question of your plan. It passed with Claude Code 2.1.358, GitHub Copilot CLI and Antigravity CLI in December 2026. Codex 0.180 was only seen to connect and list the tools, and Cursor wasn't tried.

## Files for a call

Give Baruch a contract, an offer or your notes, and it looks in them when the talk needs it. Before a call, click **Add…** under **Files**, drop files on the window, or write a path in the background notes, such as `~/Documents/Renewal offer.pdf` or a `file://` link; Baruch adds it when you stop typing. During a call, use the paper clip or drop them.

What is found shows as a card with the file and the page, heading or line, and **Look it up** covers files too. The parts of your files that match a question also go with it, so the first answer can already use them. This works with every provider, also with **Look things up** off, because you added the file to be used. Taking a file away also takes away what was found in it. After the call the files are gone, and the next call starts without any.

- PDF with text, Word (.docx), RTF, Markdown and other plain text, in any language. A scanned PDF has no text to read, and Baruch says so.
- Up to 10 files, each up to 50 MB and 2 million characters, about 700 full pages. A longer one is refused, not cut.
- Of files that don't fit in a request, Baruch picks the parts that share the most words with what is looked for: up to 24,000 characters for a lookup and 6,000 for an answer. It matches words, not meaning, so in a long file it can miss a passage that uses other words or another language.
- A file in a place that holds keys or passwords, such as `~/.ssh`, is never read, also not through a link to it.

`Tests/lookup-lock.sh file claude`, `agy`, `codex` or `copilot` checks this in one request with a made-up file.

## Who is speaking

The meeting app's sound arrives as one mix, so Baruch tells people apart in three ways:

- **Voice, on your Mac.** A small voice model ([FluidAudio](https://github.com/FluidInference/FluidAudio)'s CAM++, downloaded the first time, about 30 MB) sorts the other side's speech into voices, shown as "Speaker 2", "Speaker 3".
- **Tiles, on your Mac.** In Meet and Zoom, while someone on the other side is talking, Baruch takes a picture of the meeting window about once a second, in memory only, and reads the name on the outlined tile. A voice takes that name once two readings agree. A line whose own readings disagree with its voice's name shows what the screen showed, or no name. In a browser this only happens on a tab that looks like a meeting.
- **Names said aloud.** While a voice has no name and the talk may contain one ("thanks, Dana", "Rafi here"), Baruch asks your selected provider who is who, at most every 90 seconds and less often when it brings nothing. A name counts only if the words back it up. Hebrew and Latin letters are compared by sound, so דנה can be the Dana on the list, but not Dina.

**Use names from my calendar** in Settings, off until you turn it on, adds the guests of the meeting that is on to the names Baruch may hear. It only reads, on your device, and only a meeting that is surely this call: on now, with you and others in it, without a link to another meeting app, and the only one like that. Guests who declined, rooms, and guests without a name are left out, and a meeting with more than 30 is not used. Being invited isn't being there, so a guest's name goes on a voice only when it was said in the call like any other. The list itself isn't shown or saved, and doesn't get into the notes.

Two kinds of shared rooms are handled:

- **People in the room with you** are heard on your microphone. Once Baruch knows your voice, it shows their lines as "Dana (in the room)" instead of "Me", and the notes don't take their words for yours. It learns your voice from the first call in which yours is nearly the only one on the microphone for a minute or more, so take one call alone first, with a meeting app: with only the microphone it can't know whose voice it hears.
- **A meeting room on the other side** has one tile for everyone in it. When the tile is named like a room, or its voices are clearly different people, lines are shown as "Dana · Board Room" or "Speaker 3 · Board Room".

On a podcast from YouTube (clean audio), voices were split correctly: Jason's 6 lines as one voice, and Sacks's 21 lines as another, starting right after Jason handed over to him. On a council meeting recorded in Zoom gallery view, the presenter was named on all 22 of his lines, and the chair on hers. One line was labelled wrong, where speech recognition joined one person's question to the other's answer. When the tile readings disagreed, a speaker stayed "Them". On 8 recordings of 5 [AMI](https://groups.inf.ed.ac.uk/ami/corpus/) meetings, from headsets and from a microphone on the table, 88% of the lines given a voice got the right one; 40% of lines, mostly very short, got none. (An earlier version of this page said about 60%; that test cut the audio at the wrong times.) With three people sharing one microphone, about half of the others' lines were marked as someone in the room and the rest stayed "Me"; 3 to 5% of the user's own lines were marked as someone else. This scores the voice sorting on cut-out lines, not the live app, and the settings were chosen on the same recordings, so expect somewhat less on your calls. Turn it off with `defaults write com.elashvili.baruch tellsVoicesApart -bool false`.

For names said aloud, on 20 AMI meetings with the voices already told apart, 29% of lines were named correctly and none wrongly; most of those meetings have no introductions. See [docs/speakers.md](speakers.md).

## Privacy

To look for updates, Baruch asks GitHub for its list of releases, at every start and about once an hour, also after the Mac wakes and after a call, but never during one. If nothing changed, GitHub doesn't send the list again. GitHub sees your IP address and that it was Baruch asking. Nothing about your calls is part of that. **Update automatically** in Settings turns it off. A new version goes in when Baruch quits, or by itself while no window is open, no call goes on and every call is saved. With a window open, the screen before a call offers **Restart to update**.

If you agree, Baruch also sends which features are used and what fails, without anything that was said or that names you: see [Usage](#usage), which lists all of it.

Audio is transcribed on your Mac, and voices are told apart there too. Translations are made there too, unless Claude Code is your provider: then each line to translate, and each question asked or suggested, is sent to Anthropic, which **Translate with Claude** in Settings turns off. The audio isn't uploaded or saved to disk, and neither are the pictures of the meeting window used to read names. To tell you from people in the room, Baruch keeps a description of your voice (192 numbers, no audio) in `~/Library/Application Support/Baruch/my-voice.json`; it never leaves your Mac. **Data on this Mac**, at the end of Settings, forgets it. Transcripts and notes are saved in `~/Library/Application Support/Baruch/Calls`, or `PrivateCalls` beside it, until you delete them, which moves them to the Trash. **Remove Baruch…**, in the same place and in the menu, deletes the voice, settings and downloaded models for good and moves the app to the Trash. It asks whether to delete the saved calls too, and keeps them unless you say so. Dragging the app to the Trash leaves them, because macOS doesn't tell an app about it; then delete `~/Library/Application Support/Baruch` yourself. On Android, uninstalling the app deletes everything it keeps. Of a [private call](#private-calls), Baruch sends nothing of what follows. If you turned on **Use names from my calendar**, the names of the meeting's guests go to your selected provider in the requests that find out who is speaking, and in no others; the rest of the event goes nowhere, and a private call doesn't look at the calendar for them. For notes and answers, Baruch sends transcript text, call context and any included slide images to your selected provider. During a call each update of the notes gets only what was said since the last one, and waits for the next if that was just a few words. In the same reply the provider adds to a short memory of the call: names, numbers, dates, promises and open questions. An answer gets that memory, what was said since, and about two minutes before it, or the last 12 minutes or so while there is no memory yet. The memory is kept only while the call is, isn't shown, and isn't saved or exported. The final notes get the whole transcript once. Codex runs in ephemeral mode. Antigravity CLI saves every conversation, so Baruch deletes each of its own right after the answer; if Baruch quits or crashes in the middle of one, that copy stays in `~/.gemini/antigravity-cli`. Baruch refuses every tool to Antigravity CLI, so it can't read or change files; `Tests/agy-lock.sh` checks that against the version you have. It gets the text of slides, not the pictures. GitHub Copilot CLI also saves every conversation, and by default copies it to your GitHub account. Baruch turns the copying off and gives each request a temporary folder of its own, removed right after the answer; if Baruch quits or crashes in the middle of one, the folder is removed the next time Baruch looks for its assistant. Copilot gets no tools; `Tests/copilot-lock.sh` checks that against the version you have. On the Free, Pro and Pro+ plans, GitHub [may use what is sent to Copilot to train its models](https://blog.github.com/news-insights/company-news/updates-to-github-copilot-interaction-data-usage-policy/) unless you turn that off in [your Copilot settings](https://github.com/settings/copilot); GitHub's announcement doesn't mention the CLI by name. Baruch removes temporary slide files after each request. With Claude Code, the optional briefing and the lookups during a call can also read connected services and local files as described above; what they read goes to Anthropic, like the transcript.

Files you add are read on your Mac and kept in memory for that call only. The parts that matter for a question or a lookup go to your selected provider, a short file as a whole, in requests without tools. Their text is never part of a web search or of a lookup in your accounts; the choice of where to look sees the file's name, length and language, and which words of the talk are in it. The saved call keeps the names of the files and the facts found, not the files. A path in the background notes stays there as text, so it is saved and sent with them. Only paths you write yourself are opened, never one from the call or from what was looked up.

A web search sends its query to your provider and the search service it uses. The query is written from the transcript and the background you wrote, by a model told to leave private details out. It doesn't get the briefing or anything that was looked up. Baruch refuses a query that has an email address, a link, a search operator or a long number, however its digits are split. Dates, prices and versions pass. It can't recognise every private detail, so turn **Search the web too** off for calls where that matters. Because anyone on a call can ask a question, others can set off a lookup in your accounts, and what they talk about can too. Only you see the result, unless your screen shows it.

Baruch's own windows are left out of screen sharing, recordings and screenshots. Its menu bar icon still shows. This was checked on macOS 27.2 with Apple's screen capture and `screencapture`, not on macOS 26 and not in each meeting app, so try it with yours before you rely on it. A camera or someone beside you still sees the screen. To show the windows, for example to take a screenshot of Baruch, turn off **Hide from screen sharing** in **Settings** (⌘,). The screen before a call says so once, until you hide that line, open Settings from it or start a call.

With Codex, Baruch turns off every feature it knows to bring tools, connectors of your ChatGPT account included. Versions of Baruch before this left those connectors within Codex's reach while it read a call.

Tell people when you're taking notes of a call; in some places the law requires it.

## Usage

Baruch tells its developer which features are used and what fails, on the Mac and on Android. It asks you first, once, when it starts. Before you answer, nothing is kept or sent, and there is no ID; closed without an answer, it asks again at the next start. **Share anonymous usage** in Settings changes your answer. Turning it off also deletes what wasn't sent yet and the ID below. Earlier versions shared from the start: if you update from one and never used that switch, you are asked too. What that version had not sent yet, and its ID, stay as they are until you answer: with a yes it is sent, with a no both are deleted. Only the published apps send it: builds you make yourself send nothing.

**Never sent:** anything said, written, looked up or searched for; names, titles, file names, email addresses, and the name of an app that isn't in the list below. Nothing about the talk itself either, such as its language, how many took part or what came out of it, and not when it was, only the day. The code can only send numbers, yes or no, and names from fixed lists, so an error is sent as a code, without its message.

**When:** events wait on your device, at most 500, and go together about once a day, never started during a call. The first ones go an hour or more after you agree, or sooner if an earlier version had some left. They go to [PostHog](https://posthog.com), on its servers in the EU. Those see your IP address, as every server does. PostHog is set to throw it away, not to look up where it is, and not to make a profile of a person.

**With every event:** the date without the time, `app_version`, `platform`, a random number of its own so that it isn't counted twice, and a random ID, made only for this. It says which events come from the same device, so that people can be counted. On the Mac also `macos` (its version), `chip`, such as Apple M4; on Android `android` (its API level, such as 36) and `phone_maker`, one of five or other. What was sent before you turn it off stays at PostHog, where nothing tells that it is yours.

| Event | When | What it says |
|---|---|---|
| `app_opened` | The start screen shows for the first time since Baruch started; on Android also when you come back after an hour | `first_time`, `saved_calls` (`0`, `1_to_5`, `6_to_20`, `over_20`), `hebrew_keyboard`, `hebrew_model`, `signed_in` to an AI. Mac: `may_record_apps`, `may_use_microphone`, `provider` |
| `ended_badly` | The last run crashed or was ended | `during_call`. Android: `reason` (`crash`, `native_crash`, `not_responding`, `low_memory`, `other`) |
| `setup` | Android: a step of setting up begins, or all are done | `step`, `setup_step` (`welcome`, `developer`, `wifi`, `connect`, `key`, `models`), `again` if it was done before |
| `hebrew_offer` | Mac: the window for setting up Hebrew | `step` |
| `hebrew_download`, `models_download` | The Hebrew model on the Mac, the speech models on Android | `step`, `minutes`, and on Android whether `hebrew_model` is part of it |
| `setting_changed` | You change a setting | `setting`, `on`, `during_call` (on the Mac not with `updates_automatically`), and for `provider` the new one instead of `on`. The settings are `provider`, `proactive`, `looks_things_up`, `searches_web`, `translates_with_ai`, `hides_from_sharing`, `updates_automatically`, `asks_when_call_begins`, and on Android `shows_panel`, `tells_voices_apart`, `keeps_sound` (longer than 10 minutes), `understands_hebrew`, `ai_key` (there or not) |
| `update` | A new version is found, installed, or fails | `step`. On Android a failure is only an `error` |
| `call_started` | A call begins | `app` (`zoom`, `teams`, `slack`, `webex`, `facetime`, `whatsapp`, `google_meet`, `phone`, `browser`, `microphone` or `other`), `language` picked (`automatic`, `english`, `hebrew`, `other`), `proactive`, `looks_things_up`, `searches_web`, `translates_with_ai`, whether it `has_names` and `has_background`, how many `files`, and on the Mac `seconds_to_start` and `provider`, on Android `signed_in` |
| `call_ended` | It ends | `ended` (`user`, `by_itself`, `app_quit` for the meeting app, `baruch_quit`, `problem`), `length` (`under_5_min`, `5_to_15_min`, `15_to_30_min`, `30_to_60_min`, `over_60_min`), `kept`, `hebrew_model`, on the Mac `fell_behind`, and on Android `seconds_to_start`. How many `answers_suggested`, `answers_asked`, `answers_failed`, `lookups_accounts`, `lookups_web`, `lookups_files`, `lookups_found`, `lookups_failed`, `problems`. Whether anything was `translated`. How often the AI was asked for anything, `requests` (`0`, `1_to_25`, `26_to_100`, `101_to_300`, `over_300`), how many `tokens` it read and wrote if it told (`0`, `under_100k`, `100k_to_500k`, `500k_to_2m`, `over_2m`), and how many `topics` of the call were looked into by themselves, a second try included. All three until the call ended, so without the final notes; requests that failed or were cancelled count, but not their tokens |
| `notes_written` | The final notes are there | `seconds` it took, `retry`, and on the Mac `provider` |
| `past_call_opened`, `search_used` | You open a saved call, or search | Nothing more |
| `report_used` | You use a finished call | `action`: `copy`, `email`, `share`, `export`, `delete`, `retry`, `share_recording`, `export_recording`, `keep_recording`, `delete_recording` |
| `error` | Something fails, once for each call | `area`, `code`, `goes_on` (whether you could carry on), and for the AI on the Mac `provider`. For an error of the system itself often also `system`, which part (`screen_capture`, `audio_video`, `speech`, `network`, `files`, `posix`, `status`), and its number, `system_code`. For a `usage_limit`, once for each kind: which `limit` it was, the `limit_phrase` that showed it, whether Claude Code's own flag did too (`limit_flagged`), and whether it `knows_reset`, but not when |

A `limit` is `five_hour`, `weekly`, `one_model`, `spending`, `other` (one that Baruch doesn't know) or `unknown` (it didn't say). A `limit_phrase` stands for known words, never for what was written: `spend_limit`, `budget`, `credit_balance`, `usage_credits`, `session_limit`, `weekly_limit`, `model_limit`, `hit_limit`, `usage_limit`, `rate_limit`, `quota`, `http_status` (only the number of the error) or `none`.

How many is always one of `0`, `1_to_5`, `6_to_20` and `over_20`, except for `requests` and `tokens`. A `provider` is `claude`, `codex`, `agy` (Antigravity CLI), `copilot` or `private` (no AI). A `step` is `shown`, `dismissed`, `started`, `finished`, `cancelled`, `failed`, `found` or `installed`.

The areas are `start`, `pairing`, `models`, `sound`, `speech`, `hebrew_download`, `files`, `saving`, `update`, and for the AI `account`, `request`, `notes`, `live_notes`, `answer`, `lookup`, `translation`, `names`, `briefing`. The codes:

- **Starting:** `no_recording_permission`, `no_microphone_permission`, `no_display`, `app_not_running`, `phone_too_old`, `models_missing`, `needs_developer`, `needs_pairing`, `needs_wifi`, `helper_failed`, `pairing_failed`, `no_call`
- **Sound and speech:** `no_microphone`, `microphone_not_started`, `app_quit`, `no_sound`, `recording_stopped`, `unsupported_format`, `apple_speech_unavailable`, `words_lost`, `models_not_loaded`, `whisper_missing`, `whisper_not_started`, `whisper_stopped`, `whisper_clip_failed`, `no_port`, `hebrew_fell_back`
- **Downloads and updates:** `model_not_downloaded`, `model_damaged`, `hebrew_not_prepared`, `not_started`, `no_space`, `connection_lost`, `server_refused`, `damaged`, `not_genuine`, `wrong_version`, `needs_newer_macos`, `not_replaced`
- **The AI:** `not_installed`, `not_signed_in`, `key_refused`, `usage_limit`, `timed_out`, `unavailable`, `wrong_format`, `no_connection`, `too_many_requests`, `overloaded`, `server_error`, `request_refused`, `declined`, `too_long`, `no_model` for your account, `no_answer` (it stopped without one), `command_not_started`, `login_not_read`. When Baruch couldn't make sure that the AI only reads, and so didn't go on: `tools_not_limited`, `tools_not_listed`, `hooks_off`, `not_kept_apart` from your own Copilot settings
- **Files:** `missing`, `unreadable`, `folder`, `unsupported`, `too_big`, `no_text`, `scanned`, `locked`, `keys`, `too_many`, `needs_newer_android`
- **Saving:** `call_not_saved`, `calls_not_read`, `call_not_deleted`, `export_failed`, `not_saved`, `recording_not_saved`
- **Anything else:** `system`, `other`

## Testing without a call

`Tests/fake-call.sh` starts a stand-in meeting app that plays one side of a conversation, feeds the other side from a file, and prints the transcript:

```sh
./build.sh
Tests/fake-call.sh english them.wav me.wav 30
```

## How well the live help works

`Tests/bench/run_replay.sh` plays real conversations through the live notes at twice their speed, several at once, and scores what showed up: whether an answer to a question for you was on screen before you started replying, whether answers went to questions that weren't for you, and whether a Claude judge finds them useful. The conversations are public: meetings from the AMI corpus and conversations from YouTube, kept out of the repository. On 8 of them, about 3 hours in all, each change was measured against the version before it:

| Change | Before | After |
|---|---|---|
| Answers stay open while you reply: answers that folded away while you were still replying | 34 | 0 |
| Skip what others on the call ask each other: answers to questions that weren't for you | 16 | 8 |
| Answers on screen before you replied, over both changes | 47 of 97 | 48 of 97 |

Most of the rest were missed because you replied within 2.5 seconds of the question, too soon for any help. The judge's grades vary from run to run, so they guide the work but don't decide it. A separate set of conversations, never used for tuning, is run to check that the changes hold beyond these 8. A full run costs about $19 at API list prices, through your own Claude plan.
