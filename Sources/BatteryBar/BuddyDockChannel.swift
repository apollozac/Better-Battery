#if !APP_STORE
import Foundation

enum BuddyMood: String, Codable { case quiet, sleepy, happy, charging, full, curious, inspired }

/// Only the visible reading and menu labels cross into the Dock app.
struct BuddyDockState: Codable, Equatable {
    let level: Int?
    let plugged: Bool
    let mood: BuddyMood
    let status: String
    let away: Bool
    let showTitle: String
    let settingsTitle: String
    let dockTitle: String
    let quitTitle: String
}

enum BuddyDockAction: Codable, Equatable {
    case click(CGPoint), toggle(CGPoint), settings, disable
}

/// Private, inherited pipes. No named service, network listener or polling.
/// Messages are newline-delimited JSON; a read may split or combine frames.
@MainActor
final class BuddyDockChannel<Incoming: Codable> {
    private let input: FileHandle
    private let output: FileHandle
    private var pending = Data()
    private var source: DispatchSourceRead?
    private var onClose: (() -> Void)?

    init(input: FileHandle, output: FileHandle) {
        self.input = input
        self.output = output
    }

    func start(receive: @escaping (Incoming) -> Void, closed: @escaping () -> Void) {
        let fd = output.fileDescriptor, readFD = input.fileDescriptor
        // A stopped or quit peer must never freeze or terminate Better Battery.
        guard fcntl(readFD, F_SETFL, fcntl(readFD, F_GETFL) | O_NONBLOCK) != -1,
              fcntl(fd, F_SETNOSIGPIPE, 1) != -1,
              fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK) != -1 else {
            closed()
            return
        }
        onClose = closed
        let reader = DispatchSource.makeReadSource(fileDescriptor: readFD, queue: .main)
        reader.setCancelHandler { [input] in try? input.close() }
        reader.setEventHandler { [weak self] in
            guard let self, self.source != nil else { return }
            // FileHandle.read(upToCount:) may wait for a full buffer on a pipe.
            var bytes = [UInt8](repeating: 0, count: 8192)
            let count = Darwin.read(readFD, &bytes, bytes.count)
            if count < 0 && (errno == EAGAIN || errno == EINTR) { return }
            guard count > 0 else { self.disconnect(); return }
            self.pending.append(contentsOf: bytes.prefix(count))
            while self.source != nil, let end = self.pending.firstIndex(of: 10) {
                guard let message = try? JSONDecoder().decode(Incoming.self, from: self.pending[..<end]) else {
                    self.disconnect()
                    return
                }
                self.pending.removeSubrange(...end)
                receive(message)
            }
            if self.pending.count > 8192 { self.disconnect() }
        }
        source = reader
        reader.resume()
    }

    func send<T: Codable>(_ message: T) {
        guard source != nil else { return }
        do {
            var data = try JSONEncoder().encode(message)
            data.append(10)
            try output.write(contentsOf: data)
        } catch {
            disconnect()
        }
    }

    private func disconnect() {
        let callback = onClose
        close()
        callback?()
    }

    func close() {
        source?.cancel()
        source = nil
        onClose = nil
        try? output.close()
    }
}
#endif
