import AppKit
import AVFoundation
import Vision

/// QR payloads via Vision (handles the dense Google Authenticator export codes better than CIDetector).
enum QR {
    static func read(url: URL) -> [String] { read(VNImageRequestHandler(url: url)) }
    static func read(_ buffer: CVPixelBuffer) -> [String] { read(VNImageRequestHandler(cvPixelBuffer: buffer)) }

    private static func read(_ handler: VNImageRequestHandler) -> [String] {
        let req = VNDetectBarcodesRequest()
        req.symbologies = [.qr]
        try? handler.perform([req])
        return (req.results ?? []).compactMap(\.payloadStringValue)
    }
}

/// Camera window: shows the preview, adds every new otpauth QR it sees (Google Authenticator's export spans several
/// codes, so it stays open until closed). The session and its queue live only while the window is open.
final class QRScanner: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, NSWindowDelegate {
    private static var current: QRScanner?

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "cmdpocket.qr")
    private var window: NSWindow!
    private let status = NSTextField(wrappingLabelWithString: "")
    private var seen: Set<String> = []          // main thread
    private var lastScan: TimeInterval = 0      // `queue`
    private var added = 0

    static func show() {
        if let s = current { NSApp.activate(ignoringOtherApps: true); s.window.makeKeyAndOrderFront(nil); return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: open()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in DispatchQueue.main.async { if ok { open() } } }
        default:
            alert(L("CmdPocket chưa có quyền dùng camera", "CmdPocket can't use the camera"),
                  L("Bật CmdPocket trong Cài đặt hệ thống › Quyền riêng tư & Bảo mật › Camera, hoặc dùng “Thêm từ ảnh QR…”.",
                    "Turn on CmdPocket in System Settings › Privacy & Security › Camera, or use “Add from QR Image…”."))
            Permissions.open("x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")
        }
    }

    private static func open() {
        guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device) else {
            return alert(L("Không tìm thấy camera", "No camera found"), L("Dùng “Thêm từ ảnh QR…” thay thế.", "Use “Add from QR Image…” instead."))
        }
        let s = QRScanner()
        s.start(input)
        current = s
    }

    private func start(_ input: AVCaptureDeviceInput) {
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        session.sessionPreset = .high
        if session.canAddInput(input) { session.addInput(input) }
        if session.canAddOutput(output) { session.addOutput(output) }

        let preview = NSView()
        preview.wantsLayer = true
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        preview.layer = layer
        status.stringValue = L("Đưa mã QR vào trước camera. Google Authenticator: ⋮ › Chuyển tài khoản › Xuất tài khoản.",
                               "Hold the QR code up to the camera. Google Authenticator: ⋮ › Transfer accounts › Export accounts.")
        status.alignment = .center
        let stack = NSStackView(views: [preview, status])
        stack.orientation = .vertical
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 12, right: 0)
        stack.spacing = 10
        preview.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        status.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true

        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 470), styleMask: [.titled, .closable, .resizable],
                          backing: .buffered, defer: false)
        window.title = L("Quét mã QR 2FA", "Scan 2FA QR Code")
        window.isReleasedWhenClosed = false
        window.contentView = stack
        window.delegate = self
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        queue.async { self.session.startRunning() }
    }

    func windowWillClose(_ n: Notification) {
        queue.async { self.session.stopRunning() }
        Self.current = nil
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = CACurrentMediaTime()
        guard now - lastScan > 0.25, let buffer = CMSampleBufferGetImageBuffer(sample) else { return }   // ~4 scans/s
        lastScan = now
        let payloads = QR.read(buffer)
        guard !payloads.isEmpty else { return }
        DispatchQueue.main.async { [self] in
            let new = payloads.filter { seen.insert($0).inserted }
            guard !new.isEmpty else { return }
            ModuleRegistry.shared.otp.importPayloads(new) { [weak self] n in
                guard let self else { return }
                added += n
                status.stringValue = L("Đã thêm \(added) tài khoản. Còn mã QR khác thì đưa tiếp, xong thì đóng cửa sổ.",
                                       "Added \(added) account(s). Show the next QR code, or close this window when done.")
            }
        }
    }
}
