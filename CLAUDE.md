# Baruch

- **App ID:** `com.elashvili.baruch`, team `2Q65L9T2RX`. It is set in `App/Info.plist`.
- **Core:** `core/`, in Blood: what both apps share and is moved there so far. `core/build.sh mac` builds it: once before the first `swift build` or `swift test`, and again after changing `core/blood` or pulling such a change. `core/build.sh test` runs its own tests, `core/build.sh check` holds it to the Swift it is ported from. The app scripts below build it themselves.
- **Test:** `swift test`
- **Build:** `./build.sh` makes `build/Baruch.app`, signed for development.
- **Release:** `./release.sh <version>` makes a signed and notarized DMG in `build/`. It needs a clean working tree and publishes nothing. It also makes the `-update.zip` that installed copies update from: both go on the GitHub release. The top of the README names the newest Mac and Android versions: change it with each release.
- **Android:** in `Android/`. `./gradlew testDebugUnitTest` tests it, `Android/release.sh <version>` makes a signed APK and its `-update.apk`. Run `shared/build.sh` there after changing shared Swift code or the core. `core/phone-check.sh` runs the recorded cases on a connected phone and installs nothing.

A local build has the same ID as the app in `/Applications`, so both use the same settings. To try one without touching those, give a copy its own ID and sign it again.

To go back to Swift for what is ported, set `usesBlood` to false in `core/swift/Sources/BaruchBlood/BaruchBlood.swift`. The old Swift stays for one release.

What is new with the core has switches of its own:

- **The user's lines without the 3 second wait:** `EchoCheck.isOn` in `Sources/BaruchKit/EchoCheck.swift`.
- **Recognition from the first 0.3 s of silence:** `EarlyStart.Switches` in `Sources/BaruchCore/EarlyStart.swift`, for Apple's engines and Whisper apart.
- **The live Hebrew draft:** `HebrewDrafts.isOn` in `Sources/BaruchCore/HebrewDrafts.swift`. A draft is only for the screen: `DraftTests` checks that it gets nowhere else.
