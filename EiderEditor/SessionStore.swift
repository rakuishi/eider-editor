import Foundation
import EiderCore

/// 1 タブ分の状態。
/// 新しい項目を足すときは必ずオプショナルにする（古い session.json も読めるように）。
nonisolated struct TabState: Codable {
    var id: UUID
    var path: String?
    var dirty: Bool
    var selectionLocation: Int
    var selectionLength: Int
    var lineEnding: LineEnding
    var hasBOM: Bool
    /// 最後に読み込んだ（保存した）ときのファイルの更新日時。終了中に外部で変更されたかの判定に使う
    var modificationDate: Date?
}

nonisolated struct WindowState: Codable {
    var tabs: [TabState]
    var selectedIndex: Int
    var frame: String?
}

nonisolated struct SessionState: Codable {
    var version = 1
    var windows: [WindowState]
}

nonisolated enum SessionLoadResult {
    /// session.json がない（初回起動など）
    case none
    case loaded(SessionState)
    /// 読めなかった。壊れたファイルは退避した先の URL
    case failed(movedTo: URL?)
}

/// 開いているタブと未保存の内容を ~/Library/Application Support/EiderEditor に保存する。
/// 書き込みはすべて 1 本の裏スレッドで順番に行う（書き込みと削除の順序が入れ替わらないように）。
/// 中身は変更しない値だけなので、どのスレッドから使っても安全（Sendable）
nonisolated final class SessionStore: Sendable {
    static let shared = SessionStore()

    let baseURL: URL
    let cacheURL: URL
    let sessionURL: URL
    private var fm: FileManager { .default }
    private let io = DispatchQueue(label: "eider.session-io", qos: .utility)

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        baseURL = support.appendingPathComponent("EiderEditor", isDirectory: true)
        cacheURL = baseURL.appendingPathComponent("Cache", isDirectory: true)
        sessionURL = baseURL.appendingPathComponent("session.json")
        // 編集内容を含むので本人だけが読めるようにする
        try? fm.createDirectory(at: cacheURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    // MARK: - session.json

    func load() -> SessionLoadResult {
        guard fm.fileExists(atPath: sessionURL.path) else { return .none }
        if let data = try? Data(contentsOf: sessionURL),
           let state = try? JSONDecoder().decode(SessionState.self, from: data) {
            return .loaded(state)
        }
        // 読めないファイルは上書きされないよう脇に移しておく
        let stamp = Int(Date().timeIntervalSince1970)
        let backup = baseURL.appendingPathComponent("session-unreadable-\(stamp).json")
        return .failed(movedTo: (try? fm.moveItem(at: sessionURL, to: backup)) != nil ? backup : nil)
    }

    func save(_ state: SessionState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        let url = sessionURL
        io.async { try? data.write(to: url, options: .atomic) }
    }

    // MARK: - 未保存の本文のキャッシュ

    private func cacheFile(_ id: UUID) -> URL {
        cacheURL.appendingPathComponent(id.uuidString + ".txt")
    }

    /// 裏で書き込み、結果（成功したか）をメインスレッドで返す
    func writeCache(id: UUID, text: String, completion: @escaping @MainActor (Bool) -> Void) {
        let url = cacheFile(id)
        io.async {
            let fm = FileManager.default
            var ok = true
            do {
                try Data(text.utf8).write(to: url, options: .atomic)
                try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            } catch {
                ok = false
            }
            DispatchQueue.main.async { completion(ok) }
        }
    }

    func readCache(id: UUID) -> String? {
        io.sync { try? String(contentsOf: cacheFile(id), encoding: .utf8) }
    }

    func removeCache(id: UUID) {
        let url = cacheFile(id)
        io.async { try? FileManager.default.removeItem(at: url) }
    }

    /// 開いているタブのもの以外のキャッシュを消す
    func pruneCaches(keeping ids: Set<UUID>) {
        let dir = cacheURL
        io.async {
            let fm = FileManager.default
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
            for file in files where file.pathExtension == "txt" {
                let name = file.deletingPathExtension().lastPathComponent
                if let id = UUID(uuidString: name), ids.contains(id) { continue }
                try? fm.removeItem(at: file)
            }
        }
    }

    /// 終了前に、たまっている書き込みが終わるまで待つ
    func flush() {
        io.sync {}
    }
}
