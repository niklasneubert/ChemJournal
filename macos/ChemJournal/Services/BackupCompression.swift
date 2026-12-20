import CryptoKit
import Foundation
import zlib

/// Standard RFC-1952 gzip compression/decompression using the system `zlib` library.
/// Output files are standard `.json.gz` archives readable with `gunzip` and Node's `node:zlib`.
nonisolated enum GzipCodec {
    static func compress(_ data: Data, level: Int32 = Z_DEFAULT_COMPRESSION) -> Data? {
        guard !data.isEmpty else { return Data() }
        var stream = z_stream()
        let status = deflateInit2_(&stream, level, Z_DEFLATED, MAX_WBITS + 16, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else { return nil }
        defer { deflateEnd(&stream) }

        let chunkSize = 64 * 1024
        var output = Data(capacity: max(64, data.count / 2))
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        let result: Int32 = data.withUnsafeBytes { rawInput in
            guard let basePtr = rawInput.bindMemory(to: Bytef.self).baseAddress else { return Z_DATA_ERROR }
            stream.next_in = UnsafeMutablePointer(mutating: basePtr)
            stream.avail_in = uInt(data.count)

            var rc: Int32 = Z_OK
            while rc == Z_OK {
                rc = buffer.withUnsafeMutableBufferPointer { bufPtr in
                    stream.next_out = bufPtr.baseAddress
                    stream.avail_out = uInt(chunkSize)
                    let step = deflate(&stream, Z_FINISH)
                    let produced = chunkSize - Int(stream.avail_out)
                    if produced > 0, let addr = bufPtr.baseAddress {
                        output.append(addr, count: produced)
                    }
                    return step
                }
            }
            return rc
        }
        return result == Z_STREAM_END ? output : nil
    }

    static func decompress(_ data: Data) -> Data? {
        guard !data.isEmpty else { return Data() }
        var stream = z_stream()
        let status = inflateInit2_(&stream, MAX_WBITS + 16, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else { return nil }
        defer { inflateEnd(&stream) }

        let chunkSize = 64 * 1024
        var output = Data(capacity: data.count * 2)
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        let result: Int32 = data.withUnsafeBytes { rawInput in
            guard let basePtr = rawInput.bindMemory(to: Bytef.self).baseAddress else { return Z_DATA_ERROR }
            stream.next_in = UnsafeMutablePointer(mutating: basePtr)
            stream.avail_in = uInt(data.count)

            var rc: Int32 = Z_OK
            while rc == Z_OK {
                rc = buffer.withUnsafeMutableBufferPointer { bufPtr in
                    stream.next_out = bufPtr.baseAddress
                    stream.avail_out = uInt(chunkSize)
                    let step = inflate(&stream, Z_NO_FLUSH)
                    let produced = chunkSize - Int(stream.avail_out)
                    if produced > 0, let addr = bufPtr.baseAddress {
                        output.append(addr, count: produced)
                    }
                    return step
                }
            }
            return rc
        }
        return result == Z_STREAM_END ? output : nil
    }
}

/// Content-addressed binary store for embedded `reactionImageData` images shared across backups and version snapshots.
///
/// Images are stored once as raw binary bytes under `BackupBlobs/<sha256-24>.bin`.
/// Backup and version JSON files reference them via the compact marker string `cjblob:<sha256-24>`.
nonisolated final class BackupBlobStore: @unchecked Sendable {
    static let markerPrefix = "cjblob:"
    private static let blobFieldKeys: Set<String> = ["reactionImageData"]

    let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    /// Replaces embedded base64 images inside raw JSON with `cjblob:<hash>` markers and writes unique binaries once.
    func dehydrate(jsonData: Data) -> Data? {
        guard let object = try? JSONSerialization.jsonObject(with: jsonData, options: []) else { return nil }
        let transformed = extract(object)
        guard JSONSerialization.isValidJSONObject(transformed),
              let compact = try? JSONSerialization.data(withJSONObject: transformed, options: []) else {
            return nil
        }
        return compact
    }

    /// Restores `cjblob:<hash>` markers back to their original base64 image strings.
    /// Returns `nil` if the JSON cannot be parsed or a referenced blob is missing.
    func hydrate(jsonData: Data) -> Data? {
        guard let object = try? JSONSerialization.jsonObject(with: jsonData, options: []) else { return nil }
        var missingBlob = false
        let restored = restore(object, missing: &missingBlob)
        guard !missingBlob,
              JSONSerialization.isValidJSONObject(restored),
              let out = try? JSONSerialization.data(withJSONObject: restored, options: []) else {
            return nil
        }
        return out
    }

    /// Collects all `cjblob:<hash>` identifiers referenced inside a JSON payload.
    static func referencedBlobIDs(in jsonData: Data) -> Set<String>? {
        guard let object = try? JSONSerialization.jsonObject(with: jsonData, options: []) else { return nil }
        var ids = Set<String>()
        collectMarkers(object, into: &ids)
        return ids
    }

    /// Removes any `.bin` blob files not present in `keepIDs`.
    @discardableResult
    func garbageCollect(keeping keepIDs: Set<String>) -> Int64 {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        var freed: Int64 = 0
        for file in files where file.pathExtension == "bin" {
            let id = file.deletingPathExtension().lastPathComponent
            guard !keepIDs.contains(id) else { continue }
            let size = Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            if (try? fm.removeItem(at: file)) != nil {
                freed += size
            }
        }
        return freed
    }

    /// Compresses raw JSON after deduplicating embedded images.
    func pack(jsonData: Data) -> Data? {
        guard let slim = dehydrate(jsonData: jsonData) else { return nil }
        return GzipCodec.compress(slim)
    }

    /// Decompresses gzip JSON and restores deduplicated images.
    func unpack(gzipData: Data) -> Data? {
        guard let slim = GzipCodec.decompress(gzipData) else { return nil }
        return hydrate(jsonData: slim)
    }

    /// Reads either a `.json.gz` compressed snapshot or a plain `.json` legacy snapshot transparently.
    func readSnapshot(at url: URL) -> Data? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if url.pathExtension == "gz" {
            return unpack(gzipData: data)
        }
        return hydrate(jsonData: data) ?? data
    }

    // MARK: Internals

    private func blobURL(for id: String) -> URL {
        directory.appendingPathComponent("\(id).bin", isDirectory: false)
    }

    private func storeBase64(_ base64: String) -> String? {
        guard let binary = Data(base64Encoded: base64, options: .ignoreUnknownCharacters), !binary.isEmpty else {
            return nil
        }
        let id = SHA256.hash(data: binary).prefix(12).map { String(format: "%02x", $0) }.joined()
        let target = blobURL(for: id)
        let fm = FileManager.default
        if !fm.fileExists(atPath: target.path) {
            do {
                try fm.createDirectory(at: directory, withIntermediateDirectories: true)
                try binary.write(to: target, options: .atomic)
                // Verify stored file is intact
                guard (try? Data(contentsOf: target)) == binary else { return nil }
            } catch {
                return nil
            }
        }
        return Self.markerPrefix + id
    }

    private func loadBase64(for id: String) -> String? {
        let target = blobURL(for: id)
        guard let binary = try? Data(contentsOf: target), !binary.isEmpty else { return nil }
        return binary.base64EncodedString()
    }

    private func extract(_ value: Any) -> Any {
        if let dict = value as? [String: Any] {
            var out: [String: Any] = Dictionary(minimumCapacity: dict.count)
            for (k, v) in dict {
                if Self.blobFieldKeys.contains(k), let str = v as? String, !str.isEmpty,
                   !str.hasPrefix(Self.markerPrefix), str.count > 256,
                   let marker = storeBase64(str) {
                    out[k] = marker
                } else {
                    out[k] = extract(v)
                }
            }
            return out
        }
        if let arr = value as? [Any] {
            return arr.map { extract($0) }
        }
        return value
    }

    private func restore(_ value: Any, missing: inout Bool) -> Any {
        if let dict = value as? [String: Any] {
            var out: [String: Any] = Dictionary(minimumCapacity: dict.count)
            for (k, v) in dict {
                if Self.blobFieldKeys.contains(k), let str = v as? String, str.hasPrefix(Self.markerPrefix) {
                    let id = String(str.dropFirst(Self.markerPrefix.count))
                    if let b64 = loadBase64(for: id) {
                        out[k] = b64
                    } else {
                        missing = true
                        out[k] = str
                    }
                } else {
                    out[k] = restore(v, missing: &missing)
                }
            }
            return out
        }
        if let arr = value as? [Any] {
            return arr.map { restore($0, missing: &missing) }
        }
        return value
    }

    private static func collectMarkers(_ value: Any, into ids: inout Set<String>) {
        if let dict = value as? [String: Any] {
            for (_, v) in dict { collectMarkers(v, into: &ids) }
        } else if let arr = value as? [Any] {
            for v in arr { collectMarkers(v, into: &ids) }
        } else if let str = value as? String, str.hasPrefix(markerPrefix) {
            ids.insert(String(str.dropFirst(markerPrefix.count)))
        }
    }
}
