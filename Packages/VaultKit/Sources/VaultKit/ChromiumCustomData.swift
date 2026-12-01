import Foundation

/// How Chromium, and so Obsidian, puts clipboard types the Mac doesn't know, like `obsidian/canvas`, on the
/// pasteboard: all of them in one entry of the type `org.chromium.web-custom-data`, as a `base::Pickle` of type and
/// data pairs (Chromium's `ui/base/clipboard/custom_data_helper.cc` and `base/pickle.cc`).
///
/// The pickle starts with the payload's size. The payload holds the number of pairs, then each type and its data as
/// a count of UTF-16 code units followed by the code units, padded with zeros to a multiple of four bytes. Numbers
/// are 32 bits and little-endian, as on every Mac that runs Chromium.
public enum ChromiumCustomData {
    public static let pasteboardType = "org.chromium.web-custom-data"

    public static func encode(_ entries: [(type: String, data: String)]) -> Data {
        var payload: [UInt8] = []
        func append(_ value: UInt32) {
            payload += withUnsafeBytes(of: value.littleEndian, Array.init)
        }
        func append(_ string: String) {
            let units = Array(string.utf16)
            append(UInt32(units.count))
            for unit in units {
                payload += withUnsafeBytes(of: unit.littleEndian, Array.init)
            }
            payload += Array(repeating: 0, count: (4 - payload.count % 4) % 4)
        }
        append(UInt32(entries.count))
        for entry in entries {
            append(entry.type)
            append(entry.data)
        }
        return Data(withUnsafeBytes(of: UInt32(payload.count).littleEndian, Array.init) + payload)
    }

    /// The data of each type, or `nil` when `data` isn't a pickle Chromium would read. When a type comes twice, the
    /// first one counts, as in Chromium.
    public static func decode(_ data: Data) -> [String: String]? {
        let bytes = [UInt8](data)
        guard bytes.count >= 4 else { return nil }
        let payloadSize = Int(UInt32(littleEndian: bytes[0..<4].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }))
        // Chromium takes whatever comes before the payload as the header, which has to end on a four-byte boundary.
        guard payloadSize <= bytes.count - 4, (bytes.count - payloadSize) % 4 == 0 else { return nil }
        var reader = Reader(bytes: bytes[(bytes.count - payloadSize)...])
        guard let count = reader.readUInt32() else { return nil }
        var result: [String: String] = [:]
        for _ in 0..<count {
            guard let type = reader.readString16(), let value = reader.readString16() else { return nil }
            if result[type] == nil {
                result[type] = value
            }
        }
        return result
    }

    private struct Reader {
        var bytes: ArraySlice<UInt8>

        mutating func readUInt32() -> UInt32? {
            guard bytes.count >= 4 else { return nil }
            let value = bytes.prefix(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
            bytes = bytes.dropFirst(4)
            return UInt32(littleEndian: value)
        }

        mutating func readString16() -> String? {
            guard let length = readUInt32().map({ Int32(bitPattern: $0) }), length >= 0 else { return nil }
            let byteCount = Int(length) * 2
            guard bytes.count >= byteCount else { return nil }
            let units = stride(from: bytes.startIndex, to: bytes.startIndex + byteCount, by: 2).map { index in
                UInt16(bytes[index]) | UInt16(bytes[index + 1]) << 8
            }
            // The padding, which may be cut short at the very end, as Chromium allows.
            bytes = bytes.dropFirst(min(byteCount + (4 - byteCount % 4) % 4, bytes.count))
            return String(decoding: units, as: UTF16.self)
        }
    }
}
