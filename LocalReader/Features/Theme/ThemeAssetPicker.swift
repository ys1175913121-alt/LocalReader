import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct ThemeAssetPicker: View {
    @Binding var isPresented: Bool
    let onPick: (URL) -> Void

    @State private var photoItem: PhotosPickerItem?
    @State private var showFileImporter = false

    var body: some View {
        Menu {
            PhotosPicker(selection: $photoItem, matching: .images) {
                Label("从照片选择", systemImage: "photo")
            }
            Button {
                showFileImporter = true
            } label: {
                Label("从文件选择", systemImage: "folder")
            }
        } label: {
            Label("添加背景图片", systemImage: "photo.badge.plus")
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.image],
            allowsMultipleSelection: false
        ) { result in
            guard case .success(let urls) = result,
                  let url = urls.first
            else { return }
            onPick(url)
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self)
                else { return }
                let url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("theme-photo-\(UUID().uuidString).jpg")
                do {
                    try data.write(to: url, options: .atomic)
                    onPick(url)
                } catch {
                    return
                }
            }
        }
    }
}
