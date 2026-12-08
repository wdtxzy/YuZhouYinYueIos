import SwiftUI

struct LxSourceManageView: View {
    @EnvironmentObject private var lxService: LxSourceService

    @State private var urlInput: String = ""
    @State private var pasteCodeInput: String = ""
    @State private var showPasteSheet: Bool = false
    @State private var isImporting: Bool = false
    @State private var statusText: String = ""

    var body: some View {
        ZStack {
            AmbientBackdropView()

            Form {
                Section("音源调度策略") {
                    Picker("播放优先级", selection: $lxService.sourcePriority) {
                        ForEach(SourcePriorityPolicy.allCases, id: \.self) { policy in
                            Text(policy.label).tag(policy)
                        }
                    }
                    .pickerStyle(.navigationLink)
                }

                Section("导入 LX 自定义音源脚本 (.js)") {
                    TextField("粘贴音源脚本直链 https://.../source.js", text: $urlInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    HStack(spacing: 10) {
                        Button {
                            Task { await importFromUrl() }
                        } label: {
                            HStack {
                                if isImporting { ProgressView().tint(.white) }
                                Text(isImporting ? "导入中..." : "链接导入")
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(LiquidGlassCapsuleButtonStyle(accent: true))
                        .disabled(isImporting)

                        Button("粘贴源码") {
                            showPasteSheet = true
                        }
                        .buttonStyle(LiquidGlassCapsuleButtonStyle(accent: false))
                    }
                    .listRowBackground(Color.clear)

                    if !statusText.isEmpty {
                        Text(statusText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("已安装音源 (\(lxService.scripts.count))") {
                    if lxService.scripts.isEmpty {
                        Text("暂未导入音源脚本。iOS 版内置原生 JavaScriptCore 引擎，支持标准 LX Music `.js` 音源脚本直接解析播放。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(lxService.scripts) { script in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(script.name).font(.headline)
                                    Text("v\(script.version) · \(script.author) · \(script.supportedSources.joined(separator: "/").uppercased())")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { script.enabled },
                                    set: { _ in lxService.toggleScript(id: script.id) }
                                ))
                                .labelsHidden()
                            }
                        }
                        .onDelete { offsets in
                            for idx in offsets {
                                lxService.removeScript(id: lxService.scripts[idx].id)
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
        }
        .navigationTitle("在线音源插件")
        .sheet(isPresented: $showPasteSheet) {
            NavigationStack {
                VStack(spacing: 12) {
                    TextEditor(text: $pasteCodeInput)
                        .font(.system(size: 12, design: .monospaced))
                        .padding(8)
                        .surfaceCard(radius: 14)
                    Button("保存并启用脚本") {
                        if !pasteCodeInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            let saved = lxService.saveScript(code: pasteCodeInput)
                            statusText = "已导入：\(saved.name)"
                            pasteCodeInput = ""
                            showPasteSheet = false
                        }
                    }
                    .buttonStyle(LiquidGlassCapsuleButtonStyle(accent: true))
                }
                .padding()
                .navigationTitle("粘贴 LX 脚本源码")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("取消") { showPasteSheet = false }
                    }
                }
            }
        }
    }

    private func importFromUrl() async {
        let clean = urlInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        isImporting = true
        defer { isImporting = false }
        do {
            let saved = try await lxService.importScriptFromUrl(clean)
            statusText = "成功导入：\(saved.name) (v\(saved.version))"
            urlInput = ""
        } catch {
            statusText = "导入失败：\(error.localizedDescription)"
        }
    }
}
