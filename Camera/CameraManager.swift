import Foundation
import AVFoundation
import CoreVideo

class CameraManager: NSObject {

    private let inferenceEngine: YoloInferenceEngine
    private let depthEngine: DepthInferenceEngine?
    private let onDetectionResult: ([TrackedObject]) -> Void

    private var captureSession: AVCaptureSession?
    private let sessionQueue = DispatchQueue(label: "camera.session")
    private let inferenceQueue = DispatchQueue(label: "camera.inference")
    private let depthQueue = DispatchQueue(label: "camera.depth")

    private var frameCount = 0
    private var depthFrameCount = 0
    private var latestDepthMap: [[Float]]?
    private var isDepthRunning = false
    var appMode: AppMode = .walking

    private var previewLayer: AVCaptureVideoPreviewLayer?

    var onSessionStarted: (() -> Void)?
    
    

    init(
        inferenceEngine: YoloInferenceEngine,
        depthEngine: DepthInferenceEngine?,
        onDetectionResult: @escaping ([TrackedObject]) -> Void
    ) {
        self.inferenceEngine = inferenceEngine
        self.depthEngine = depthEngine
        self.onDetectionResult = onDetectionResult
    }

    func start(previewLayer: AVCaptureVideoPreviewLayer) {
        self.previewLayer = previewLayer
        sessionQueue.async { [weak self] in
            self?.setupSession(previewLayer: previewLayer)
        }
    }

    private func setupSession(previewLayer: AVCaptureVideoPreviewLayer) {
        let session = AVCaptureSession()
        session.automaticallyConfiguresApplicationAudioSession = false
        session.sessionPreset = .hd1280x720

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device) else {
            print("[CAMERA] 카메라 초기화 실패")
            return
        }

        session.addInput(input)

        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: inferenceQueue)
        session.addOutput(output)

        captureSession = session
        session.startRunning()
        print("[CAMERA] 세션 시작")

        DispatchQueue.main.async {
            previewLayer.session = session
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            self?.captureSession?.stopRunning()
        }
    }
}

// MARK: - AVCaptureVideoDataOutputSampleBufferDelegate
extension CameraManager: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {

        if frameCount == 1 {
            onSessionStarted?()
        }

        frameCount += 1
        let inferenceInterval = appMode == .walking ? AppConfig.inferenceIntervalWalking : AppConfig.inferenceIntervalStationary
        guard frameCount % inferenceInterval == 0 else { return }

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        // YOLO 추론 → TrackedObject 반환
        let trackedObjects = inferenceEngine.detect(pixelBuffer: pixelBuffer)

        // Depth 비동기 실행 - 감지된 객체 있을 때만
        depthFrameCount += 1
        let depthInterval = appMode == .walking ? AppConfig.depthInterval : AppConfig.depthIntervalStationary
        if AppConfig.useDepth && !isDepthRunning && !trackedObjects.isEmpty && depthFrameCount % depthInterval == 0 {
            isDepthRunning = true
            let bufferCopy = pixelBuffer
            depthQueue.async { [weak self] in
                guard let self = self else { return }
                let depthMap = self.depthEngine?.infer(pixelBuffer: bufferCopy)
                self.latestDepthMap = depthMap
                self.isDepthRunning = false
            }
        }

        // depth를 TrackedObject에 직접 업데이트
        if let depthMap = latestDepthMap {
            for obj in trackedObjects {
                // 정적/step 객체는 depth 스킵
                if AppConfig.staticObjects.contains(obj.label) ||
                   AppConfig.stepObjects.contains(obj.label) { continue }
                
                let bbox = obj.getSmoothedBbox()
                let depth = depthEngine?.sampleDepth(
                    depthMap: depthMap,
                    x1: bbox.x,
                    y1: bbox.y,
                    x2: bbox.x + bbox.width,
                    y2: bbox.y + bbox.height
                )
                let updatedDetection = Detection(
                    label: obj.current.label,
                    confidence: obj.current.confidence,
                    bbox: obj.current.bbox,
                    originalBbox: obj.current.originalBbox,
                    timestamp: obj.current.timestamp,
                    trackId: obj.current.trackId,
                    depth: depth
                )
                obj.current = updatedDetection
            }
        }

        DispatchQueue.main.async {
            self.onDetectionResult(trackedObjects)
        }
    }
}
