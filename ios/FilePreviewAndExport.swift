import PDFKit
import SwiftUI
import UIKit

struct PDFKitView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = UIColor(red: 0x05 / 255, green: 0x07 / 255, blue: 0x0D / 255, alpha: 1)
        view.document = PDFDocument(url: url)
        return view
    }

    func updateUIView(_ uiView: PDFView, context: Context) {
        if uiView.document?.documentURL != url {
            uiView.document = PDFDocument(url: url)
        }
    }
}

struct DocumentExportPicker: UIViewControllerRepresentable {
    let fileURL: URL
    let onComplete: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onComplete: onComplete)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [fileURL], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onComplete: (Bool) -> Void
        init(onComplete: @escaping (Bool) -> Void) {
            self.onComplete = onComplete
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onComplete(!urls.isEmpty)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onComplete(false)
        }
    }
}

struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct FileDetailPreviewView: View {
    let record: ReceivedFileRecord
    @ObservedObject var vm: ClipShareViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var showExporter = false
    @State private var showShareSheet = false

    private var fileURL: URL {
        DocumentStorageService.shared.fileURL(for: record)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color(red: 0x05 / 255, green: 0x07 / 255, blue: 0x0D / 255).ignoresSafeArea()

                if record.kind == .pdf {
                    PDFKitView(url: fileURL)
                } else if record.kind == .image, let img = UIImage(contentsOfFile: fileURL.path) {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFit()
                        .padding()
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "doc.fill")
                            .font(.system(size: 48))
                            .foregroundStyle(Color(red: 0x0A / 255, green: 0x84 / 255, blue: 0xFF / 255))
                        Text(record.fileName)
                            .font(.headline)
                            .foregroundStyle(.white)
                        Text(ByteCountFormatter.string(fromByteCount: record.byteCount, countStyle: .file))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(record.fileName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if record.kind == .image && !record.savedToPhotos {
                        Button {
                            vm.retrySaveToPhotos(record)
                        } label: {
                            Image(systemName: "photo.badge.plus")
                        }
                        .accessibilityLabel("Save to Photos")
                    }

                    Button {
                        showExporter = true
                    } label: {
                        Image(systemName: "folder.badge.plus")
                    }
                    .accessibilityLabel("Save to Files")

                    Button {
                        showShareSheet = true
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Share")
                }
            }
            .sheet(isPresented: $showExporter) {
                DocumentExportPicker(fileURL: fileURL) { exported in
                    if exported {
                        vm.markExportedToFiles(record)
                    }
                }
            }
            .sheet(isPresented: $showShareSheet) {
                ActivityShareSheet(items: [fileURL])
            }
        }
        .preferredColorScheme(.dark)
    }
}
