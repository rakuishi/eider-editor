import Foundation

/// 進行中の Git の操作。コンフリクトマーカーの HEAD が何を指すかは操作によって変わる。
nonisolated enum GitOperation: Equatable, Sendable {
    case merge
    /// onto: 付け替え先（HEAD が指すもの）、branch: rebase しているブランチ（あなたの変更）
    case rebase(onto: String, branch: String?)
    case cherryPick
    case revert
}

/// 開いているファイルの Git 上の状態
nonisolated struct GitStatus: Equatable, Sendable {
    var repoRoot: String
    /// 現在のブランチ名。HEAD がブランチを指していない（detached）ときは nil
    var branch: String?
    /// HEAD のコミット（短縮）。コミットがまだないときは nil
    var headShort: String?
    /// 追跡しているリモートブランチ（例: origin/main）
    var upstream: String?
    /// merge / rebase などの途中なら、その種類
    var operation: GitOperation?

    var branchDisplay: String {
        if let branch { return branch }
        if let headShort { return "detached@\(headShort)" }
        return String(localized: "(no commits)")
    }

    var headDescription: String {
        if let branch {
            guard let headShort else { return "HEAD → \(branch)" }
            return String(localized: "HEAD → \(branch) (\(headShort))")
        }
        if let headShort {
            return String(localized: "HEAD isn’t on a branch (detached: \(headShort))")
        }
        return String(localized: "No commits yet")
    }
}

/// 裏のスレッド（queue）で使うので、メインスレッド専用にはしない
nonisolated enum GitService {
    /// git は 1 本のスレッドで順番に実行する（タブが多くても同時に大量のプロセスを起動しない）
    static let queue = DispatchQueue(label: "eider.git", qos: .utility)

    /// フォルダごとの直近の結果。同じフォルダのタブが続けて問い合わせても git を何度も起動しない。
    /// queue の上でだけ読み書きする（status(for:) の dispatchPrecondition で確かめている）
    nonisolated(unsafe) private static var cache: [String: (date: Date, status: GitStatus?)] = [:]
    private static let cacheLifetime: TimeInterval = 2

    /// ファイルの Git 上の状態。queue の上で呼ぶこと
    static func status(for file: URL) -> GitStatus? {
        dispatchPrecondition(condition: .onQueue(queue))
        let dir = file.deletingLastPathComponent()
        let key = dir.standardizedFileURL.path
        if let hit = cache[key], Date().timeIntervalSince(hit.date) < cacheLifetime { return hit.status }
        let status = computeStatus(in: dir)
        cache[key] = (Date(), status)
        return status
    }

    private static func computeStatus(in dir: URL) -> GitStatus? {
        guard FileManager.default.fileExists(atPath: dir.path),
              let root = run(["rev-parse", "--show-toplevel"], in: dir)?.trimmed, !root.isEmpty
        else { return nil }
        let branch = run(["symbolic-ref", "--short", "-q", "HEAD"], in: dir)?.trimmed.nilIfEmpty
        let short = run(["rev-parse", "--short", "HEAD"], in: dir)?.trimmed.nilIfEmpty
        let upstream = branch == nil ? nil
            : run(["rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}"], in: dir)?.trimmed.nilIfEmpty
        let operation = run(["rev-parse", "--absolute-git-dir"], in: dir)?.trimmed.nilIfEmpty
            .flatMap { detectOperation(gitDir: URL(fileURLWithPath: $0), in: dir) }
        return GitStatus(repoRoot: root, branch: branch, headShort: short, upstream: upstream,
                         operation: operation)
    }

    /// .git 内の作業中ファイルから、進行中の操作を判定する
    static func detectOperation(gitDir: URL, in dir: URL) -> GitOperation? {
        let fm = FileManager.default
        func exists(_ name: String) -> Bool { fm.fileExists(atPath: gitDir.appendingPathComponent(name).path) }
        func read(_ path: String) -> String? {
            (try? String(contentsOf: gitDir.appendingPathComponent(path), encoding: .utf8))?.trimmed.nilIfEmpty
        }
        for rebaseDir in ["rebase-merge", "rebase-apply"] where exists(rebaseDir) {
            let branch = read("\(rebaseDir)/head-name").map {
                $0.hasPrefix("refs/heads/") ? String($0.dropFirst("refs/heads/".count)) : $0
            }
            var onto = "?"
            // .git の中身は信用しない。コミットの番号（16 進数）のときだけ git に渡す（"-" で始まる値をオプションとして読ませない）
            if let sha = read("\(rebaseDir)/onto"), isCommitID(sha) {
                // 付け替え先のコミットをブランチ名で表す（見つからなければ短いハッシュ）
                onto = run(["name-rev", "--name-only", "--no-undefined", "--refs=refs/heads/*", sha], in: dir)?
                    .trimmed.nilIfEmpty ?? String(sha.prefix(7))
            }
            return .rebase(onto: onto, branch: branch)
        }
        if exists("MERGE_HEAD") { return .merge }
        if exists("CHERRY_PICK_HEAD") { return .cherryPick }
        if exists("REVERT_HEAD") { return .revert }
        return nil
    }

    static func isCommitID(_ s: String) -> Bool {
        (4...64).contains(s.utf8.count) && s.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) || (0x41...0x46).contains($0) }
    }

    /// リポジトリの設定（.git/config）で任意のコマンドを動かせる項目を、実行のたびに無効にする。
    /// ダウンロードしたフォルダの .git に仕込まれていても、ファイルを開いただけでコマンドが動かないように。
    /// 今使っているコマンドはどれも読み取りだけで、これらの設定を使わないが、将来 status や diff を使うときの備え
    static let safetyOptions = [
        "-c", "core.fsmonitor=false",       // ファイル監視のコマンド（status などで動く）
        "-c", "core.hooksPath=/dev/null",   // フック
        "-c", "core.pager=cat",             // ページャ
        "-c", "diff.external=",             // 外部の差分ツール
    ]

    /// git を実行して標準出力を返す。失敗時は nil。
    static func run(_ args: [String], in dir: URL) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = safetyOptions + args
        process.currentDirectoryURL = dir
        var env = ProcessInfo.processInfo.environment
        env["GIT_OPTIONAL_LOCKS"] = "0"   // 読み取り時にロックを取らない
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["LC_ALL"] = "C"
        // 起動元のシェルから引き継いだ git の環境変数で、別のリポジトリや外部ツールを使わないようにする
        for key in ["GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_EXTERNAL_DIFF", "GIT_PAGER"] { env[key] = nil }
        process.environment = env
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

nonisolated extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
