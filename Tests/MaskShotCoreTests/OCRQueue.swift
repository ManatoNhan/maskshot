import CoreGraphics
import Foundation
@testable import MaskShotCore

private let queue = DispatchQueue(label: "ocr-tests")

/// テスト用の OCR。並列に走るテストのスレッドをすべて待たせると Vision の内部処理が動けず止まるので、
/// 専用のキューで 1 枚ずつ読む
func readText(_ image: CGImage, pixelsPerPoint: CGFloat = 2) async throws -> [OCRLine] {
    try await withCheckedThrowingContinuation { c in
        queue.async { c.resume(with: Result { try TextRecognizer.recognize(image, pixelsPerPoint: pixelsPerPoint) }) }
    }
}
