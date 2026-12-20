import Foundation
import EiderCore

struct LoadedText {
    var text: String
    var lineEnding: LineEnding
    var hasBOM: Bool
    /// 改行コードが混ざっていた（保存すると lineEnding にそろう）
    var hasMixedLineEndings = false
}

enum FileIOError: LocalizedError {
    case notUTF8(URL)
    case binary(URL)

    var errorDescription: String? {
        switch self {
        case .notUTF8(let url): return String(localized: "“\(url.lastPathComponent)” can’t be read as UTF-8.")
        case .binary(let url): return String(localized: "“\(url.lastPathComponent)” doesn’t appear to be a text file.")
        }
    }

    var recoverySuggestion: String? {
        switch self {
        case .notUTF8: return String(localized: "EiderEditor works only with UTF-8 files.")
        case .binary: return String(localized: "Binary files can’t be opened.")
        }
    }
}

/// UTF-8 専用の読み書き。内部では改行を LF に統一し、保存時に元の改行コードへ戻す。
enum FileIO {
    static func load(_ url: URL) throws -> LoadedText {
        var data = try Data(contentsOf: url, options: .mappedIfSafe)
        let hasBOM = data.starts(with: [0xEF, 0xBB, 0xBF])
        if hasBOM { data = data.dropFirst(3) }
        if data.prefix(8192).contains(0) { throw FileIOError.binary(url) }
        guard let text = String(data: data, encoding: .utf8) else { throw FileIOError.notUTF8(url) }
        let (ending, mixed) = Newlines.detect(data)
        return LoadedText(text: Newlines.normalize(text), lineEnding: ending, hasBOM: hasBOM,
                          hasMixedLineEndings: mixed)
    }

    static func save(text: String, to url: URL, lineEnding: LineEnding, hasBOM: Bool) throws {
        var data = Data()
        if hasBOM { data.append(contentsOf: [0xEF, 0xBB, 0xBF]) }
        data.append(contentsOf: Newlines.denormalize(text, to: lineEnding).utf8)
        // シンボリックリンクならリンク先に書く（アトミック書き込みはリンク自体を普通のファイルに置き換えてしまうため）
        let target = url.resolvingSymlinksInPath()
        // アトミック書き込みでパーミッション（実行権限など）が失われないよう保持する
        let fm = FileManager.default
        let permissions = (try? fm.attributesOfItem(atPath: target.path))?[.posixPermissions]
        try data.write(to: target, options: .atomic)
        if let permissions {
            try? fm.setAttributes([.posixPermissions: permissions], ofItemAtPath: target.path)
        }
    }

    /// 更新日時（シンボリックリンクならリンク先のもの）
    static func modificationDate(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path))?[.modificationDate] as? Date
    }

    /// 同じファイルかどうかの比較に使うパス（シンボリックリンクを解決する）
    static func identityPath(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }
}
