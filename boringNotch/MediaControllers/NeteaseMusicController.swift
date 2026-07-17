//
//  NeteaseMusicController.swift
//  boringNotch
//
//  NetEase Cloud Music for macOS does not currently publish a MediaRemote
//  session. Its local history database is therefore used for the displayed
//  track metadata, while its own Control menu handles playback commands.
//

import AppKit
import ApplicationServices
import Combine
import CoreGraphics
import Foundation

final class NeteaseMusicController: MediaControllerProtocol {
    private static let bundleIdentifier = "com.netease.163music"
    private static let databaseRelativePath =
        "Library/Application Support/com.netease.163music/Documents/storage/sqlite_storage.sqlite3"

    @Published private var playbackState = PlaybackState(bundleIdentifier: bundleIdentifier)

    var playbackStatePublisher: AnyPublisher<PlaybackState, Never> {
        $playbackState.eraseToAnyPublisher()
    }

    // NetEase has no public per-app volume or favourite API on macOS.
    var supportsVolumeControl: Bool { false }
    var supportsFavorite: Bool { false }

    private var pollingTask: Task<Void, Never>?
    private var artworkTask: Task<Void, Never>?
    private var lastArtworkURL: String?

    init() {
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.updatePlaybackInfo()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    deinit {
        pollingTask?.cancel()
        artworkTask?.cancel()
    }

    func play() async {
        guard !playbackState.isPlaying else { return }
        if sendKeyboardShortcut(keyCode: 49) {
            setLocalPlaybackState(isPlaying: true)
        }
    }

    func pause() async {
        guard playbackState.isPlaying else { return }
        if sendKeyboardShortcut(keyCode: 49) {
            setLocalPlaybackState(isPlaying: false)
        }
    }

    func togglePlay() async {
        if sendKeyboardShortcut(keyCode: 49) {
            setLocalPlaybackState(isPlaying: !playbackState.isPlaying)
        }
    }

    func nextTrack() async {
        if sendKeyboardShortcut(keyCode: 124, flags: .maskCommand) {
            try? await Task.sleep(for: .milliseconds(250))
            await updatePlaybackInfo()
        }
    }

    func previousTrack() async {
        if sendKeyboardShortcut(keyCode: 123, flags: .maskCommand) {
            try? await Task.sleep(for: .milliseconds(250))
            await updatePlaybackInfo()
        }
    }

    // NetEase's native menu does not expose a public seek API.
    func seek(to time: Double) async { }

    func toggleShuffle() async {
        _ = await executeControlMenuAction(titles: ["随机播放", "Shuffle"])
    }

    // Repeat is a submenu with no stable single toggle action.
    func toggleRepeat() async { }

    func setVolume(_ level: Double) async { }

    func setFavorite(_ favorite: Bool) async { }

    func isActive() -> Bool {
        NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == Self.bundleIdentifier
        }
    }

    func updatePlaybackInfo() async {
        guard isActive(), let track = await loadLatestTrack() else {
            if !isActive() {
                playbackState = PlaybackState(bundleIdentifier: Self.bundleIdentifier)
            }
            return
        }

        let trackChanged = playbackState.title != track.title || playbackState.artist != track.artist
        let now = Date()

        var updated = playbackState
        updated.bundleIdentifier = Self.bundleIdentifier
        updated.title = track.title
        updated.artist = track.artist
        updated.album = track.album
        updated.duration = track.duration
        updated.isPlaying = trackChanged ? true : playbackState.isPlaying
        updated.currentTime = trackChanged
            ? 0
            : min(track.duration, playbackState.currentTime +
                (updated.isPlaying ? now.timeIntervalSince(playbackState.lastUpdated) : 0))
        updated.lastUpdated = now

        playbackState = updated

        if let artworkURL = track.artworkURL,
           artworkURL.absoluteString != lastArtworkURL {
            fetchArtwork(from: artworkURL, for: updated)
        }
    }

    private func fetchArtwork(from url: URL, for state: PlaybackState) {
        artworkTask?.cancel()
        artworkTask = Task { [weak self] in
            guard let self else { return }
            guard let data = try? await ImageService.shared.fetchImageData(from: url),
                  !Task.isCancelled else { return }

            guard self.playbackState.title == state.title,
                  self.playbackState.artist == state.artist else { return }

            var updated = state
            updated.artwork = data
            self.playbackState = updated
            self.lastArtworkURL = url.absoluteString
        }
    }

    private func loadLatestTrack() async -> NeteaseTrack? {
        await Task.detached(priority: .utility) {
            let databaseURL = FileManager.default.homeDirectoryForCurrentUser
                .appending(path: NeteaseMusicController.databaseRelativePath)
            guard FileManager.default.fileExists(atPath: databaseURL.path) else { return nil }

            let process = Process()
            let output = Pipe()
            process.executableURL = URL(filePath: "/usr/bin/sqlite3")
            process.arguments = [
                "-json",
                databaseURL.path,
                "SELECT jsonStr FROM historyTracks ORDER BY playtime DESC LIMIT 1;"
            ]
            process.standardOutput = output

            do {
                try process.run()
                process.waitUntilExit()
                guard process.terminationStatus == 0 else { return nil }

                let rows = try JSONDecoder().decode(
                    [NeteaseHistoryRow].self,
                    from: output.fileHandleForReading.readDataToEndOfFile()
                )
                guard let json = rows.first?.jsonStr.data(using: .utf8) else { return nil }
                return try JSONDecoder().decode(NeteaseTrack.self, from: json)
            } catch {
                return nil
            }
        }.value
    }

    private func executeControlMenuAction(titles: [String]) async -> Bool {
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [promptKey: true] as CFDictionary
        guard AXIsProcessTrustedWithOptions(options) else {
            return false
        }

        guard let application = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == Self.bundleIdentifier
        }) else {
            return false
        }

        let applicationElement = AXUIElementCreateApplication(application.processIdentifier)
        guard let menuBar = elementAttribute(applicationElement, kAXMenuBarAttribute as CFString),
              let controlMenu = children(of: menuBar).first(where: {
                  guard let title = stringAttribute($0, kAXTitleAttribute as CFString) else {
                      return false
                  }
                  return ["控制", "Control"].contains(title)
              }),
              AXUIElementPerformAction(controlMenu, kAXPressAction as CFString) == .success else {
            return false
        }

        // The menu is populated only after its menu-bar item is opened.
        try? await Task.sleep(for: .milliseconds(80))

        for title in titles {
            if let item = descendant(of: controlMenu, matchingTitle: title, depth: 4),
               AXUIElementPerformAction(item, kAXPressAction as CFString) == .success {
                return true
            }
        }
        return false
    }

    private func sendKeyboardShortcut(
        keyCode: CGKeyCode,
        flags: CGEventFlags = []
    ) -> Bool {
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [promptKey: true] as CFDictionary
        guard AXIsProcessTrustedWithOptions(options),
              let application = NSWorkspace.shared.runningApplications.first(where: {
                  $0.bundleIdentifier == Self.bundleIdentifier
              }),
              let keyDown = CGEvent(
                  keyboardEventSource: nil,
                  virtualKey: keyCode,
                  keyDown: true
              ),
              let keyUp = CGEvent(
                  keyboardEventSource: nil,
                  virtualKey: keyCode,
                  keyDown: false
              ) else {
            return false
        }

        keyDown.flags = flags
        keyUp.flags = flags
        keyDown.postToPid(application.processIdentifier)
        keyUp.postToPid(application.processIdentifier)
        return true
    }

    private func elementAttribute(_ element: AXUIElement, _ attribute: CFString) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
              let value else { return nil }
        return (value as! AXUIElement)
    }

    private func stringAttribute(_ element: AXUIElement, _ attribute: CFString) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else {
            return nil
        }
        return value as? String
    }

    private func children(of element: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element,
            kAXChildrenAttribute as CFString,
            &value
        ) == .success else {
            return []
        }
        return value as? [AXUIElement] ?? []
    }

    private func descendant(
        of element: AXUIElement,
        matchingTitle title: String,
        depth: Int
    ) -> AXUIElement? {
        guard depth > 0 else { return nil }

        for child in children(of: element) {
            if stringAttribute(child, kAXTitleAttribute as CFString) == title {
                return child
            }
            if let match = descendant(of: child, matchingTitle: title, depth: depth - 1) {
                return match
            }
        }
        return nil
    }

    private func setLocalPlaybackState(isPlaying: Bool) {
        var updated = playbackState
        updated.isPlaying = isPlaying
        updated.lastUpdated = Date()
        playbackState = updated
    }
}

private struct NeteaseHistoryRow: Decodable {
    let jsonStr: String
}

private struct NeteaseTrack: Decodable {
    let id: String
    let name: String
    let artists: [NeteaseArtist]
    private let albumInfo: NeteaseAlbum?

    var title: String { name }
    var artist: String { artists.map(\.name).joined(separator: ", ") }
    var artworkURL: URL? {
        guard let value = albumInfo?.picUrl ?? albumInfo?.cover else { return nil }
        return URL(string: value.replacingOccurrences(of: "http://", with: "https://"))
    }

    var album: String { albumInfo?.name ?? "" }
    var duration: Double { durationMilliseconds / 1000 }

    private enum CodingKeys: String, CodingKey {
        case id, name, artists, albumInfo = "album"
        case durationMilliseconds = "duration"
    }

    private let durationMilliseconds: Double
}

private struct NeteaseArtist: Decodable {
    let name: String
}

private struct NeteaseAlbum: Decodable {
    let name: String
    let picUrl: String?
    let cover: String?
}
