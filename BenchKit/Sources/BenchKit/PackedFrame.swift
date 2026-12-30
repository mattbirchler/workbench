#if canImport(Compression)
import Compression
#endif
import Foundation

/// A message made smaller for the trip, for a device whose hello accepts
/// `CompanionFeature.deflate`.
///
/// One byte that no JSON starts with, the message's size as four bytes
/// (big end first), then the message as raw deflate (RFC 1951). Only messages
/// that get usefully smaller are packed, so a device that accepts these
/// still gets plain ones, and tells them apart by the first byte.
///
/// Packing happens before the relay's sealing: sealed bytes don't shrink.
public enum PackedFrame {
    static let marker: UInt8 = 0x01
    /// Smaller than this, a message already fits in a packet or so.
    static let worthwhile = 1024
    /// The most a message may unpack to, the same as the relay's limit.
    static let limit = 64 << 20

    /// The message packed, or as it was when that wouldn't help. Always as
    /// it was where there's no compression (the Linux host).
    public static func pack(_ message: Data) -> Data {
        #if canImport(Compression)
        guard message.count >= worthwhile, message.count <= limit else { return message }
        // Under nine tenths of the size, or it isn't worth the bother.
        var packed = Data(count: message.count / 10 * 9)
        let header = 5
        let written = packed.withUnsafeMutableBytes { out in
            message.withUnsafeBytes { bytes in
                compression_encode_buffer(out.baseAddress!.advanced(by: header).assumingMemoryBound(to: UInt8.self), out.count - header,
                                          bytes.baseAddress!.assumingMemoryBound(to: UInt8.self), bytes.count,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 else { return message }
        packed[0] = marker
        withUnsafeBytes(of: UInt32(message.count).bigEndian) { size in
            for (index, byte) in size.enumerated() { packed[1 + index] = byte }
        }
        return packed.prefix(header + written)
        #else
        return message
        #endif
    }

    /// The message a frame holds, or nil for a packed one that doesn't open.
    public static func unpack(_ frame: Data) -> Data? {
        guard frame.first == marker else { return frame }
        #if canImport(Compression)
        guard frame.count > 5 else { return nil }
        let size = frame.dropFirst().prefix(4).reduce(0) { $0 << 8 | Int($1) }
        guard size > 0, size <= limit else { return nil }
        // Room for one byte more, so a message longer than it says is caught.
        var message = Data(count: size + 1)
        let written = message.withUnsafeMutableBytes { out in
            frame.dropFirst(5).withUnsafeBytes { bytes in
                compression_decode_buffer(out.baseAddress!.assumingMemoryBound(to: UInt8.self), out.count,
                                          bytes.baseAddress!.assumingMemoryBound(to: UInt8.self), bytes.count,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        guard written == size else { return nil }
        return message.prefix(size)
        #else
        return nil
        #endif
    }
}
