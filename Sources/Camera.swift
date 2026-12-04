import AVFoundation
import Foundation

final class Camera: NSObject, AVCapturePhotoCaptureDelegate {
    private var session: AVCaptureSession?
    private var completion: ((Data?) -> Void)?
    private let queue = DispatchQueue(label: "lockwatch.camera")

    func capture(_ done: @escaping (Data?) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            start(done)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in ok ? self.start(done) : done(nil) }
        default:
            log("camera: permission denied (System Settings → Privacy & Security → Camera)")
            done(nil)
        }
    }

    private func start(_ done: @escaping (Data?) -> Void) {
        queue.async {
            guard self.session == nil,
                  let device = AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: device)
            else { log("camera: unavailable or busy"); done(nil); return }
            let s = AVCaptureSession()
            s.sessionPreset = .photo
            let out = AVCapturePhotoOutput()
            guard s.canAddInput(input), s.canAddOutput(out) else { done(nil); return }
            s.addInput(input)
            s.addOutput(out)
            self.session = s
            self.completion = done
            s.startRunning()
            // let auto-exposure settle so the photo isn't black
            self.queue.asyncAfter(deadline: .now() + 1.5) {
                out.capturePhoto(with: AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg]),
                                 delegate: self)
            }
            self.queue.asyncAfter(deadline: .now() + 12) { self.finish(nil) } // safety timeout
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error { log("camera: \(error.localizedDescription)") }
        queue.async { self.finish(photo.fileDataRepresentation()) }
    }

    private func finish(_ data: Data?) {
        guard let done = completion else { return }
        completion = nil
        session?.stopRunning()
        session = nil
        done(data)
    }

    /// Saves a photo to the photos folder and returns its URL.
    @discardableResult
    static func save(_ data: Data, name: String? = nil) -> URL {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let file = photoDir.appendingPathComponent(name ?? "\(f.string(from: Date())).jpg")
        try? FileManager.default.createDirectory(at: photoDir, withIntermediateDirectories: true)
        try? data.write(to: file)
        log("photo saved: \(file.path)")
        return file
    }
}
