import Foundation
#if canImport(Compression)
import Compression
#endif

/// zlib-compressed vehicle data replies.
///
/// Not part of Tesla's published protocol (vehicle-command's universal_message.proto defines only
/// FLAG_USER_COMMAND and FLAG_ENCRYPT_RESPONSE). The bits follow the open-source yoziru/tesla-ble
/// client, which cites field reports in teslamotors/vehicle-command#472 and #547: a GetVehicleData
/// request that sets SUPPORTS lets the car answer with COMPRESSED set and a zlib stream as the
/// decrypted payload, which keeps the reply under the car's BLE response cap (fault 25,
/// RESPONSE_MTU_EXCEEDED). Reply flags are part of the AES-GCM authenticated metadata, so the
/// dispatcher inflates only after the reply has been decrypted and verified.
enum ZlibReply {
    static let compressedFlag: UInt32 = 1 << 3
    static let supportsFlag: UInt32 = 1 << 4
    static let maxInflatedSize = 4096

    /// Extra flags for GetVehicleData requests: offer compression only where it can be inflated.
    static var requestFlags: UInt32 {
#if canImport(Compression)
        return supportsFlag
#else
        return 0
#endif
    }

    /// Inflates one complete zlib (RFC 1950) stream. Returns nil for a malformed, truncated or
    /// oversized stream, or one whose Adler-32 checksum does not match.
    static func inflate(_ data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count > 6 else { return nil }
        let cmf = bytes[0], flg = bytes[1]
        // Deflate method, window <= 32 KiB, valid header check, no preset dictionary.
        guard cmf & 0x0F == 8, cmf >> 4 <= 7,
              (UInt16(cmf) << 8 | UInt16(flg)) % 31 == 0, flg & 0x20 == 0 else { return nil }
        let trailer = bytes[(bytes.count - 4)...]
        let expected = trailer.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        guard let output = rawInflate(Array(bytes[2..<(bytes.count - 4)])),
              !output.isEmpty, adler32(output) == expected else { return nil }
        return Data(output)
    }

    static func adler32(_ bytes: [UInt8]) -> UInt32 {
        var a: UInt32 = 1, b: UInt32 = 0
        for byte in bytes {
            a = (a + UInt32(byte)) % 65521
            b = (b + a) % 65521
        }
        return b << 16 | a
    }

    private static func rawInflate(_ deflate: [UInt8]) -> [UInt8]? {
#if canImport(Compression)
        guard !deflate.isEmpty else { return nil }
        // One spare byte: a result that fills it means the reply exceeds the bound.
        let capacity = maxInflatedSize + 1
        var output = [UInt8](repeating: 0, count: capacity)
        let written = output.withUnsafeMutableBufferPointer { out in
            deflate.withUnsafeBufferPointer { input in
                compression_decode_buffer(out.baseAddress!, capacity, input.baseAddress!, input.count,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0, written <= maxInflatedSize else { return nil }
        return Array(output[..<written])
#else
        return nil
#endif
    }
}
