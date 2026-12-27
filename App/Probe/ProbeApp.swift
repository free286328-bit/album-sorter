import AlbumCore
import Photos
import SwiftUI

@main
struct ProbeApp: App {
    var body: some Scene {
        WindowGroup { ProbeView() }
    }
}

struct ProbeView: View {
    @StateObject private var model = ProbeModel()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button("시작") { Task { await model.start() } }
                    Button("테스트 앨범 만들기") { Task { await model.createTestAlbum() } }
                } footer: {
                    Text(model.message)
                }
                if model.divergedSnapshot != nil {
                    Section {
                        Button("이전 순서로 복원") { Task { await model.restoreInterrupted() } }
                    }
                }
                if let album = model.selected { albumSection(album) }
                Section("앨범") {
                    ForEach(model.albums) { row in
                        Button(row.title) { Task { await model.select(row.id) } }
                    }
                }
            }
            .tint(.primary)
            .disabled(model.isWorking)
            .navigationTitle("앨범 순서 점검")
        }
    }

    private func albumSection(_ album: AlbumState) -> some View {
        Section {
            LabeledContent("자료 수", value: "\(album.order.count)")
            LabeledContent("순서 변경 허용", value: album.canRearrange ? "예" : "아니요")
            ScrollView(.horizontal) {
                LazyHStack(spacing: 4) {
                    ForEach(model.assets, id: \.localIdentifier) { Thumbnail(asset: $0) }
                }
            }
            .frame(height: 72)
            if model.canWrite {
                Button("순서 뒤집기") { Task { await model.reverse() } }
                Button("마지막 항목을 세 번째로") { Task { await model.moveLastToThird() } }
                Button("처음 순서로 복원") { Task { await model.restoreOldest() } }
            }
        } header: {
            Text(album.title)
        } footer: {
            if !TestAlbum.isWritable(album) {
                Text("이 앨범은 읽기만 합니다. 순서를 바꾸지 않습니다.")
            }
        }
    }
}

private struct Thumbnail: View {
    let asset: PHAsset
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color(.secondarySystemFill)
            if let image { Image(uiImage: image).resizable().scaledToFill() }
        }
        .frame(width: 72, height: 72)
        .clipped()
        .onAppear {
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = false
            PHImageManager.default().requestImage(
                for: asset, targetSize: CGSize(width: 216, height: 216), contentMode: .aspectFill, options: options
            ) { result, _ in
                if let result { image = result }
            }
        }
    }
}
