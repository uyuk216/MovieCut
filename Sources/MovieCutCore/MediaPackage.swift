import Foundation

/// パッケージとして保存: プロジェクトと、使っている素材を 1 つのフォルダにまとめる。
/// 素材は `media/` に置き、プロジェクトの参照は相対パスにする(目印 `mediaHints` も同じ相対パス)。
public enum MediaPackage {
    /// コピーの計画。`copies` の `from` は元のパス、`to` はパッケージ内の相対パス(例 "media/a.mp4")。
    public struct Plan: Equatable {
        public var project: Project
        public var copies: [Copy]
        /// 元のファイルが無くてコピーできなかった参照(元のパス)。
        public var skipped: [String]
        public struct Copy: Equatable {
            public var from: String
            public var to: String
        }
    }

    /// 素材の参照を集めて計画を立てる。同じ元のパスは 1 回だけコピーし、同名の別ファイルには番号を付ける。
    /// `size` は各素材のバイト数(読めなければ nil)。`exists` でコピー元の有無を判定する。
    public static func plan(_ project: Project, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
                            size: (String) -> Int64? = { _ in nil },
                            modified: (String) -> Double? = { _ in nil },
                            proxyFile: (String) -> URL? = { _ in nil }) -> Plan {
        var p = project
        var copies: [Plan.Copy] = []
        var skipped: [String] = []
        var mapping: [String: String] = [:]     // 元のパス → パッケージ内の相対パス
        var usedNames: Set<String> = []
        var hints: [String: MediaHint] = [:]
        var assets: [String: ProxyAsset] = [:]

        func destination(for src: String) -> String {
            if let d = mapping[src] { return d }
            let base = (src as NSString).lastPathComponent
            var name = base
            var n = 2
            let stem = (base as NSString).deletingPathExtension
            let ext = (base as NSString).pathExtension
            while usedNames.contains(name.lowercased()) {
                name = ext.isEmpty ? "\(stem)-\(n)" : "\(stem)-\(n).\(ext)"
                n += 1
            }
            usedNames.insert(name.lowercased())
            let rel = "media/\(name)"
            mapping[src] = rel
            return rel
        }

        /// 1 つの参照をコピー対象に加え、パッケージ内のパスを返す。元が無い(コピーできない)ときは nil(`skipped` に入れる)。
        func packaged(_ src: String) -> String? {
            guard exists(src) else {
                if !skipped.contains(src) { skipped.append(src) }
                return nil
            }
            let rel = destination(for: src)
            if mapping[src] == rel, !copies.contains(where: { $0.from == src }) {
                copies.append(Plan.Copy(from: src, to: rel))
                hints[src] = MediaHint(relative: rel, size: size(src))
                // 生成プロキシもプロジェクト資産として同梱する(`proxies/`)。原本が無くて同梱しない素材には付けない
                if let px = proxyFile(src), exists(px.path) {
                    let prel = "\(ProxyAssets.folderName)/\(px.lastPathComponent)"
                    if !copies.contains(where: { $0.to == prel }) { copies.append(Plan.Copy(from: px.path, to: prel)) }
                    assets[rel] = ProxyAsset(file: prel, sourceSize: size(src), sourceModified: modified(src))
                }
            }
            return rel
        }

        // 最上位だけでなく、複合の内側・シーン定義の中の素材も集める(漏れると、開いた先で素材が欠ける)
        func walk(_ tracks: inout [Track]) {
            for ti in tracks.indices {
                for ci in tracks[ti].clips.indices {
                    if let src = tracks[ti].clips[ci].src, !src.isEmpty, let rel = packaged(src) {
                        tracks[ti].clips[ci].src = rel
                    }
                    // マルチカムクリップの、使っていないアングルの素材も同梱する(切り替えたとき開いた先で欠けないように)
                    if tracks[ti].clips[ci].extra["multicam"] != nil, var info = tracks[ti].clips[ci].multicam {
                        for ai in info.angles.indices {
                            if let src = info.angles[ai].clip.src, !src.isEmpty, let rel = packaged(src) { info.angles[ai].clip.src = rel }
                        }
                        tracks[ti].clips[ci].multicam = info
                    }
                    if tracks[ti].clips[ci].tracks != nil {
                        var inner = tracks[ti].clips[ci].tracks!
                        walk(&inner)
                        tracks[ti].clips[ci].tracks = inner
                    }
                }
            }
        }
        walk(&p.tracks)
        for si in p.scenes.indices { walk(&p.scenes[si].tracks) }
        // グループ方式の角度の素材も同梱し、パッケージ内の相対パスへ書き換える(切り替えたとき開いた先で欠けないように)。
        // packaged() を通るため mapping に載り、mediaFingerprints／mediaPool の付け替えも自動で追従する。
        for gi in p.multicams.indices {
            for ai in p.multicams[gi].angles.indices {
                if let src = p.multicams[gi].angles[ai].clip.src, !src.isEmpty, let rel = packaged(src) {
                    p.multicams[gi].angles[ai].clip.src = rel
                }
            }
        }
        p.mediaHints = hints
        p.proxyAssets = assets
        // フィンガープリントと素材プールも、パッケージ後のパスへ付け替える
        var fps: [String: MediaFingerprint] = [:]
        for (k, v) in p.mediaFingerprints { fps[mapping[k] ?? k] = v }
        p.mediaFingerprints = fps
        p.mediaPool = p.mediaPool.map { mapping[$0] ?? $0 }
        // 素材ライブラリのメタデータ・台本連動・外部プロキシの関連付けも、パッケージ内の相対パスへ付け替える
        var pl: [String: String] = [:]
        for (k, v) in p.proxyLinks { pl[mapping[k] ?? k] = v }
        p.proxyLinks = pl
        MediaRelinker.rekeyMediaRefs(&p, mapping)
        return Plan(project: p, copies: copies, skipped: skipped)
    }

    /// 計画どおりに `folder` へ書く。プロジェクトは `folder/<name>.mcpjc` に書く。
    /// 戻り値は書いたプロジェクトのファイル。
    ///
    /// 書き方はアトミック(第6波 N-9): まず隣の一時フォルダへ全部書き、
    /// 完成してから入れ替える。素材のコピー等で失敗しても、例外になるだけで
    /// `folder` は手付かずのまま(既存のパッケージも壊れない)。一時フォルダは
    /// 成功・失敗どちらでも残さない。
    ///
    /// 既存の `folder` は丸ごと入れ替えるので、中身がパッケージ(直下にプロジェクトファイルがある)
    /// でないフォルダは入れ替えずに `MediaPackageError.notAPackage` にする(関係ないファイルを消さないため)。
    /// 退避→配置の間でプロセスが落ちた場合は、隣に `.<名前>.old-…`(元のパッケージ)が残る。
    @discardableResult
    public static func write(_ plan: Plan, to folder: URL, projectName: String, fileManager: FileManager = .default) throws -> URL {
        let parent = folder.deletingLastPathComponent()
        if fileManager.fileExists(atPath: folder.path), !isPackageFolder(folder, fileManager: fileManager) {
            throw MediaPackageError.notAPackage(path: folder.path)
        }
        try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
        let tmp = parent.appendingPathComponent(".\(folder.lastPathComponent).tmp-\(UUID().uuidString)")
        do {
            try fileManager.createDirectory(at: tmp, withIntermediateDirectories: true)
            for c in plan.copies {
                let dest = tmp.appendingPathComponent(c.to)
                try fileManager.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fileManager.copyItem(atPath: c.from, toPath: dest.path)
            }
            let file = tmp.appendingPathComponent("\(projectName).\(ProjectFileExtension.current)")
            try plan.project.save(to: file)
        } catch {
            try? fileManager.removeItem(at: tmp)
            throw error
        }
        // 入れ替え: 既存があれば退避してから置き、退避分を消す。
        // 退避→配置の間で失敗したら、退避分を戻してから例外にする。
        let backup = parent.appendingPathComponent(".\(folder.lastPathComponent).old-\(UUID().uuidString)")
        let hadExisting = fileManager.fileExists(atPath: folder.path)
        do {
            if hadExisting { try fileManager.moveItem(at: folder, to: backup) }
            try fileManager.moveItem(at: tmp, to: folder)
        } catch {
            if hadExisting, !fileManager.fileExists(atPath: folder.path) {
                try? fileManager.moveItem(at: backup, to: folder)
            }
            try? fileManager.removeItem(at: tmp)
            throw error
        }
        if hadExisting { try? fileManager.removeItem(at: backup) }
        return folder.appendingPathComponent("\(projectName).\(ProjectFileExtension.current)")
    }

    /// 空のフォルダか、直下にプロジェクトファイルがあるフォルダなら true(入れ替えてよい)。
    static func isPackageFolder(_ folder: URL, fileManager: FileManager) -> Bool {
        guard let names = try? fileManager.contentsOfDirectory(atPath: folder.path) else { return false }
        let visible = names.filter { !$0.hasPrefix(".") }
        return visible.isEmpty || visible.contains { ProjectFileExtension.isReadableFile(URL(fileURLWithPath: $0)) }
    }
}

public enum MediaPackageError: Error, LocalizedError, Equatable {
    case notAPackage(path: String)
    public var errorDescription: String? {
        switch self {
        case .notAPackage(let path): return "パッケージではないフォルダは上書きしません: \(path)"
        }
    }
}
