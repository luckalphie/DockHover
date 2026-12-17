import CoreGraphics
import CoreImage
import Vision

/// 台前调度侧栏代理只提供透视缩略图；识别窗口四边形后还原为正常矩形。
actor StageManagerPerspective {
    private let context = CIContext(options: [.cacheIntermediates: false])

    func rectify(_ image: CGImage, aspectRatio: CGFloat) -> CGImage? {
        let request = VNDetectRectanglesRequest()
        request.maximumObservations = 4
        request.minimumAspectRatio = 0.15
        request.maximumAspectRatio = 1.0
        request.quadratureTolerance = 45
        request.minimumSize = 0.35
        request.minimumConfidence = 0.2
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try? handler.perform([request])
        guard let observation = request.results?.max(by: {
            $0.boundingBox.width * $0.boundingBox.height <
                $1.boundingBox.width * $1.boundingBox.height
        }) else { return nil }

        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        guard let filter = CIFilter(name: "CIPerspectiveCorrection") else { return nil }
        filter.setValue(CIImage(cgImage: image), forKey: kCIInputImageKey)
        filter.setValue(observation.topLeft.vector(width: width, height: height), forKey: "inputTopLeft")
        filter.setValue(observation.topRight.vector(width: width, height: height), forKey: "inputTopRight")
        filter.setValue(observation.bottomLeft.vector(width: width, height: height), forKey: "inputBottomLeft")
        filter.setValue(observation.bottomRight.vector(width: width, height: height), forKey: "inputBottomRight")
        guard var output = filter.outputImage, output.extent.height > 0, aspectRatio > 0 else { return nil }
        let currentAspect = output.extent.width / output.extent.height
        if abs(currentAspect - aspectRatio) > 0.02 {
            output = output.transformed(by: CGAffineTransform(scaleX: aspectRatio / currentAspect, y: 1))
        }
        return context.createCGImage(output, from: output.extent.integral)
    }
}

private extension CGPoint {
    func vector(width: CGFloat, height: CGFloat) -> CIVector {
        CIVector(x: x * width, y: y * height)
    }
}
