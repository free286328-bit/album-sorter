import AlbumCore
import Photos
import SwiftUI
import UniformTypeIdentifiers

struct AnalysisView: View {
    @ObservedObject private var model: AnalysisModel
    @State private var pendingOnly = false
    @State private var isImporting = false

    init(albumID: String, title: String) {
        model = .shared(albumID: albumID, title: title)
    }

    var body: some View {
        List {
            Section {
                if let progress = model.progress {
                    ProgressView(value: Double(progress.finished), total: Double(max(1, progress.total))) {
                        Text("\(progress.finished) / \(progress.total)").monospacedDigit()
                    }
                    Button("멈추기") { model.stop() }
                } else {
                    Button("분석 시작") { model.start() }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("분석은 읽기 전용입니다. 사진을 밖으로 보내지 않습니다. 원본을 iCloud에서 내려받을 수 있으니 Wi-Fi와 충전기를 연결하고 이 화면을 켜 두세요.")
                    if !model.message.isEmpty { Text(model.message).foregroundStyle(.primary) }
                }
            }
            if let report = model.report, report.analyzed > 0 {
                if model.computing { ProgressView("비슷한 장면 찾는 중") }
                NavigationLink {
                    OrderPreview(model: model)
                } label: {
                    Label("전체 순서 미리보기 · 복원", systemImage: "rectangle.stack")
                }
                .disabled(model.computing || model.progress != nil || model.order.isEmpty)
                results(report)
                groupSection
            }
        }
        .tint(.primary)
        .navigationTitle(model.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.open() }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { result in
            Task { await model.importReference(result) }
        }
    }

    private func results(_ report: AnalysisReport) -> some View {
        Section {
            LabeledContent("확정", value: "\(report.confidences[.confirmed] ?? 0)")
            LabeledContent("높은 확신", value: "\(report.confidences[.high] ?? 0)")
            LabeledContent("추정", value: "\(report.confidences[.estimated] ?? 0)")
            LabeledContent("보류", value: "\(report.confidences[.onHold] ?? 0)")
            if report.failed > 0 { LabeledContent("읽지 못함", value: "\(report.failed)") }
            LabeledContent("중복으로 보이는 묶음", value: "\(report.duplicateGroups)")
            ShareLink("결과 숫자 보내기", item: report.text)
        } header: {
            Text("촬영 시기")
        } footer: {
            Text("보내는 내용은 숫자와 파일 이름의 모양뿐입니다. 사진, 파일 이름, 화면의 글자는 들어가지 않습니다.")
        }
    }

    private var groupSection: some View {
        Section {
            Picker("묶는 기준", selection: $model.grouping) {
                ForEach(AnalysisModel.Grouping.allCases) { Text($0.title).tag($0) }
            }
            Button(model.reference.map { "활동 시기 자료 \($0.entries.count)개" } ?? "활동 시기 자료 불러오기") {
                isImporting = true
            }
            Toggle("확인할 자료만", isOn: $pendingOnly)
            ForEach(model.groups.filter { !pendingOnly || $0.datedCount < $0.group.items.count }) { row in
                NavigationLink {
                    GroupView(model: model, items: row.group.items)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 3) {
                            ForEach(row.group.items.prefix(4), id: \.self) { id in
                                if let asset = model.assets[id] { Thumbnail(asset: asset, side: 64) }
                            }
                        }
                        Text("\(row.group.items.count)개 중 \(row.datedCount)개 정렬 가능")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("비슷한 장면끼리")
        } footer: {
            Text("첫 사진이 대표입니다. 나머지는 비슷한 후보이며 확인 전에는 시기가 전달되지 않습니다.")
        }
    }
}

/// 묶음 하나를 보고 시기를 정한다.
struct GroupView: View {
    @ObservedObject var model: AnalysisModel
    let items: [AssetID]
    @State private var excluded: Set<AssetID>
    @State private var query = ""
    @State private var confirmErase = false
    @State private var saving = false

    init(model: AnalysisModel, items: [AssetID]) {
        self.model = model
        self.items = items
        _excluded = State(initialValue: Set(items.dropFirst()))
    }
    @State private var entryID: String?
    @State private var year: Int?
    @State private var month: Int?
    @State private var day: Int?
    @Environment(\.dismiss) private var dismiss

    private var chosen: [AssetID] { items.filter { !excluded.contains($0) } }

    /// 고른 자료 가운데 가장 먼저 올라온 날. 같은 때 찍은 묶음이라면 촬영은 이보다 늦을 수 없다.
    private var postedBy: Day? {
        chosen.flatMap { model.records[$0]?.evidence ?? [] }.filter { $0.kind == .posted }.compactMap(\.range.latest).min()
    }

    private var entry: ReferenceBook.Entry? {
        model.reference?.entries.first { $0.id == entryID }
    }

    private var range: DayRange? {
        entry?.range ?? year.flatMap { DayRange(year: $0, month: month, day: day) }
    }

    var body: some View {
        List {
            Section {
                if let reference = model.reference {
                    TextField("머리색 · 의상 · 장소 · 행사 검색", text: $query)
                    let matches = reference.entries.filter { option in
                        query.isEmpty || [option.name, option.hair, option.place, option.outfit].compactMap { $0 }.joined(separator: " ").localizedCaseInsensitiveContains(query)
                    }.sorted { a, b in
                        let fitsA = postedBy.map { a.range.earliest! <= $0 } ?? true
                        let fitsB = postedBy.map { b.range.earliest! <= $0 } ?? true
                        if fitsA != fitsB { return fitsA }
                        return a.start > b.start
                    }
                    Picker("활동 시기", selection: $entryID) {
                        Text("고르지 않음").tag(String?.none)
                        choices("머리 모양", matches.filter(\.isPeriod))
                        choices("공연과 행사", matches.filter { !$0.isPeriod })
                    }
                    .pickerStyle(.navigationLink)
                }
                if entryID == nil {
                    number("연도", $year, Array((2010...Calendar(identifier: .gregorian).component(.year, from: .now)).reversed()))
                    if year != nil { number("월", $month, Array(1...12)) }
                    if month != nil { number("일", $day, Array(1...31)) }
                }
                if let note = entry?.note { Text(note).font(.footnote).foregroundStyle(.secondary) }
                if let postedBy { LabeledContent("파일명 게시 상한 후보", value: "\(postedBy)") }
                LabeledContent("정할 시기", value: range?.label ?? "모름")
                if let bound = postedBy, let low = range?.earliest, low > bound {
                    Text("게시 시점과 충돌합니다. 해당 자료는 정렬에서 보류됩니다.").foregroundStyle(.orange)
                }
                if !model.message.isEmpty { Text(model.message).font(.caption) }
                Button("\(chosen.count)개에 적용") {
                    Task {
                        saving = true
                        if await model.save(range, note: entry?.name ?? "직접 입력", for: chosen) { dismiss() }
                        saving = false
                    }
                }
                .disabled(range == nil || chosen.isEmpty)
                Button("직접 정한 시기 지우기") {
                    confirmErase = true
                }
                .disabled(chosen.isEmpty)
                .confirmationDialog("선택한 자료의 직접 입력을 지울까요?", isPresented: $confirmErase) {
                    Button("입력 지우기", role: .destructive) {
                        Task { if await model.save(nil, note: "", for: chosen) { dismiss() } }
                    }
                }
                .disabled(chosen.isEmpty)
            } header: {
                Text("촬영 시기")
            } footer: {
                Text("아는 데까지만 고르세요. 앨범 순서는 바뀌지 않습니다.")
            }
            Section {
                if items.count > 1 {
                    Button("모두 확인하고 선택") { excluded.removeAll() }
                    Button("대표만 선택") { excluded = Set(items.dropFirst()) }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 3)], spacing: 3) {
                    ForEach(items, id: \.self) { id in cell(id) }
                }
                .listRowInsets(EdgeInsets())
            } footer: {
                Text("처음에는 대표 한 장만 선택됩니다. 같은 시기로 확인한 사진을 눌러 추가하세요.")
            }
        }
        .tint(.primary)
        .disabled(saving || model.computing || model.progress != nil)
        .navigationTitle("\(items.count)개")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: query) { entryID = nil }
        .onChange(of: year) { if year == nil { month = nil } }
        .onChange(of: month) { if month == nil { day = nil } }
    }

    private func choices(_ title: String, _ entries: [ReferenceBook.Entry]) -> some View {
        Section(title) {
            ForEach(entries) { entry in
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name)
                    if let hair = entry.hair { Text(hair).font(.footnote).foregroundStyle(.secondary) }
                    Text(entry.range.label).font(.footnote).foregroundStyle(.secondary)
                }
                .tag(Optional(entry.id))
            }
        }
    }

    private func number(_ title: String, _ value: Binding<Int?>, _ choices: [Int]) -> some View {
        Picker(title, selection: value) {
            Text("모름").tag(Int?.none)
            ForEach(choices, id: \.self) { Text(String($0)).tag(Optional($0)) }
        }
    }

    @ViewBuilder private func cell(_ id: AssetID) -> some View {
        if let asset = model.assets[id] {
            let isExcluded = excluded.contains(id)
            Button {
                if isExcluded { excluded.remove(id) } else { excluded.insert(id) }
            } label: {
                VStack(spacing: 2) {
                    Thumbnail(asset: asset, side: 104).opacity(isExcluded ? 0.25 : 1)
                    if let hint = model.records[id]?.postingHint { Text("게시 ≤ \(hint)").font(.caption2) }
                    Text(model.records[id]?.range?.label ?? "모름").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isExcluded ? "뺀 자료" : "고른 자료")
        }
    }
}

struct Thumbnail: View {
    let asset: PHAsset
    var side: CGFloat = 72
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color(.secondarySystemFill)
            if let image { Image(uiImage: image).resizable().scaledToFill() }
        }
        .frame(width: side, height: side)
        .clipped()
        .task(id: asset.localIdentifier) {
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = true
            let pixels = side * 3
            PHImageManager.default().requestImage(
                for: asset, targetSize: CGSize(width: pixels, height: pixels), contentMode: .aspectFill, options: options
            ) { result, _ in
                if let result { image = result }
            }
        }
    }
}
