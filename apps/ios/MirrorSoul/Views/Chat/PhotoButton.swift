import PhotosUI
import SwiftUI
import UIKit

/// The "+" of the composer: take or choose one photo for the next message, or clear the chat. The system picker needs no access to the library.
struct PhotoButton: View {
    /// Nil while there is nothing to clear.
    var onClear: (() -> Void)?
    var onPick: (TalkPhoto?) -> Void

    @State private var choosing = false
    @State private var taking = false
    @State private var item: PhotosPickerItem?

    var body: some View {
        Menu {
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button { taking = true } label: { Label("Take photo", systemImage: "camera") }
            }
            Button { choosing = true } label: { Label("Choose photo", systemImage: "photo") }
            if let onClear {
                Divider()
                Button(role: .destructive, action: onClear) { Label("Clear chat…", systemImage: "eraser") }
            }
        } label: {
            Image(systemName: "plus")
                .font(.title3.weight(.medium))
                .frame(width: 40, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("More"))
        .accessibilityIdentifier("talk.photo")
        .photosPicker(isPresented: $choosing, selection: $item, matching: .images)
        .onChange(of: item) { _, picked in
            guard let picked else { return }
            item = nil
            Task {
                let data = try? await picked.loadTransferable(type: Data.self)
                onPick(await Task.detached { data.flatMap(TalkPhoto.init) }.value)
            }
        }
        .fullScreenCover(isPresented: $taking) {
            CameraView { image in
                taking = false
                guard let image else { return }
                Task { onPick(await Task.detached { image.jpegData(compressionQuality: 0.9).flatMap(TalkPhoto.init) }.value) }
            }
            .ignoresSafeArea()
        }
    }
}

/// The system camera. What it takes is handed over, not saved to the library.
private struct CameraView: UIViewControllerRepresentable {
    var onDone: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onDone: onDone) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onDone: (UIImage?) -> Void
        init(onDone: @escaping (UIImage?) -> Void) { self.onDone = onDone }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onDone(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onDone(nil) }
    }
}
