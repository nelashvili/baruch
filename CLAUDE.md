# Baruch

- **App ID:** `com.elashvili.baruch`, team `2Q65L9T2RX`. It is set in `App/Info.plist`.
- **Core:** `core/`, in Blood: what both apps share and is moved there so far. `core/build.sh mac` builds it: once before the first `swift build` or `swift test`, and again after changing `core/blood` or pulling such a change. `core/build.sh test` runs its own tests, `core/build.sh check` holds it to the Swift it is ported from. The app scripts below build it themselves.
- **Test:** `swift test`
- **Whole made-up calls,** with a stand-in for the AI: `Tests/whole-calls.sh` on the Mac, `ANDROID_SERIAL=emulator-5580 Android/whole-calls.sh` in an emulator. Both check what was asked, shown and saved, and that nothing private gets to the web. The calls are in `Tests/stand-in/`.
- **Build:** `./build.sh` makes `build/Baruch.app`, signed for development.
- **Release:** `./release.sh <version>` makes a signed and notarized DMG in `build/`. It needs a clean working tree and publishes nothing. It also makes the `-update.zip` that installed copies update from: both go on the GitHub release. The top of the README names the newest Mac and Android versions: change it with each release.
- **Android:** in `Android/`. `./gradlew testDebugUnitTest` tests it, `Android/release.sh <version>` makes a signed APK and its `-update.apk`. It has no Swift: calls run in the Blood core, which Gradle builds (`core/phone.md`). Until that is proven, `-PcallsInSwift` builds the app with the Swift it had before, after `shared/build.sh`. `core/phone-check.sh` runs the recorded cases on a connected phone and installs nothing.

A local build has the same ID as the app in `/Applications`, so both use the same settings. To try one without touching those, give a copy its own ID and sign it again.

To go back to Swift for what is ported, set `usesBlood` to false in `core/swift/Sources/BaruchBlood/BaruchBlood.swift`. The old Swift stays for one release.

What happens when in a call's notes, answers and hints is decided in `core/blood/src/notes_flow.blood`, and by `Sources/BaruchNotes/NotesFlow.swift` without the core or after it failed. Change both together: `NotesFlowTests` compares their every step and saved state. `CallNotes.swift` has the texts and does what they say.

What is new with the core has switches of its own:

- **The user's lines without the 3 second wait:** `EchoCheck.isOn` in `Sources/BaruchKit/EchoCheck.swift`.
- **Recognition from the first 0.3 s of silence:** `EarlyStart.Switches` in `Sources/BaruchCore/EarlyStart.swift`, for Apple's engines and Whisper apart.
- **The live Hebrew draft:** `HebrewDrafts.isOn` in `Sources/BaruchCore/HebrewDrafts.swift`. A draft is only for the screen: `DraftTests` checks that it gets nowhere else.
- **Programs started ahead of requests in a call:** `ReadySwitch.isOn` in `Sources/BaruchNotes/ReadyPrograms.swift`. Claude Code keeps up to 4, Copilot 1. One that waits must never be sent anything: `ReadyProgramsTests` checks that.
