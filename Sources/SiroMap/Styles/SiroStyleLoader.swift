import CryptoKit
import Foundation
import Security

/// Fetches and caches map styles locally with compact storage
/// and periodic conditional ETag refresh.
final class SiroStyleLoader {
    static let shared = SiroStyleLoader()

    private let checkInterval: TimeInterval = 4 * 24 * 60 * 60
    private let keychainAccount = "siro_sdk_style_vault_v1"
    private let magic = Data([0x53, 0x56, 0x30, 0x32]) // SV02
    private let queue = DispatchQueue(label: "com.siro.maps.style_loader", qos: .userInitiated)
    private var memoryKey: SymmetricKey?

    private init() {}

    func resolve(url: String, completion: @escaping (String?) -> Void) {
        queue.async {
            if let saved = self.read(url: url), saved.sameUrl {
                DispatchQueue.main.async { completion(saved.body) }
                if Date().timeIntervalSince1970 - saved.checkedAt >= self.checkInterval {
                    self.refreshIfNeeded(url: url, saved: saved)
                }
                return
            }

            let fetched = self.fetch(url: url)
            let result = fetched ?? self.read(url: url)?.body
            DispatchQueue.main.async { completion(result) }
        }
    }

    private func refreshIfNeeded(url: String, saved: SavedStyle) {
        guard let reqUrl = URL(string: url) else { return }
        var req = URLRequest(url: reqUrl, timeoutInterval: 20)
        if !saved.etag.isEmpty {
            req.setValue(saved.etag, forHTTPHeaderField: "If-None-Match")
        }
        let sem = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { data, response, _ in
            defer { sem.signal() }
            guard let http = response as? HTTPURLResponse else { return }
            if http.statusCode == 304 {
                self.write(url: url, body: saved.body, etag: saved.etag)
                return
            }
            guard http.statusCode == 200,
                  let data = data,
                  let minified = self.validateAndMinify(data) else { return }
            let etag = http.value(forHTTPHeaderField: "ETag") ?? ""
            self.write(url: url, body: minified, etag: etag)
        }.resume()
        sem.wait()
    }

    private func fetch(url: String) -> String? {
        guard let reqUrl = URL(string: url) else { return nil }
        let req = URLRequest(url: reqUrl, timeoutInterval: 20)
        var result: String?
        let sem = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { data, response, _ in
            defer { sem.signal() }
            guard let http = response as? HTTPURLResponse,
                  http.statusCode == 200,
                  let data = data,
                  let minified = self.validateAndMinify(data) else { return }
            let etag = http.value(forHTTPHeaderField: "ETag") ?? ""
            self.write(url: url, body: minified, etag: etag)
            result = minified
        }.resume()
        sem.wait()
        return result
    }

    private func validateAndMinify(_ data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["layers"] is [Any],
              let minData = try? JSONSerialization.data(withJSONObject: obj, options: []),
              let str = String(data: minData, encoding: .utf8) else {
            return nil
        }
        return str
    }

    private func fileURL(for url: String) -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        var components = URLComponents(string: url)
        let filtered = components?.queryItems?.filter { $0.name != "v" }
        components?.queryItems = filtered
        let normalized = components?.string ?? url
        let dir = base.appendingPathComponent("siro_styles", isDirectory: true)
        return dir.appendingPathComponent("\(fnv1a(normalized)).style")
    }

    private func read(url: String) -> SavedStyle? {
        guard let file = fileURL(for: url),
              let data = try? Data(contentsOf: file),
              let newline = data.firstIndex(of: 0x0A) else { return nil }

        let headerStr = String(data: data.prefix(upTo: newline), encoding: .utf8) ?? ""
        let parts = headerStr.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        let urlHash = parts.indices.contains(0) ? parts[0] : ""
        let checkedAt = parts.indices.contains(1) ? (Double(parts[1]) ?? 0) : 0
        let etag = parts.indices.contains(2) ? parts[2] : ""

        let payload = data.suffix(from: data.index(after: newline))
        guard payload.count > magic.count,
              payload.prefix(magic.count) == magic else { return nil }

        let encrypted = payload.dropFirst(magic.count)
        guard let key = getOrCreateKey(),
              let box = try? AES.GCM.SealedBox(combined: encrypted),
              let compressed = try? AES.GCM.open(box, using: key),
              let decompressed = try? (compressed as NSData).decompressed(using: .zlib) as Data,
              let body = String(data: decompressed, encoding: .utf8) else {
            return nil
        }

        return SavedStyle(body: body, sameUrl: urlHash == fnv1a(url), checkedAt: checkedAt, etag: etag)
    }

    private func write(url: String, body: String, etag: String) {
        guard let file = fileURL(for: url),
              let raw = body.data(using: .utf8),
              let compressed = try? (raw as NSData).compressed(using: .zlib) as Data,
              let key = getOrCreateKey(),
              let sealed = try? AES.GCM.seal(compressed, using: key).combined else { return }

        let safeEtag = etag.replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "|", with: "")
        let header = "\(fnv1a(url))|\(Int(Date().timeIntervalSince1970))|\(safeEtag)\n"
        guard let headerData = header.data(using: .utf8) else { return }

        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var out = Data(capacity: headerData.count + magic.count + sealed.count)
        out.append(headerData)
        out.append(magic)
        out.append(sealed)
        try? out.write(to: file, options: .atomic)
    }

    private func getOrCreateKey() -> SymmetricKey? {
        if let memoryKey { return memoryKey }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
           let keyData = item as? Data {
            let key = SymmetricKey(data: keyData)
            memoryKey = key
            return key
        }

        let newKey = SymmetricKey(size: .bits256)
        let keyData = newKey.withUnsafeBytes { Data($0) }
        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: keychainAccount,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: keyData
        ]
        if SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess {
            memoryKey = newKey
            return newKey
        }
        memoryKey = newKey
        return newKey
    }

    private func fnv1a(_ value: String) -> String {
        var hash: UInt32 = 0x811c9dc5
        for unit in value.utf16 {
            hash = (hash ^ UInt32(unit)) &* 0x01000193
        }
        return String(format: "%08x", hash)
    }

    private struct SavedStyle {
        let body: String
        let sameUrl: Bool
        let checkedAt: TimeInterval
        let etag: String
    }
}
