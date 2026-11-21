import Darwin
import Foundation
import LatchkeeCore

/// Reading files to attach and naming them (Decision 14, Question 7).
public enum AttachmentFile {
    /// A file of this size or more shows a warning under its row (Question 2).
    public static let warningSize = 10 * 1024 * 1024
    /// The largest attachment the inspector shows as text (Question 4a).
    public static let inlineTextLimit = 64 * 1024

    public enum ReadError: LocalizedError, Equatable {
        case unreadable(String, Int32)
        case changed(String)

        public var errorDescription: String? {
            switch self {
            case let .unreadable(name, code):
                "“\(name)” couldn't be read (\(String(cString: strerror(code))))."
            case .changed(let name):
                "“\(name)” changed while it was being read. Add it again."
            }
        }
    }

    /// Reads a file straight into `SecureBytes`: its size from `fstat`, then
    /// `read(2)` into a buffer of that size, so no full `Data` copy exists. A
    /// file that ends early or grows while it is read is refused.
    public static func read(_ url: URL) throws -> SecureBytes {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let name = url.lastPathComponent
        let fd = open(url.path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { throw ReadError.unreadable(name, errno) }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw ReadError.unreadable(name, errno) }
        guard info.st_mode & S_IFMT == S_IFREG else { throw ReadError.unreadable(name, EISDIR) }
        let size = Int(info.st_size)
        return try SecureBytes(count: size) { (buffer: UnsafeMutableRawBufferPointer) throws(ReadError) in
            var offset = 0
            while offset < size {
                let n = Darwin.read(fd, buffer.baseAddress! + offset, size - offset)
                if n < 0 {
                    if errno == EINTR { continue }
                    throw .unreadable(name, errno)
                }
                if n == 0 { throw .changed(name) }  // ended early
                offset += n
            }
            var extra: UInt8 = 0
            if Darwin.read(fd, &extra, 1) != 0 { throw .changed(name) }  // grew
        }
    }

    /// `name` made unique among `taken` by adding " (2)", " (3)", and so on
    /// before the extension (Question 7).
    public static func uniqueName(_ name: String, among taken: Set<String>) -> String {
        guard taken.contains(name) else { return name }
        let url = URL(fileURLWithPath: name)
        let ext = url.pathExtension
        let base = ext.isEmpty ? name : String(name.dropLast(ext.count + 1))
        var n = 2
        while true {
            let candidate = ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)"
            if !taken.contains(candidate) { return candidate }
            n += 1
        }
    }

    /// The attachment as text for the inspector: at most 64 KiB, not empty,
    /// and valid UTF-8; nil otherwise. The caller drops the `String` when the
    /// row disappears (a Known Limit: it can't be wiped).
    public static func inlineText(_ content: InnerHeader.Binary.Content) -> String? {
        func decode(_ buffer: UnsafeRawBufferPointer) -> String? {
            guard (1...inlineTextLimit).contains(buffer.count) else { return nil }
            // Returns nil for invalid UTF-8 (String(validating:) needs macOS 15).
            return String(bytes: buffer.bindMemory(to: UInt8.self), encoding: .utf8)
        }
        switch content {
        case .protected(let secret): return secret.withUnsafeBytes(decode)
        case .plain(let bytes): return bytes.withUnsafeBytes(decode)
        }
    }
}
