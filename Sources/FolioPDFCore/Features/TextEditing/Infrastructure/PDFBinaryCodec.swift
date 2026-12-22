import Foundation
import zlib

/// zlib FlateDecode inflate/deflate codec for PDF content streams.
public enum PDFBinaryCodec {
    public static func inflateZlib(_ input: Data) -> Data? {
        guard !input.isEmpty else { return Data() }
        var stream = z_stream()
        let status = inflateInit_(&stream, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else { return nil }
        defer { inflateEnd(&stream) }

        var output = Data()
        let chunkSize = 65_536
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        let ok: Bool = input.withUnsafeBytes { rawInput in
            guard let src = rawInput.bindMemory(to: Bytef.self).baseAddress else { return false }
            stream.next_in = UnsafeMutablePointer(mutating: src)
            stream.avail_in = uInt(input.count)

            while true {
                let step = buffer.withUnsafeMutableBytes { rawOut -> Int32 in
                    guard let dst = rawOut.bindMemory(to: Bytef.self).baseAddress else { return Z_MEM_ERROR }
                    stream.next_out = dst
                    stream.avail_out = uInt(chunkSize)
                    return inflate(&stream, Z_NO_FLUSH)
                }
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 {
                    output.append(buffer, count: produced)
                }
                if step == Z_STREAM_END {
                    return true
                }
                if step != Z_OK {
                    return false
                }
            }
        }
        return ok ? output : nil
    }

    public static func deflateZlib(_ input: Data) -> Data? {
        var stream = z_stream()
        let status = deflateInit_(&stream, Z_DEFAULT_COMPRESSION, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else { return nil }
        defer { deflateEnd(&stream) }

        var output = Data()
        let chunkSize = 65_536
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        let ok: Bool = input.withUnsafeBytes { rawInput in
            let base = rawInput.bindMemory(to: Bytef.self).baseAddress
            stream.next_in = base.map { UnsafeMutablePointer(mutating: $0) }
            stream.avail_in = uInt(input.count)

            while true {
                let step = buffer.withUnsafeMutableBytes { rawOut -> Int32 in
                    guard let dst = rawOut.bindMemory(to: Bytef.self).baseAddress else { return Z_MEM_ERROR }
                    stream.next_out = dst
                    stream.avail_out = uInt(chunkSize)
                    return deflate(&stream, Z_FINISH)
                }
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 {
                    output.append(buffer, count: produced)
                }
                if step == Z_STREAM_END {
                    return true
                }
                if step != Z_OK {
                    return false
                }
            }
        }
        return ok ? output : nil
    }
}
