import SwiftUI

struct SectionSpec: Identifiable {
    let id: String
    let title: String
    let systemImage: String
}

let sectionSpecs: [SectionSpec] = [
    SectionSpec(id: "health", title: "健康", systemImage: "heart.fill"),
    SectionSpec(id: "motion", title: "运动", systemImage: "figure.walk"),
    SectionSpec(id: "photos", title: "相册", systemImage: "photo.on.rectangle"),
    SectionSpec(id: "contacts", title: "通讯录", systemImage: "person.2.fill"),
    SectionSpec(id: "calendar", title: "日历与提醒", systemImage: "calendar"),
    SectionSpec(id: "device", title: "设备状态", systemImage: "iphone"),
    SectionSpec(id: "location", title: "位置", systemImage: "location.fill")
]

struct ContentView: View {
    @StateObject private var model = AppModel()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("时间范围", selection: $model.rangeDays) {
                        Text("近 7 天").tag(7)
                        Text("近 30 天").tag(30)
                        Text("近 90 天").tag(90)
                    }
                    .pickerStyle(.segmented)

                    Toggle("附带相册缩略图（base64）", isOn: $model.includeThumbnails)
                } footer: {
                    Text("数据只在本机生成 JSON，不会自动上传。")
                }

                Section("采集项") {
                    ForEach(sectionSpecs) { spec in
                        HStack(spacing: 12) {
                            Image(systemName: spec.systemImage)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(spec.title)
                                Text(model.statuses[spec.id] ?? "未采集")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer()
                            if model.pending == spec.id {
                                ProgressView()
                            }
                        }
                    }
                }

                Section {
                    Button {
                        Task { await model.collectAll() }
                    } label: {
                        HStack {
                            Spacer()
                            Text(model.isCollecting ? "采集中…" : "采集全部")
                            Spacer()
                        }
                    }
                    .disabled(model.isCollecting)

                    if let url = model.exportURL {
                        ShareLink(item: url) {
                            HStack {
                                Spacer()
                                Text("导出并分享 JSON")
                                Spacer()
                            }
                        }
                    }

                    if let summary = model.summaryLine {
                        Text(summary)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("导出后选择 WorkBuddy 或「存储到文件」，再发到对话里。")
                }
            }
            .navigationTitle("DataBridge")
        }
    }
}
