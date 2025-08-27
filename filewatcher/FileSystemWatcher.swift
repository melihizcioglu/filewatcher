import Foundation
import CoreServices

class FileSystemWatcher {
    private var stream: FSEventStreamRef?
    private let path: String
    private let callback: (String, FSEventStreamEventFlags) -> Void

    init(path: String, callback: @escaping (String, FSEventStreamEventFlags) -> Void) {
        self.path = path
        self.callback = callback
    }

    func startMonitoring() {
        var context = FSEventStreamContext(
            version: 0,
            info: UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque()),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            { (_, info, numEvents, eventPathsPointer, eventFlagsPointer, _) in
                guard let info = info else { return }
                let watcher = Unmanaged<FileSystemWatcher>.fromOpaque(info).takeUnretainedValue()

                // eventPathsPointer -> CFArray (kFSEventStreamCreateFlagUseCFTypes sayesinde)
                let cfPaths = Unmanaged<CFArray>.fromOpaque(eventPathsPointer).takeUnretainedValue()
                let count = CFArrayGetCount(cfPaths)
                var paths: [String] = []

                for i in 0..<count {
                    let raw = CFArrayGetValueAtIndex(cfPaths, i)
                    let cfStr = unsafeBitCast(raw, to: CFString.self)
                    paths.append(cfStr as String)
                }

                // eventFlagsPointer her zaman valid pointer -> Optional değil
                let flagsBuffer = UnsafeBufferPointer(start: eventFlagsPointer, count: Int(numEvents))
                for i in 0..<Int(numEvents) {
                    watcher.callback(paths[i], flagsBuffer[i])
                }
            },
            &context,
            [path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.5, // latency (yarım saniye)
            FSEventStreamCreateFlags(
                kFSEventStreamCreateFlagFileEvents |
                kFSEventStreamCreateFlagNoDefer |
                kFSEventStreamCreateFlagUseCFTypes
            )
        )

        guard let stream = stream else {
            print("FSEventStreamCreate failed")
            return
        }

        let queue = DispatchQueue(label: "com.example.FileSystemWatcher")
        FSEventStreamSetDispatchQueue(stream, queue)
        if !FSEventStreamStart(stream) {
            print("FSEventStreamStart failed")
        } else {
            print("Started watching: \(path)")
        }
    }

    func stopMonitoring() {
        guard let stream = stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    deinit {
        stopMonitoring()
    }
}

