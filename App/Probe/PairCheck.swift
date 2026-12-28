import AlbumCore
import Photos
import SwiftUI

/// Sample across group sizes. Never writes a label or touches the photo library.
struct PairCheck: View {
    @ObservedObject var model: AnalysisModel
    @State private var pairs: [[AssetID]] = []
    @State private var answers: [Int: Int] = [:]

    var body: some View {
        List {
            Section {
                Text("같음 \(answers.values.filter { $0 == 1 }.count) · 다름 \(answers.values.filter { $0 == 2 }.count) · 모름 \(answers.values.filter { $0 == 3 }.count)")
                Text("대표와 묶음 끝 자료를 비교합니다. 15쌍 중 13쌍 이상이 같고 다른 쌍이 없으면 현재 기준을 유지해 보세요. 섞인 쌍이 있으면 더 엄격하게 바꾸세요.").font(.footnote)
            } footer: {
                Text("점검 결과는 이 화면에서만 사용합니다. 시기와 앨범 순서는 바꾸지 않습니다.")
            }
            ForEach(pairs.indices, id: \.self) { i in
                VStack {
                    HStack {
                        ForEach(pairs[i], id: \.self) { id in
                            if let asset = model.assets[id] { Thumbnail(asset: asset, side: 128) }
                        }
                    }
                    Picker("같은 촬영인가요?", selection: Binding(get: { answers[i] ?? 0 }, set: { answers[i] = $0 })) {
                        Text("미정").tag(0)
                        Text("같음").tag(1)
                        Text("다름").tag(2)
                        Text("모름").tag(3)
                    }.pickerStyle(.segmented)
                }
            }
        }
        .navigationTitle("묶음 품질 점검")
        .onAppear {
            guard pairs.isEmpty else { return }
            let groups = model.groups.map(\.group.items).filter { $0.count > 1 }
            let count = min(15, groups.count)
            for i in 0..<count {
                let group = groups[i * groups.count / count]
                pairs.append([group[0], group[group.count - 1]])
            }
        }
    }
}
