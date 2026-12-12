import Foundation
import StingSpeech

@main enum MicrophoneWorkerCheck {
    static func main() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(
            "sting-mic-fake-\(UUID().uuidString).py")
        let released = file.appendingPathExtension("released")
        defer {
            try? FileManager.default.removeItem(at: file)
            try? FileManager.default.removeItem(at: released)
        }
        try """
        import sys,struct,time
        def emit(kind,data=b''):
            sys.stdout.buffer.write(bytes([kind])+struct.pack('<I',len(data))+data)
            sys.stdout.buffer.flush()
        mode=sys.argv[1]
        emit(1,struct.pack('<d',48000))
        while True:
            command=sys.stdin.buffer.read(1)
            if not command: break
            if command==b'\\x01':
                if mode=='hang-start': time.sleep(60)
                if mode=='exit': sys.exit(1)
                emit(2,struct.pack('<dfff',48000,0.1,0.2,0.3))
                emit(3)
            elif command==b'\\x02':
                if mode=='hang-stop': time.sleep(60)
                emit(4)
        if mode=='normal':
            with open(sys.argv[2],'w') as marker: marker.write('released')
        """.write(to: file, atomically: true, encoding: .utf8)
        func make(_ mode: String) -> MicrophoneWorker {
            MicrophoneWorker(
                deviceID: 1, executableURL: URL(fileURLWithPath: "/usr/bin/python3"),
                arguments: [file.path, mode, released.path])
        }
        let normal = make("normal")
        _ = try await normal.prepare()
        try await normal.start { _ in }
        var running = await normal.isRunning
        precondition(running)
        await normal.stop()
        running = await normal.isRunning
        precondition(!running)
        try await normal.start { _ in }
        await normal.stop()
        await normal.shutdown()
        await normal.waitForShutdown()
        precondition(
            FileManager.default.fileExists(atPath: released.path),
            "Healthy helper was killed instead of releasing on EOF")
        try FileManager.default.removeItem(at: released)
        func releaseByScope() async throws {
            let scoped = make("normal")
            _ = try await scoped.prepare()
        }
        try await releaseByScope()
        for _ in 0..<80 {
            if FileManager.default.fileExists(atPath: released.path) { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        precondition(
            FileManager.default.fileExists(atPath: released.path),
            "Dropping the worker skipped orderly helper release")

        let stuck = make("hang-start")
        _ = try await stuck.prepare()
        let attempt = Task { try await stuck.start { _ in } }
        try await Task.sleep(for: .milliseconds(100))
        let began = Date()
        await stuck.stop()
        do {
            try await attempt.value
            preconditionFailure("Cancelled startup succeeded")
        } catch { precondition(Date().timeIntervalSince(began) < 1) }
        await stuck.shutdown()
        await stuck.waitForShutdown()

        let stop = make("hang-stop")
        try await stop.start { _ in }
        let stopping = Date()
        await stop.stop()
        precondition(Date().timeIntervalSince(stopping) < 2)
        running = await stop.isRunning
        precondition(!running)
        await stop.shutdown()
        await stop.waitForShutdown()

        let crashed = make("exit")
        do {
            try await crashed.start { _ in }
            preconditionFailure("Exited worker succeeded")
        } catch {}
        await crashed.shutdown()
        await crashed.waitForShutdown()
        print(
            "Passed helper-process checks: capture/reuse, orderly EOF shutdown, cancelled hung startup, bounded hung shutdown, and child exit."
        )
    }
}
