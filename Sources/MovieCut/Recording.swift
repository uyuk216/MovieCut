import AVFoundation
import Foundation

/// ボイスオーバー録音・Web カメラ収録(第5波で追加)。
///
/// 録音・収録は AVFoundation のキャプチャセッションで行い、ファイルへ書き出す。
/// できたファイルは通常の素材として取り込み、再生ヘッドの位置へ置く(`CaptureRecordingSheet` → `addMedia`)。
/// 権限(マイク・カメラ)は開始前にまとめて確認し、拒否されたら理由を返す。
///
/// 状態(`state`)と完了の呼び出しは、すべてメインスレッドで扱う(キャプチャの組み立てだけ専用のキューで行う)。
/// 開始は「準備中」に入った時点で次の開始を断る(権限確認・組み立ての非同期の間に二重に始めない)。
///
/// 注意: 実機での録音・収録の動作確認は未実施(カメラ・マイクと権限ダイアログが要るため)。
/// 判定の部分(成否・拡張子・状態遷移)はテストで確かめている。
public final class CaptureRecorder: NSObject, AVCaptureFileOutputRecordingDelegate {
    public enum Mode: String, CaseIterable {
        case voiceOver  // マイクだけ(音声ファイル .m4a)
        case camera     // カメラ+マイク(動画ファイル .mov)

        /// 出力の拡張子(どちらも素材の取り込みが受ける拡張子)。
        public var fileExtension: String { self == .voiceOver ? "m4a" : "mov" }
        public var title: String { self == .voiceOver ? "ボイスオーバー(マイク)" : "Webカメラ(カメラ+マイク)" }
        /// ファイル名の頭(「ボイスオーバー 2026-12-01 12.03.04.m4a」)。
        var baseName: String { self == .voiceOver ? "ボイスオーバー" : "カメラ収録" }
    }

    public enum State: Equatable { case idle, starting, recording, stopping }

    public enum RecorderError: Error, CustomStringConvertible, Equatable {
        case permissionDenied(String)
        case noDevice(String)
        case busy
        case failed(String)

        public var description: String {
            switch self {
            case .permissionDenied(let what): return "\(what)の使用が許可されていません。システム設定のプライバシーで許可してください"
            case .noDevice(let what): return "\(what)が見つかりません"
            case .busy: return "すでに録音・収録中です"
            case .failed(let why): return "録音・収録に失敗しました: \(why)"
            }
        }
    }

    private let sessionQueue = DispatchQueue(label: "moviecut.capture.session")
    private var session: AVCaptureSession?
    private var fileOutput: AVCaptureFileOutput?
    private var stopCompletion: ((Result<URL, RecorderError>) -> Void)?
    /// 開始のあと取り消された(準備中に閉じられた)印。組み立てが済んでも記録へ進めない。
    private var startCancelled = false
    /// 取り消しで止めたときは、できたファイルを消す。
    private var discardOnFinish = false
    public private(set) var state: State = .idle
    public var isRecording: Bool { state == .recording }
    /// stop を呼ばずに記録が終わった(機器が外れた・容量が尽きた等)ときの知らせ。メインスレッドで呼ぶ。
    public var onUnexpectedFinish: ((Result<URL, RecorderError>) -> Void)?

    /// 録音・収録を始める。出力先は呼び出し側が決める(拡張子は `mode.fileExtension` に合わせること)。
    /// メインスレッドから呼ぶ。完了もメインスレッドで返す。
    public func start(mode: Mode, to url: URL, completion: @escaping (Result<Void, RecorderError>) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard state == .idle else { completion(.failure(.busy)); return }
        state = .starting
        startCancelled = false
        let fail: (RecorderError) -> Void = { [weak self] e in
            self?.state = .idle
            completion(.failure(e))
        }
        Self.requestPermission(for: .audio) { [weak self] audioOK in
            guard let self else { return }
            guard !self.startCancelled else { fail(.failed("取り消しました")); return }
            guard audioOK else { fail(.permissionDenied("マイク")); return }
            if mode == .camera {
                Self.requestPermission(for: .video) { videoOK in
                    guard videoOK else { fail(.permissionDenied("カメラ")); return }
                    self.buildAndStart(mode: mode, to: url, completion: completion)
                }
            } else {
                self.buildAndStart(mode: mode, to: url, completion: completion)
            }
        }
    }

    /// 止める。書き出されたファイルの URL を返す(メインスレッドで)。
    public func stop(completion: @escaping (Result<URL, RecorderError>) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard state == .recording, let output = fileOutput else {
            completion(.failure(.failed("録音・収録は始まっていません")))
            return
        }
        state = .stopping
        stopCompletion = completion
        sessionQueue.async { output.stopRecording() }
    }

    /// 取り消す(シートを閉じたとき)。記録中なら止めてファイルを消す。準備中なら記録へ進めない。停止処理中は何もしない。
    public func cancel() {
        dispatchPrecondition(condition: .onQueue(.main))
        switch state {
        case .idle: return
        case .starting: startCancelled = true
        case .stopping: return      // 停止ボタンのあとは、できたファイルを生かす(完了はそのまま届く)
        case .recording:
            discardOnFinish = true
            if let output = fileOutput {
                state = .stopping
                sessionQueue.async { output.stopRecording() }
            }
        }
    }

    static func requestPermission(for type: AVMediaType, completion: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: type) {
        case .authorized: completion(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: type) { granted in
                DispatchQueue.main.async { completion(granted) }
            }
        default: completion(false)
        }
    }

    private func buildAndStart(mode: Mode, to url: URL, completion: @escaping (Result<Void, RecorderError>) -> Void) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            let result: Result<(AVCaptureSession, AVCaptureFileOutput), RecorderError>
            do {
                result = .success(try Self.makeSession(mode: mode))
            } catch let e as RecorderError {
                result = .failure(e)
            } catch {
                result = .failure(.failed(error.localizedDescription))
            }
            DispatchQueue.main.async {
                switch result {
                case .failure(let e):
                    self.state = .idle
                    completion(.failure(e))
                case .success(let (session, output)):
                    if self.startCancelled {
                        self.state = .idle
                        self.sessionQueue.async { session.stopRunning() }
                        completion(.failure(.failed("取り消しました")))
                        return
                    }
                    self.session = session
                    self.fileOutput = output
                    self.state = .recording
                    self.sessionQueue.async {
                        try? FileManager.default.removeItem(at: url)
                        if let audio = output as? AVCaptureAudioFileOutput {
                            // 音声だけの出力は、ファイルの種類つきの開始しか受けない(種類なしは例外になる)
                            audio.startRecording(to: url, outputFileType: .m4a, recordingDelegate: self)
                        } else {
                            output.startRecording(to: url, recordingDelegate: self)
                        }
                    }
                    completion(.success(()))
                }
            }
        }
    }

    /// セッションを組み立てて動かす(記録はまだ始めない)。sessionQueue で呼ぶ。
    private static func makeSession(mode: Mode) throws -> (AVCaptureSession, AVCaptureFileOutput) {
        let session = AVCaptureSession()
        session.beginConfiguration()
        guard let mic = AVCaptureDevice.default(for: .audio) else { throw RecorderError.noDevice("マイク") }
        let micInput = try AVCaptureDeviceInput(device: mic)
        guard session.canAddInput(micInput) else { throw RecorderError.failed("マイクを接続できません") }
        session.addInput(micInput)

        let output: AVCaptureFileOutput
        switch mode {
        case .voiceOver:
            output = AVCaptureAudioFileOutput()
        case .camera:
            guard let cam = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified)
                ?? AVCaptureDevice.default(for: .video) else {
                throw RecorderError.noDevice("カメラ")
            }
            let camInput = try AVCaptureDeviceInput(device: cam)
            guard session.canAddInput(camInput) else { throw RecorderError.failed("カメラを接続できません") }
            session.addInput(camInput)
            output = AVCaptureMovieFileOutput()
        }
        guard session.canAddOutput(output) else { throw RecorderError.failed("記録先を接続できません") }
        session.addOutput(output)
        session.commitConfiguration()
        session.startRunning()
        return (session, output)
    }

    /// 記録の終わりの成否。エラーがあっても「最後まで書けた」印があれば成功(AVFoundation の作法)。
    static func finishedSuccessfully(error: Error?) -> Bool {
        guard let error else { return true }
        return ((error as NSError).userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) == true
    }

    // MARK: AVCaptureFileOutputRecordingDelegate(任意のスレッドから呼ばれる)

    public func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        let ok = Self.finishedSuccessfully(error: error) && FileManager.default.fileExists(atPath: outputFileURL.path)
        let message = error?.localizedDescription ?? "ファイルができませんでした"
        sessionQueue.async { [weak self] in
            self?.session?.stopRunning()
            DispatchQueue.main.async {
                guard let self else { return }
                self.session = nil
                self.fileOutput = nil
                self.state = .idle
                let result: Result<URL, RecorderError> = ok ? .success(outputFileURL) : .failure(.failed(message))
                if self.discardOnFinish {
                    self.discardOnFinish = false
                    self.stopCompletion = nil
                    try? FileManager.default.removeItem(at: outputFileURL)
                    return
                }
                if let completion = self.stopCompletion {
                    self.stopCompletion = nil
                    completion(result)
                } else {
                    self.onUnexpectedFinish?(result)
                }
            }
        }
    }

    // MARK: 保存先

    /// 録音・収録の保存先(画面収録と同じ「ムービー」フォルダ)。同名があれば「-2」を付ける。
    static func outputURL(mode: Mode, in directory: URL, date: Date, fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let base = "\(mode.baseName) \(f.string(from: date))"
        var candidate = directory.appendingPathComponent(base).appendingPathExtension(mode.fileExtension)
        var n = 2
        while fileExists(candidate) {
            candidate = directory.appendingPathComponent("\(base)-\(n)").appendingPathExtension(mode.fileExtension)
            n += 1
        }
        return candidate
    }
}
