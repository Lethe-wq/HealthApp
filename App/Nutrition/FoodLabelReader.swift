import Foundation
import Vision

enum FoodLabelReader {
    static func readLabel(_ image: Data) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["zh-Hans", "en-US"]
            request.usesLanguageCorrection = false
            try VNImageRequestHandler(data: image).perform([request])
            // Tables often produce independent Vision boxes for name, value and NRV%.
            let cells = (request.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }
            var rows: [[VNRecognizedTextObservation]] = []
            for cell in cells {
                if let row = rows.last, let first = row.first,
                   abs(first.boundingBox.midY - cell.boundingBox.midY) < max(first.boundingBox.height, cell.boundingBox.height) * 0.55 {
                    rows[rows.count - 1].append(cell)
                } else { rows.append([cell]) }
            }
            let lines = rows.map { row in
                row.sorted { $0.boundingBox.minX < $1.boundingBox.minX }.compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
            }
            let text = lines.joined(separator: "\n")
            guard !text.isEmpty else { throw MealRecognitionError.emptyLabel }
            return text
        }.value
    }
}
