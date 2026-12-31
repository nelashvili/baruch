# Baruch

A live notetaker for calls on your Mac. Baruch listens to the meeting app you're using and your microphone, and writes down who said what. It works with Zoom, Google Meet, Teams, Slack or anything else, because it uses the Mac's sound instead of joining the call as a bot.

**[Download Baruch 0.6 for Mac](https://github.com/nelashvili/baruch/releases/tag/v0.6)** · **[Baruch 0.2 for Android](https://github.com/nelashvili/baruch/releases/tag/android-v0.2)** · [How to install it](#install)

**New, 29 December 2026:** with Claude Code, Baruch now uses Sonnet, and notes and answers cost less than half as much in our test. You can pick the model for each AI program: [Settings has Opus](docs/details.md#notes-and-answers). At a usage limit it says which one, and waits instead of failing.

## Why "Baruch"?

Baruch ben Neriah (ברוך בן נריה) was the scribe of the prophet Jeremiah. In chapter 36 of the Book of Jeremiah, the prophet dictates and Baruch writes every word on a scroll. The king burns the scroll, so Baruch takes a new one and writes it all down again, with more added.

That's the job here: listen, write it down faithfully, and don't lose it.

## What it looks like

**During a call,** Baruch sits beside the meeting. It suggests an answer to what you were asked, and shows facts it found in your email and earlier calls, with their sources:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/readme-question-dark.png">
  <img src="docs/images/readme-question-light.png" width="1120" alt="A video call with Baruch in a strip at its right. It answers a question about the price per seat, and a card About this call shows three facts with the email or call each came from.">
</picture>

**After it,** you get a summary, the action items with who does what by when, and the decisions:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/readme-notes-dark.png">
  <img src="docs/images/readme-notes-light.png" width="1120" alt="The meeting has ended, and Baruch shows its notes beside it: a summary, four action items with owners and due dates, and two decisions.">
</picture>

Both pictures show Baruch's own window beside a drawn meeting, with an invented call. The facts need Claude Code with your accounts connected.

## Install

You need a Mac with Apple silicon and macOS 26 or later.

1. Download the `.dmg` from the [latest release](https://github.com/nelashvili/baruch/releases/latest), open it and drag **Baruch** onto **Applications**.
2. Open Baruch and allow the microphone, and the recording of the screen and system audio. It hears the others on the call through the second one.
3. For notes and answers, install one of these and log in to it: [Claude Code](https://code.claude.com/docs/en/setup), Codex CLI, Antigravity CLI or GitHub Copilot CLI. Without one, pick **Private, on this Mac**: you get the transcript, and notes after the call.
4. Click **Start listening**.

Baruch then updates itself, never by itself during a call. **Update automatically** in Settings turns that off. Version 0.3 and earlier can't, so replace those by hand once.

## What it does

- **Writes down the call** in English and Hebrew, on your Mac, and tells the speakers apart.
- **Suggests answers** when someone asks you something, and hints for the big questions.
- **Looks things up** as people talk: in the accounts you connected in claude.ai, such as Gmail, Google Drive, Outlook, Slack, Notion, Jira and Linear ([all of them](docs/details.md#reading-only)), your files and past calls, and on the web. It only reads. Each fact has its source. Codex and Copilot look only in files you add; Antigravity also on the web.
- **Translates** an English call into Hebrew, or the other way around.
- **Writes the notes** after the call: a summary, decisions, and who does what by when.
- **Asks when a call begins** whether to take notes, so you don't have to remember. [When it asks](docs/details.md#when-a-call-begins).
- **Works in a room too,** with only the microphone.
- **Keeps a call private** if you pick **Private** instead of an AI: nothing said leaves your device, and a model on it writes the notes after the call. Only on the Mac, and only if you turn that on, can AI agents you connected read it. [How that works](docs/details.md#private-calls).
- **Lets your AI agents read your calls,** if you connect them on the Mac: tell Claude Code, Codex or another one "Implement what we just agreed on". Baruch gives them no way to change one. [How to connect them](docs/details.md#your-calls-in-other-ai-agents).

Suggestions, facts and translations can be wrong, so check what you rely on. [How each part works](docs/details.md), with its limits and test results.

## On Android

Baruch also runs on an Android phone, without the Mac. It takes notes on phone calls, and is built to hear WhatsApp, Zoom and Google Meet too.

<p>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/readme-android-call-dark.png">
  <img src="docs/images/readme-android-call-light.png" width="360" alt="Baruch on a phone during a call with a bank. The bank asks how much is left on a home loan and at what rate, and Baruch suggests an answer with both numbers.">
</picture>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/readme-android-notes-dark.png">
  <img src="docs/images/readme-android-notes-light.png" width="360" alt="The notes after the call: a summary, action items with owners and due dates, and the decision.">
</picture>
</p>

The call in the pictures is made up, and so is the bank.

**You need** Android 14 or later, a phone from about 2022 on, 5 GB of free space, and Wi-Fi for setting up. It was tested on one phone, a Pixel 10 Pro XL. Notes and answers need your own [Claude API key](https://platform.claude.com/settings/keys): a few dollars for an hour of talk, up to the monthly limit you set. Private calls need no key, but a further 3.5 GB for the model that writes their notes.

1. On the phone, open the [Android releases](https://github.com/nelashvili/baruch/releases?q=android) and download the newest `Baruch-….apk`, not the one with `-update` in its name.
2. Open it, and allow your browser to install apps.
3. Follow the steps in Baruch. It hears calls through **Developer options**, which takes about five minutes, plus a download of 0.8 GB, or 2.4 GB with Hebrew. Hebrew is included if the phone has a Hebrew keyboard or language; otherwise **Settings** offers it.

After a restart, the phone needs Wi-Fi once before Baruch can hear calls. It updates itself on Wi-Fi, once you allow it to install apps. [How it compares with the Mac](Android/PARITY.md).

## Privacy

- **Sound stays on your device.** The Mac never saves it. The phone keeps a call's recording for 10 minutes, or up to 72 hours if you choose so, and then deletes it unless you keep it.
- **The words go to the AI you chose,** for notes and answers. In a [private call](docs/details.md#private-calls) they go to nobody, unless you let your own AI agents read those. With Claude, so do lines to translate, unless you turn that off.
- **It only reads.** Baruch can't send or change anything in your accounts or files, even if an email tries to trick it: Claude Code may only use a fixed list of tools that read, and every other one is blocked before it runs. The other AI programs have no way into your accounts. A setting for Claude Code, off unless you turn it on, lifts this. [How that works](docs/details.md#reading-only).
- **Lookups** can read the accounts you connected in claude.ai, files on your Mac and past calls, and send what they find to Anthropic. On a phone they read past calls and, if you allow it, the calendar. Web searches go to a search service, and a private detail could end up in one. Turn off **Look things up** or **Search the web too** in Settings for calls where that matters.
- **Names from your calendar** help tell who is speaking, only if you turn that on. The names of the meeting's guests go to the AI you chose, never in a private call.
- **Your own AI agents** can read saved calls only after you connect them, and private calls only if you allow that too. What one reads goes to its AI provider.
- **Calls are saved on your device** until you delete them. On a phone, uninstalling Baruch deletes them too; on a Mac, use **Remove Baruch…** in the menu, which asks about the calls.
- **Baruch's windows are hidden from screen sharing.** Try it with your meeting app before you rely on it.
- **Anonymous usage is shared only if you agree.** Baruch asks once, at the first start, and sends nothing before you answer. **Share anonymous usage** in Settings changes it later. It is only metadata, under a random ID: which features are used and what fails, about once a day. It never has words, names or files in it. [Everything that is sent](docs/details.md#usage).
- **For updates,** Baruch asks GitHub for its list of releases.

Tell people when you're taking notes or recording. In many places the law requires it. [All the details](docs/details.md#privacy).

## Build it yourself

For the Mac you need Xcode 27 or later, and `cmake` (`brew install cmake`) for the Hebrew engine:

```sh
./build.sh && open build/Baruch.app
```

For Android you need its SDK with the NDK, JDK 21, and a Mac with Apple silicon:

```sh
cd Android
speech/fetch.sh
./gradlew installDebug
```

`release.sh` and `Android/release.sh` make the files for a release, and say at their top what they need. `downloads.sh` counts downloads.

## License

[MIT](LICENSE)
