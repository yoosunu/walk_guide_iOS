import Foundation
import CoreML
import CoreVideo
import CoreImage

class ImagePreprocessor {

    private static let inputSize = AppConfig.inputSize

    static func process(pixelBuffer: CVPixelBuffer) throws -> MLFeatureProvider {
        let resized = resize(pixelBuffer: pixelBuffer, to: CGSize(width: inputSize, height: inputSize))
        let rotated = rotate90(pixelBuffer: resized)
        let imageValue = try MLFeatureValue(pixelBuffer: rotated)
        return try MLDictionaryFeatureProvider(dictionary: ["image": imageValue])
    }
    
    static func rotate90(pixelBuffer: CVPixelBuffer) -> CVPixelBuffer {
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
            .oriented(.right)
        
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

    static func resize(pixelBuffer: CVPixelBuffer, to size: CGSize) -> CVPixelBuffer {
        var output: CVPixelBuffer?
        CVPixelBufferCreate(
            kCFAllocatorDefault,
            Int(size.width),
            Int(size.height),
            kCVPixelFormatType_32BGRA,
            nil,
            &output
        )
        guard let output = output else { return pixelBuffer }
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let scaleX = size.width / CGFloat(CVPixelBufferGetWidth(pixelBuffer))
        let scaleY = size.height / CGFloat(CVPixelBufferGetHeight(pixelBuffer))
        let scaled = ciImage.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
        CIContext().render(scaled, to: output)
        return output
    }
}
