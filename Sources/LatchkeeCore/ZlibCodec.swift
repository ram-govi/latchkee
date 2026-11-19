import zlib

/// Gzip compression of the decrypted KDBX 4 payload (design item 20), using the
/// system `libz` (Decision 2; Apple's Compression framework only does raw DEFLATE).
///
/// `inflate` decodes a single gzip member and lets zlib check the CRC-32 and length
/// trailer; output is capped so a crafted file cannot exhaust memory.
enum ZlibCodec {
    /// Decompressed payloads larger than this are rejected (decompression bombs).
    static let defaultMaxOutput = 512 * 1024 * 1024
    private static let gzipWindowBits: Int32 = 15 + 16
    private static let chunkSize = 64 * 1024

    /// Applies the header's compression flag: `.none` returns the input unchanged.
    static func decompressPayload(_ bytes: [UInt8], compression: PayloadCompression,
                                  maxOutput: Int = defaultMaxOutput) throws(KDBXError) -> [UInt8] {
        switch compression {
        case .none: bytes
        case .gzip: try inflate(bytes, maxOutput: maxOutput)
        }
    }

    static func inflate(_ input: [UInt8], maxOutput: Int = defaultMaxOutput) throws(KDBXError) -> [UInt8] {
        guard !input.isEmpty else { throw .corruptPayload("gzip stream is empty") }
        var stream = z_stream()
        guard inflateInit2_(&stream, gzipWindowBits, zlibVersion(), Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw .corruptPayload("zlib could not start")
        }
        defer { inflateEnd(&stream) }

        var output: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: chunkSize)
        defer { for i in chunk.indices { chunk[i] = 0 } }
        var input = input
        defer { for i in input.indices { input[i] = 0 } }

        let result: Result<Int, KDBXError> = input.withUnsafeMutableBufferPointer { inBuf in
            stream.next_in = inBuf.baseAddress
            stream.avail_in = uInt(inBuf.count)
            while true {
                let (status, produced) = chunk.withUnsafeMutableBufferPointer { outBuf in
                    stream.next_out = outBuf.baseAddress
                    stream.avail_out = uInt(outBuf.count)
                    let status = zlib.inflate(&stream, Z_NO_FLUSH)
                    return (status, outBuf.count - Int(stream.avail_out))
                }
                if output.count + produced > maxOutput {
                    return .failure(.corruptPayload("decompressed data exceeds \(maxOutput / (1024 * 1024)) MB"))
                }
                output += chunk[0..<produced]
                switch status {
                case Z_STREAM_END:
                    return .success(Int(stream.avail_in))
                case Z_OK:
                    continue
                case Z_BUF_ERROR where stream.avail_in == 0:
                    return .failure(.corruptPayload("gzip stream is truncated"))
                case Z_DATA_ERROR:
                    let message = stream.msg.map { String(cString: $0) } ?? "data error"
                    if message.contains("incorrect data check") || message.contains("incorrect length check") {
                        return .failure(.gzipCRCMismatch)
                    }
                    return .failure(.corruptPayload("gzip: \(message)"))
                default:
                    return .failure(.corruptPayload("gzip error \(status)"))
                }
            }
        }
        switch result {
        case .success(let leftover):
            guard leftover == 0 else {
                for i in output.indices { output[i] = 0 }
                throw .corruptPayload("\(leftover) unexpected bytes after the gzip stream")
            }
            return output
        case .failure(let error):
            for i in output.indices { output[i] = 0 }
            throw error
        }
    }

    /// Gzip-compresses data; used by the Phase 3 writer and by tests.
    static func deflate(_ input: [UInt8]) -> [UInt8] {
        var stream = z_stream()
        let initStatus = deflateInit2_(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, gzipWindowBits, 8,
                                       Z_DEFAULT_STRATEGY, zlibVersion(), Int32(MemoryLayout<z_stream>.size))
        precondition(initStatus == Z_OK, "deflateInit2 failed: \(initStatus)")
        defer { deflateEnd(&stream) }

        var output: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: chunkSize)
        var input = input
        input.withUnsafeMutableBufferPointer { inBuf in
            stream.next_in = inBuf.baseAddress
            stream.avail_in = uInt(inBuf.count)
            var status: Int32 = Z_OK
            repeat {
                let produced = chunk.withUnsafeMutableBufferPointer { outBuf in
                    stream.next_out = outBuf.baseAddress
                    stream.avail_out = uInt(outBuf.count)
                    status = zlib.deflate(&stream, Z_FINISH)
                    return outBuf.count - Int(stream.avail_out)
                }
                precondition(status == Z_OK || status == Z_STREAM_END || status == Z_BUF_ERROR, "deflate failed: \(status)")
                output += chunk[0..<produced]
            } while status != Z_STREAM_END
        }
        for i in input.indices { input[i] = 0 }
        for i in chunk.indices { chunk[i] = 0 }
        return output
    }
}
