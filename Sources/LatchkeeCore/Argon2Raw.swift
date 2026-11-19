import CArgon2

/// Argon2 variants used by KDBX 4 (Argon2i is not used by KeePass).
public enum Argon2Variant: Sendable {
    case d
    case id

    var cType: argon2_type {
        switch self {
        case .d: Argon2_d
        case .id: Argon2_id
        }
    }
}

/// Argon2 algorithm versions a KDBX 4 VariantDictionary may specify.
public enum Argon2Version: UInt32, Sendable {
    case v10 = 0x10
    case v13 = 0x13
}

struct Argon2Error: Error, Equatable, CustomStringConvertible {
    let code: Int32
    var description: String { String(cString: argon2_error_message(code)) }
}

/// Thin, synchronous wrapper over `argon2_ctx`.
///
/// Uses `argon2_ctx` rather than the `*_hash_raw` helpers because those fix the
/// version at 0x13, while KDBX 4 files may use 0x10 (Decision 1, design item 16).
/// libargon2 wipes its working memory before freeing it (`FLAG_clear_internal_memory`).
/// Callers own the returned bytes; `Argon2KDF` will move them into `SecureBytes`.
enum Argon2Raw {
    static func hash(
        variant: Argon2Variant,
        version: Argon2Version,
        password: [UInt8],
        salt: [UInt8],
        secret: [UInt8] = [],
        associatedData: [UInt8] = [],
        iterations: UInt32,
        memoryKiB: UInt32,
        parallelism: UInt32,
        length: Int
    ) throws(Argon2Error) -> [UInt8] {
        var output = [UInt8](repeating: 0, count: length)
        var pwd = password
        var slt = salt
        var sec = secret
        var ad = associatedData

        let code: Int32 = output.withUnsafeMutableBufferPointer { out in
            pwd.withUnsafeMutableBufferPointer { pwdBuf in
                slt.withUnsafeMutableBufferPointer { saltBuf in
                    sec.withUnsafeMutableBufferPointer { secBuf in
                        ad.withUnsafeMutableBufferPointer { adBuf in
                            var context = argon2_context(
                                out: out.baseAddress,
                                outlen: UInt32(out.count),
                                pwd: pwdBuf.baseAddress,
                                pwdlen: UInt32(pwdBuf.count),
                                salt: saltBuf.baseAddress,
                                saltlen: UInt32(saltBuf.count),
                                secret: secBuf.baseAddress,
                                secretlen: UInt32(secBuf.count),
                                ad: adBuf.baseAddress,
                                adlen: UInt32(adBuf.count),
                                t_cost: iterations,
                                m_cost: memoryKiB,
                                lanes: parallelism,
                                threads: parallelism,
                                version: version.rawValue,
                                allocate_cbk: nil,
                                free_cbk: nil,
                                flags: 0
                            )
                            return argon2_ctx(&context, variant.cType)
                        }
                    }
                }
            }
        }

        // Inputs were copies; wipe them before returning.
        for i in pwd.indices { pwd[i] = 0 }
        for i in sec.indices { sec[i] = 0 }

        guard code == 0 else {
            for i in output.indices { output[i] = 0 }
            throw Argon2Error(code: code)
        }
        return output
    }
}
