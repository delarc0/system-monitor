import Foundation

/// Runs a command and returns its stdout, or nil if it failed or overran `timeout`.
///
/// Stdout goes to a temp file, not a Pipe: a Pipe deadlocks a child that fills it
/// unless drained, and reading one to EOF never returns while any grandchild still
/// holds it open, even after the child is killed.
func runProcess(
    _ path: String,
    _ arguments: [String],
    environment: [String: String]? = nil,
    directory: URL? = nil,
    qos: QualityOfService = .default,
    timeout: TimeInterval
) async -> Data? {
    let outputURL = FileManager.default.temporaryDirectory.appendingPathComponent("sysmon-\(UUID().uuidString)")
    guard !Task.isCancelled,
          FileManager.default.createFile(atPath: outputURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
    else { return nil }
    defer { try? FileManager.default.removeItem(at: outputURL) }
    guard let output = try? FileHandle(forWritingTo: outputURL) else { return nil }
    defer { try? output.close() }

    let task = Process()
    task.executableURL = URL(fileURLWithPath: path)
    task.arguments = arguments
    if let environment { task.environment = environment }
    if let directory { task.currentDirectoryURL = directory }
    task.qualityOfService = qos
    task.standardInput = FileHandle.nullDevice
    task.standardOutput = output
    task.standardError = FileHandle.nullDevice

    @Sendable func stop() {
        if task.isRunning { kill(task.processIdentifier, SIGKILL) }
    }

    return await withTaskCancellationHandler {
        await withCheckedContinuation { continuation in
            task.terminationHandler = { finished in
                let succeeded = finished.terminationStatus == 0 && finished.terminationReason == .exit
                continuation.resume(returning: succeeded ? try? Data(contentsOf: outputURL) : nil)
            }
            do {
                try Task.checkCancellation()
                try task.run()
            } catch {
                continuation.resume(returning: nil)
                return
            }
            // Cancellation can arrive between checking the flag and launching.
            if Task.isCancelled { stop() }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: stop)
        }
    } onCancel: {
        stop()
    }
}
