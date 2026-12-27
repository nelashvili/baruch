# Baruch

- **App ID:** `com.elashvili.baruch`, team `2Q65L9T2RX`. It is set in `App/Info.plist`.
- **Test:** `swift test`
- **Build:** `./build.sh` makes `build/Baruch.app`, signed for development.
- **Release:** `./release.sh <version>` makes a signed and notarized DMG in `build/`. It needs a clean working tree and publishes nothing. It also makes the `-update.zip` that installed copies update from: both go on the GitHub release. The top of the README names the newest Mac and Android versions: change it with each release.
- **Android:** in `Android/`. `./gradlew testDebugUnitTest` tests it, `Android/release.sh <version>` makes a signed APK and its `-update.apk`. Run `shared/build.sh` there after changing shared Swift code.

A local build has the same ID as the app in `/Applications`, so both use the same settings. To try one without touching those, give a copy its own ID and sign it again.
