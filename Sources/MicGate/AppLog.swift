import Foundation
import Darwin

final class AppLog {
    static let shared = AppLog()

    let directoryURL: URL
    let fileURL: URL

    private let queue = DispatchQueue(label: "com.ziu.MicGate.log")
    private var fd: Int32 = -1

    private init() {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
        directoryURL = library.appendingPathComponent("Logs/MicGate", isDirectory: true)
        fileURL = directoryURL.appendingPathComponent("MicGate.log")

        try? FileManager.default.createDirectory(at: directoryURL,
                                                 withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        if let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize), size > 512 * 1024 {
            try? FileManager.default.removeItem(at: fileURL)
        }
        fd = open(fileURL.path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
    }

    func write(_ message: String) {
        let line = "[\(Date())] \(message)\n"
        let data = Data(line.utf8)
        queue.async { [weak self] in
            guard let self else { return }
            if self.fd < 0 {
                self.fd = open(self.fileURL.path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
            }
            guard self.fd >= 0 else { return }
            data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                _ = Darwin.write(self.fd, base, data.count)
            }
        }
    }

    deinit {
        if fd >= 0 { close(fd) }
    }
}
