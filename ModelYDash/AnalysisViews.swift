import SwiftUI
import UIKit

/// Something the owner may send to Gemini: shown in full first, sent only on their tap.
struct AnalysisDraft: Identifiable {
    let id = UUID()
    let title: String
    let text: String
    let save: (TripAnalysis) -> Void
}

/// Preview of the exact text, then send (or share it by hand).
struct AnalysisSheet: View {
    let draft: AnalysisDraft
    /// The car is moving: sending is off until it is parked.
    let driving: Bool
    @AppStorage(Gemini.Model.storageKey) private var model = Gemini.Model.lite
    @Environment(\.presentationMode) private var presentation
    @State private var hasKey = GeminiKey.load() != nil
    @State private var job: Task<Void, Never>?
    @State private var error: String?
    @State private var sharing = false

    var body: some View {
        NavigationView {
            ZStack {
                Theme.background.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("以下就是會送給 Google Gemini 的全部資料，加上一段固定的分析說明。不含 VIN、目的地、位置、總里程與確切日期時間。")
                            .font(.footnote).foregroundColor(Theme.secondary)
                        Text(draft.text)
                            .font(.footnote).foregroundColor(Theme.text)
                            .textSelection(.enabled)
                            .card()
                        if hasKey {
                            Picker("模型", selection: $model) {
                                ForEach(Gemini.Model.allCases, id: \.self) { Text($0.label).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .disabled(job != nil)
                            Text("使用 \(model.rawValue)，費用由你的 Gemini 帳號支付。免費層的內容可能被 Google 用來改善產品或由人工審閱。")
                                .font(.footnote).foregroundColor(Theme.secondary)
                            // Above the button, so it is in view after a failed send.
                            if let error { Text(error).font(.footnote).foregroundColor(Theme.alert) }
                            Button(action: send) {
                                if job == nil { Text("送出分析") } else {
                                    HStack(spacing: 8) { ProgressView().tint(.white); Text("分析中…") }
                                }
                            }
                            .buttonStyle(PillButtonStyle(prominent: true))
                            .disabled(job != nil || driving)
                        } else {
                            Text("還沒有 Gemini 金鑰。到「設定 › Gemini 分析」輸入後即可直接分析；也可以先用下面的按鈕，把內容貼到其他 App。")
                                .font(.footnote).foregroundColor(Theme.warning)
                        }
                        if driving {
                            Text("行駛中不能送出，請停在 P 檔再分析。").font(.footnote).foregroundColor(Theme.warning)
                        }
                        Button("複製或分享內容") { sharing = true }
                            .buttonStyle(PillButtonStyle(prominent: false))
                    }
                    .padding(16)
                }
            }
            .navigationTitle(draft.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { presentation.wrappedValue.dismiss() }.foregroundColor(Theme.accent)
                }
            }
        }
        .navigationViewStyle(.stack)
        .sheet(isPresented: $sharing) { ShareText(text: draft.text) }
        .onDisappear { job?.cancel() }
    }

    private func send() {
        guard let key = GeminiKey.load() else { hasKey = false; return }
        error = nil
        job = Task { @MainActor in
            do {
                let result = try await Gemini.analyse(draft.text, model: model, key: key)
                guard !Task.isCancelled else { return }
                draft.save(result)
                presentation.wrappedValue.dismiss()
            } catch is CancellationError {
            } catch {
                self.error = (error as? LocalizedError)?.errorDescription ?? "分析失敗，請再試一次。"
            }
            job = nil
        }
    }
}

private struct ShareText: UIViewControllerRepresentable {
    let text: String
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [text], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// The stored answer.
struct AnalysisResult: View {
    let analysis: TripAnalysis

    private var color: Color {
        switch analysis.status {
        case "省電", "良好": return Theme.regen
        case "偏耗電", "需留意": return Theme.warning
        default: return Theme.secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(analysis.headline).font(.system(.headline, design: .serif)).foregroundColor(Theme.text)
                Spacer(minLength: 0)
                Text(analysis.status).font(.caption.weight(.semibold)).foregroundColor(color)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(color.opacity(0.14), in: Capsule())
                    .fixedSize()
            }
            list("重點", analysis.findings)
            list("下次可以試", analysis.tips)
            if !analysis.caveat.isEmpty {
                Text(analysis.caveat).font(.footnote).foregroundColor(Theme.secondary)
            }
            Text(footer).font(.caption2).foregroundColor(Theme.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
    }

    private var footer: String {
        var text = "\(TripFormat.day.string(from: analysis.date)) · \(analysis.model)"
        if let i = analysis.inputTokens, let o = analysis.outputTokens { text += " · \(i + o) tokens" }
        return text + "\nAI 產生，可能有誤，以中控資訊為準。"
    }

    @ViewBuilder
    private func list(_ title: String, _ items: [String]) -> some View {
        if !items.isEmpty {
            Caption(title)
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle().fill(Theme.accent).frame(width: 5, height: 5).offset(y: -3)
                    Text(item).font(.subheadline).foregroundColor(Theme.text)
                }
            }
        }
    }
}

/// Settings: the owner's own key. Shown only as its last four characters once stored.
struct GeminiSettings: View {
    @AppStorage(Gemini.Model.storageKey) private var model = Gemini.Model.lite
    @State private var stored = GeminiKey.load()
    @State private var draft = ""
    @State private var error: String?
    @State private var confirmDelete = false

    var body: some View {
        if let stored {
            HStack(spacing: 10) {
                Image(systemName: "lock.fill").font(.system(size: 13)).foregroundColor(Theme.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Gemini 金鑰").font(.caption2).foregroundColor(Theme.secondary)
                    Text("••••••••" + String(stored.suffix(4)))
                        .font(.system(.subheadline, design: .monospaced)).foregroundColor(Theme.text)
                }
                Spacer()
                Button("移除") { confirmDelete = true }
                    .font(.subheadline.weight(.semibold)).foregroundColor(Theme.alert)
            }
            .padding(.horizontal, 16)
            .frame(height: 56)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.hairline, lineWidth: 0.5))
            .confirmationDialog("移除這支手機上的 Gemini 金鑰？", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("移除", role: .destructive) { GeminiKey.delete(); self.stored = nil }
                Button("取消", role: .cancel) {}
            }
            Picker("模型", selection: $model) {
                ForEach(Gemini.Model.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
        } else {
            HStack(spacing: 10) {
                SecureField("貼上你的 Gemini API 金鑰", text: $draft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .foregroundColor(Theme.text)
                Button("儲存", action: save)
                    .font(.subheadline.weight(.semibold)).foregroundColor(Theme.accent)
                    .opacity(draft.isEmpty ? 0.4 : 1)
                    .disabled(draft.isEmpty)
            }
            .padding(.horizontal, 16)
            .frame(height: 50)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.hairline, lineWidth: 0.5))
            if let error { Text(error).font(.footnote).foregroundColor(Theme.warning) }
        }
        Text("在「行程」頁停車時使用：先預覽內容，按「送出分析」才會傳給 Google，不會自動送出。金鑰只存在這支手機的鑰匙圈。建議在 Google AI Studio 建立專用金鑰、只允許 Gemini API 並設定花費上限；付費層的內容不會被用來改善 Google 產品，免費層則會。")
            .font(.footnote).foregroundColor(Theme.secondary)
    }

    private func save() {
        guard let key = GeminiKey.cleaned(draft) else {
            error = "這不像 API 金鑰，請重新複製貼上。未儲存。"
            return
        }
        guard GeminiKey.save(key) else {
            error = "無法寫入鑰匙圈，未儲存。"
            return
        }
        stored = key
        draft = ""
        error = nil
    }
}
