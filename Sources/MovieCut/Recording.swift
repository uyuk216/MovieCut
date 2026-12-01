import AVFoundation
import Foundation

/// ボイスオーバー録音・Web カメラ収録(第5波で追加)。
///
/// 録音・収録は AVFoundation のキャプチャセッションで行い、ファイルへ書き出す。
/// できたファイルは通常の素材として取り込み、再生ヘッドの位置へ置く想定
/// (配置自体は ClipEditing.place / makeMediaClip が担う)。
/// 権限(マイク・カメラ)は開始前にまとめて確認し、拒否されたら理由を返す。
///
/// 注意: このファイルはビルド確認までで、実機での録音・収録の動作確認は
/// 未実施(カメラ・マイクと権限ダイアログが要るため)。統合時に実機確認すること。
public final class CaptureRecorder: NSObject, AVCaptureFileOutputRecordingDelegate {
    public enum Mode {
        case voiceOver  // マイクだけ(音声ファイル .m4a)
        case camera     // カメラ+マイク(動画ファイル .mov)
    }

    public enum RecorderError: Error, CustomStringConvertible {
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
    public private(set) var isRecording = false

    /// 録音・収録を始める。出力先は呼び出し側が決める(拡張子はモードに合わせること)。
    public func start(mode: Mode, to url: URL, completion: @escaping (Result<Void, RecorderError>) -> Void) {
        guard !isRecording else { completion(.failure(.busy)); return }
        let needsCamera = mode == .camera
        requestPermission(for: .audio) { [weak self] audioOK in
            guard let self else { return }
            guard audioOK else { completion(.failure(.permissionDenied("マイク"))); return }
            if needsCamera {
                self.requestPermission(for: .video) { videoOK in
                    guard videoOK else { completion(.failure(.permissionDenied("カメラ"))); return }
                    self.buildAndStart(mode: mode, to: url, completion: completion)
                }
            } else {
                self.buildAndStart(mode: mode, to: url, completion: completion)
            }
        }
    }

    /// 止める。書き出されたファイルの URL を返す。
    public func stop(completion: @escaping (Result<URL, RecorderError>) -> Void) {
        guard isRecording, let output = fileOutput else {
            completion(.failure(.failed("録音・収録は始まっていません")))
            return
        }
        stopCompletion = completion
        output.stopRecording()
    }

    private func requestPermission(for type: AVMediaType, completion: @escaping (Bool) -> Void) {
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
            do {
                let session = AVCaptureSession()
                session.beginConfiguration()

                guard let mic = AVCaptureDevice.default(for: .audio) else {
                    throw RecorderError.noDevice("マイク")
                }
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

                try? FileManager.default.removeItem(at: url)
                self.session = session
                self.fileOutput = output
                session.startRunning()
                output.startRecording(to: url, recordingDelegate: self)
                self.isRecording = true
                DispatchQueue.main.async { completion(.success(())) }
            } catch let e as RecorderError {
                DispatchQueue.main.async { completion(.failure(e)) }
            } catch {
                DispatchQueue.main.async { completion(.failure(.failed(error.localizedDescription))) }
            }
        }
    }

    // MARK: AVCaptureFileOutputRecordingDelegate

    public func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        sessionQueue.async { [weak self] in
            self?.session?.stopRunning()
            self?.session = nil
            self?.fileOutput = nil
            self?.isRecording = false
        }
        let completion = stopCompletion
        stopCompletion = nil
        if let error {
            // 途中で止まっても、ファイルが残っていれば成功として返す(AVFoundation の作法)。
            if FileManager.default.fileExists(atPath: outputFileURL.path) {
                completion?(.success(outputFileURL))
            } else {
                completion?(.failure(.failed(error.localizedDescription)))
            }
        } else {
            completion?(.success(outputFileURL))
        }
    }
}
