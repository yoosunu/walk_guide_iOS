import Foundation
import CoreML
import CoreImage

class DepthInferenceEngine {

    private var model: MLModel?
    private var isModelLoaded = false
    var lastInferenceMs: Int64 = 0        // total
    var lastInferenceOnlyMs: Int64 = 0    // 모델 추론만
    
    private let inputSize = AppConfig.depthInputSize

    init() {
        loadModel()
    }

    private func loadModel() {
        guard let modelURL = Bundle.main.url(forResource: AppConfig.modelFileDepth, withExtension: "mlmodelc") else {
            print("[DEPTH] 모델 파일 없음: \(AppConfig.modelFileDepth)")
            return
        }
        do {
            let config = MLModelConfiguration()
//            config.computeUnits = .all
            config.computeUnits = .cpuAndGPU
//            config.computeUnits = .cpuOnly
            model = try MLModel(contentsOf: modelURL, configuration: config)
            isModelLoaded = true
            print("[DEPTH] 모델 로드 성공")
        } catch {
            print("[DEPTH] 모델 로드 실패: \(error)")
        }
    }

    func getCurrentHardwareName() -> String {
        guard let model = model else { return "N/A" }
        switch model.configuration.computeUnits {
        case .cpuOnly: return "CPU"
        case .cpuAndGPU: return "C/G"
        case .cpuAndNeuralEngine: return "C/NE"
        default: return "NE"
        }
    }

    func infer(pixelBuffer: CVPixelBuffer) -> [[Float]]? {
        guard let model = model else { return nil }

        let start = Date().timeIntervalSince1970

        do {
            let input = try preprocessFloat32(pixelBuffer: pixelBuffer)

            let inferenceStart = Date().timeIntervalSince1970
            let output = try model.prediction(from: input)
            let inferenceEnd = Date().timeIntervalSince1970

            let parseStart = Date().timeIntervalSince1970
            let result = parseOutput(output: output)
            let totalEnd = Date().timeIntervalSince1970

            lastInferenceOnlyMs = Int64((inferenceEnd - inferenceStart) * 1000)
            lastInferenceMs = Int64((totalEnd - start) * 1000)
//            print("[DEPTH] inference=\(lastInferenceOnlyMs)ms parse=\(Int((totalEnd-parseStart)*1000))ms preprocess=\(Int((inferenceStart-start)*1000))ms total=\(lastInferenceMs)ms")

            return result
        } catch {
            print("[DEPTH] 추론 실패: \(error)")
            return nil
        }
    }

    func sampleDepth(depthMap: [[Float]], x1: Float, y1: Float, x2: Float, y2: Float) -> Float {
        let cx = (x1 + x2) / 2
        let cy = (y1 + y2) / 2
        let hw = (x2 - x1) * 0.25  // 가로 25%씩
        let hh = (y2 - y1) * 0.25  // 세로 25%씩

        let startX = Int(((cx - hw) * Float(inputSize))).clamped(to: 0...(inputSize - 1))
        let endX   = Int(((cx + hw) * Float(inputSize))).clamped(to: 0...(inputSize - 1))
        let startY = Int(((cy - hh) * Float(inputSize))).clamped(to: 0...(inputSize - 1))
        let endY   = Int(((cy + hh) * Float(inputSize))).clamped(to: 0...(inputSize - 1))

        var values: [Float] = []
        for y in startY...endY {
            for x in startX...endX {
                values.append(depthMap[y][x])
            }
        }

        guard !values.isEmpty else { return 0 }
        values.sort()
        return values[values.count / 2]
    }

    private func preprocessFloat32(pixelBuffer: CVPixelBuffer) throws -> MLFeatureProvider {
        let size = CGSize(width: inputSize, height: inputSize)
        let resized = ImagePreprocessor.resize(pixelBuffer: pixelBuffer, to: size)
        let rotated = rotateForDepth(pixelBuffer: resized)

        CVPixelBufferLockBaseAddress(rotated, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(rotated, .readOnly) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(rotated) else {
            throw DepthError.invalidBuffer
        }

        let width = CVPixelBufferGetWidth(rotated)
        let height = CVPixelBufferGetHeight(rotated)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(rotated)
        let ptr = baseAddress.assumingMemoryBound(to: UInt8.self)

        // Float 배열로 한번에 변환
        let count = width * height
        var r = [Float](repeating: 0, count: count)
        var g = [Float](repeating: 0, count: count)
        var b = [Float](repeating: 0, count: count)

        for y in 0 ..< height {
            for x in 0 ..< width {
                let offset = y * bytesPerRow + x * 4
                let idx = y * width + x
                r[idx] = Float(ptr[offset + 2]) / 255.0
                g[idx] = Float(ptr[offset + 1]) / 255.0
                b[idx] = Float(ptr[offset])     / 255.0
            }
        }

        let array = try MLMultiArray(shape: [1, 3, inputSize as NSNumber, inputSize as NSNumber], dataType: .float32)
        let arrayPtr = array.dataPointer.assumingMemoryBound(to: Float.self)

        // 한번에 메모리 복사
        memcpy(arrayPtr, r, count * 4)
        memcpy(arrayPtr + count, g, count * 4)
        memcpy(arrayPtr + count * 2, b, count * 4)

        return try MLDictionaryFeatureProvider(dictionary: ["x": MLFeatureValue(multiArray: array)])
    }

    private func parseOutput(output: MLFeatureProvider) -> [[Float]]? {
        guard let multiArray = output.featureValue(for: "squeeze")?.multiArrayValue else {
            print("[DEPTH] 출력 없음")
            return nil
        }

        let ptr = multiArray.dataPointer.assumingMemoryBound(to: Float.self)
        var depthMap = [[Float]](repeating: [Float](repeating: 0, count: inputSize), count: inputSize)
        
        for y in 0 ..< inputSize {
            depthMap[y] = Array(UnsafeBufferPointer(start: ptr + y * inputSize, count: inputSize))
        }
        
        return depthMap
    }
    
    private func rotateForDepth(pixelBuffer: CVPixelBuffer) -> CVPixelBuffer {
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
            .oriented(.left)
        
        var output: CVPixelBuffer?
        CVPixelBufferCreate(
            kCFAllocatorDefault,
            CVPixelBufferGetHeight(pixelBuffer),
            CVPixelBufferGetWidth(pixelBuffer),
            kCVPixelFormatType_32BGRA,
            nil,
            &output
        )
        guard let output = output else { return pixelBuffer }
        CIContext().render(ciImage, to: output)
        return output
    }

    enum DepthError: Error {
        case invalidBuffer
    }
}

extension Int {
    func clamped(to range: ClosedRange<Int>) -> Int {
        return Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
