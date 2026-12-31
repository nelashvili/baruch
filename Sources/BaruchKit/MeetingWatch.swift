import BaruchScreen
import CoreAudio
import Foundation
import Observation

/// Notices calls that begin in other apps, also with the window closed. macOS tells when a microphone is turned on or off, and only
/// while one is on, or a call is known, does this look which app has it. It doesn't listen to anything.
@MainActor package final class MeetingWatch {
    private let model: AppModel
    private var offer = MeetingOffer()
    private var watched: Set<AudioObjectID> = []
    private var nap: Task<Void, Never>?
    private var isNudged = false

    package init(_ model: AppModel) { self.model = model }

    /// Goes on for as long as Baruch runs. `isAllowed` is asked again whenever what it reads changes.
    package func run(isAllowed: @escaping @MainActor () -> Bool, offer show: @MainActor (String) -> Void, withdraw: @MainActor () -> Void) async {
        await listen(to: AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices)
        let mayOffer = { @MainActor [model] in isAllowed() && model.session.state == .idle && !model.isWaiting }
        let changes = Task { for await _ in Observations(mayOffer) { nudge() } }
        defer { changes.cancel() }
        while !Task.isCancelled {
            isNudged = false
            var step: MeetingOffer.Step?, pause = Duration.seconds(3_600)  // Any change comes with a nudge.
            if mayOffer() {
                let isInUse = await isMicrophoneInUse()
                let uses = isInUse || offer.pause != nil ? await MeetingAppFinder.current() : [:]
                let meetings = await Self.meetings(in: offer.browsersToCheck(uses))
                // Looking takes a moment, in which the user can press Start.
                step = mayOffer() ? offer.update(uses, meetings: meetings, now: .now) : offer.hold()
                pause = offer.pause ?? .seconds(isInUse ? 5 : 30)
            } else {
                step = offer.hold()
            }
            switch step {
            case .offer(let id): show(id)
            case .withdraw: withdraw()
            case nil: break
            }
            await rest(pause)
        }
    }

    /// Whether this app still seems to be on the call that was offered.
    package static func isOnCall(_ id: String) async -> Bool {
        await MeetingAppFinder.current()[id].map { $0.microphone || $0.sound } ?? false
    }

    private func nudge() {
        isNudged = true
        nap?.cancel()
    }

    private func rest(_ pause: Duration) async {
        guard !isNudged else { return }
        let nap = Task { _ = try? await Task.sleep(for: pause, tolerance: pause / 10) }
        self.nap = nap
        await withTaskCancellationHandler { await nap.value } onCancel: { nap.cancel() }
    }

    /// Never makes macOS ask for the permission: without it, no window looks like a meeting.
    private static func meetings(in browsers: Set<String>) async -> Set<String> {
        guard !browsers.isEmpty, ScreenTarget.hasPermission, let windows = try? await ScreenTarget.available() else { return [] }
        let titled = windows.filter { TileWatcher.isMeetingTab($0.title) }
        return browsers.filter { id in titled.contains { $0.appID.hasPrefix(id) } }  // A site installed as an app has an ID that begins with its browser's.
    }

    // MARK: Asking macOS

    /// Takes a tenth of a millisecond, unlike asking who uses it. Microphones that are new here are listened to from now on.
    private func isMicrophoneInUse() async -> Bool {
        let all = await Self.microphones()
        for id in all.keys where !watched.contains(id) { await listen(to: id, kAudioDevicePropertyDeviceIsRunningSomewhere) }
        watched = Set(all.keys)
        return all.values.contains(true)
    }

    /// Off the main thread, since the sound system can take long to answer.
    @concurrent private static func microphones() async -> [AudioObjectID: Bool] {
        var address = address(kAudioHardwarePropertyDevices), size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [:] }
        var devices = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &devices) == noErr else { return [:] }
        var found: [AudioObjectID: Bool] = [:]
        for device in devices.prefix(Int(size) / MemoryLayout<AudioObjectID>.size) {
            var streams = Self.address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput), length: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(device, &streams, 0, nil, &length) == noErr, length > 0 else { continue }
            var running = Self.address(kAudioDevicePropertyDeviceIsRunningSomewhere), isOn: UInt32 = 0, width = UInt32(MemoryLayout<UInt32>.size)
            found[device] = AudioObjectGetPropertyData(device, &running, 0, nil, &width, &isOn) == noErr && isOn != 0
        }
        return found
    }

    @concurrent private func listen(to object: AudioObjectID, _ property: AudioObjectPropertySelector) async {
        var address = Self.address(property)
        AudioObjectAddPropertyListenerBlock(object, &address, .main) { [weak self] _, _ in Task { @MainActor in self?.nudge() } }
    }

    nonisolated private static func address(_ property: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        .init(mSelector: property, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
}
