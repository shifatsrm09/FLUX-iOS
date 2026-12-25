import SwiftUI
import AVFoundation
import Vision
import VisionKit

struct PairingScanner: View {
    let finish: (String?) -> Void
    @State private var ready = false
    @State private var failure: String?
    @State private var invalid = false
    @State private var finished = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Scan QR Code").font(.system(size: 17, weight: .bold))
                Spacer()
                Button("Cancel") { close(nil) }
                    .foregroundStyle(Color(white: 0.8))
                    .frame(minHeight: 52)
            }
            .padding(.horizontal, 20)
            .background(Color(white: 18 / 255.0))
            ZStack {
                Color.black
                if let failure {
                    Text(failure).multilineTextAlignment(.center).padding(24)
                } else if ready {
                    PairingCamera { value in
                        if let code = DeviceSync.pairingCode(value) {
                            close(code)
                        } else {
                            invalid = true
                        }
                    } unavailable: {
                        failure = "Camera unavailable. Tap Cancel to enter the 10-digit code."
                    }
                } else {
                    ProgressView()
                }
            }
            if failure == nil {
                Text(invalid ? "That QR code isn’t a FLUX pairing code." : "Point the camera at the QR code on your other device.")
                    .font(.subheadline).foregroundStyle(Color(white: 0.8))
                    .multilineTextAlignment(.center).padding(20)
            }
        }
        .preferredColorScheme(.dark)
        .background(Color.black.ignoresSafeArea())
        .task {
            guard DataScannerViewController.isSupported else {
                failure = "Scanning isn’t supported on this device. Tap Cancel to enter the 10-digit code."
                return
            }
            guard await AVCaptureDevice.requestAccess(for: .video) else {
                failure = "Allow camera access in Settings or tap Cancel to enter the 10-digit code."
                return
            }
            guard !Task.isCancelled else { return }
            if DataScannerViewController.isAvailable { ready = true }
            else { failure = "Camera unavailable. Tap Cancel to enter the 10-digit code." }
        }
    }

    private func close(_ code: String?) {
        guard !finished else { return }
        finished = true
        finish(code)
    }
}

private struct PairingCamera: UIViewControllerRepresentable {
    let read: (String) -> Void
    let unavailable: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                qualityLevel: .accurate,
                                                isHighFrameRateTrackingEnabled: true,
                                                isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        Task { @MainActor [weak scanner] in
            guard let scanner, scanner.delegate != nil else { return }
            do { try scanner.startScanning() }
            catch { unavailable() }
        }
        return scanner
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.delegate = nil
        controller.stopScanning()
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let camera: PairingCamera
        init(_ camera: PairingCamera) { self.camera = camera }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            for case .barcode(let barcode) in items {
                if let value = barcode.payloadStringValue { camera.read(value) }
            }
        }

        func dataScanner(_ scanner: DataScannerViewController,
                         becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            camera.unavailable()
        }
    }
}
