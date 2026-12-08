import CoreServices
import Foundation

/// Surveillance récursive d'un dossier via FSEvents, exposée comme flux asynchrone de chemins modifiés.
///
/// `@unchecked Sendable` : le flux FSEvents n'est manipulé que dans `init` et `stop()` (protégé par un verrou),
/// les rappels arrivent sur une file série dédiée et ne font que pousser dans la continuation (thread-safe).
final class FSEventsWatcher: @unchecked Sendable {
    let events: AsyncStream<[String]>

    private let continuation: AsyncStream<[String]>.Continuation
    private let queue = DispatchQueue(label: "chps.vault.fsevents", qos: .utility)
    private let lock = NSLock()
    private var stream: FSEventStreamRef?

    init(path: String, latency: CFTimeInterval = 0.3) {
        let (events, continuation) = AsyncStream.makeStream(of: [String].self, bufferingPolicy: .bufferingNewest(64))
        self.events = events
        self.continuation = continuation

        var context = FSEventStreamContext(version: 0,
                                           info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, paths, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<FSEventsWatcher>.fromOpaque(info).takeUnretainedValue()
            let changed = (unsafeBitCast(paths, to: NSArray.self) as? [String]) ?? []
            watcher.continuation.yield(changed)
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes
            | kFSEventStreamCreateFlagFileEvents
            | kFSEventStreamCreateFlagNoDefer)
        guard let stream = FSEventStreamCreate(nil, callback, &context, [path] as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                                               latency, flags) else {
            continuation.finish()
            return
        }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
    }

    func stop() {
        lock.lock()
        defer { lock.unlock() }
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
        continuation.finish()
    }

    deinit { stop() }
}
