import AVFoundation
import ImageIO
import SwiftUI
import UIKit

enum MealRecognition {
    static func identify(image: Data, correction: String, model: String) async throws -> AIResponse {
        try await AIClient.complete(prompt: MealEstimate.prompt(correction: correction), image: image, model: model)
    }

    static func prepare(_ data: Data) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1920
                  ] as CFDictionary),
                  let jpeg = UIImage(cgImage: image).jpegData(compressionQuality: 0.84) else { throw MealRecognitionError.invalidImage }
            return jpeg
        }.value
    }


}

struct MealCamera: UIViewControllerRepresentable {
    var onImage: (UIImage?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(onImage) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let controller = UIImagePickerController()
        controller.sourceType = .camera
        controller.delegate = context.coordinator
        return controller
    }
    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        var onImage: (UIImage?) -> Void
        init(_ onImage: @escaping (UIImage?) -> Void) { self.onImage = onImage }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onImage(nil) }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onImage(info[.originalImage] as? UIImage)
        }
    }
}
