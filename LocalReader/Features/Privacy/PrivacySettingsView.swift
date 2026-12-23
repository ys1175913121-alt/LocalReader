import SwiftUI

struct PrivacySettingsView: View {
    @Environment(PrivacyController.self) private var privacy
    @Environment(\.readerWindowID) private var window
    @Environment(\.scenePhase) private var phase
    @State private var password = ""
    @State private var confirmation = ""
    @State private var error: String?
    @State private var deleted = false
    @State private var showDelete = false
    @State private var submitting = false
    @FocusState private var focus: Field?
    private enum Field { case password, confirmation }

    var body: some View {
        Form {
            Section {
                VStack(spacing: 12) {
                    Image(systemName: "lock.rectangle.stack")
                        .font(.system(size: 38, weight: .light))
                        .foregroundStyle(.tint)
                    Text(privacy.configured ? L10n.text("解锁隐私书架") : L10n.text("设置隐私密码"))
                        .font(.title3.bold())
                    Text("单独保存书籍和阅读记录。退出或进入后台后会自动锁定。")
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 10)
            }.listRowBackground(Color.clear)

            Section {
                SecureField("密码", text: $password)
                    .focused($focus, equals: .password)
                    .submitLabel(privacy.configured ? .go : .next)
                    .onSubmit { if privacy.configured { enter() } else { focus = .confirmation } }
                    .accessibilityIdentifier("privacy-password")
                if !privacy.configured {
                    SecureField("确认密码", text: $confirmation)
                        .focused($focus, equals: .confirmation)
                        .submitLabel(.go).onSubmit { enter() }
                        .accessibilityIdentifier("privacy-confirm")
                }
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let seconds = max(0, Int(ceil(privacy.retryAfter.timeIntervalSince(context.date))))
                    VStack(spacing: 8) {
                        if seconds > 0 {
                            Text(L10n.text("尝试次数过多，请在 %@ 秒后重试。", String(seconds)))
                                .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                                .accessibilityIdentifier("privacy-countdown")
                        } else if let error {
                            Text(error).font(.footnote).foregroundStyle(.red)
                                .accessibilityIdentifier("privacy-error")
                        }
                        Button(action: enter) {
                            HStack {
                                Spacer()
                                if submitting { ProgressView() }
                                Text(privacy.configured ? L10n.text("进入隐私书架") : L10n.text("设置并进入"))
                                    .fontWeight(.semibold)
                                Spacer()
                            }.frame(minHeight: 34)
                        }
                        .disabled(seconds > 0 || privacy.busy || submitting || password.isEmpty || (!privacy.configured && confirmation.isEmpty))
                        .accessibilityIdentifier("privacy-enter")
                    }
                }
            } footer: {
                if !privacy.configured { Text("请设置至少 6 位的密码。") }
            }
            .textInputAutocapitalization(.never).autocorrectionDisabled()

            Section {
                Text("隐私模式仅隐藏 App 内的书架和记录，原文件仍可在原位置打开。")
                    .font(.footnote).foregroundStyle(.secondary)
                if privacy.configured {
                    Button("删除隐私空间", role: .destructive) {
                        clearFields()
                        showDelete = true
                    }
                    .disabled(privacy.busy || submitting)
                    .accessibilityIdentifier("privacy-delete")
                }
            } footer: {
                if privacy.configured { Text("忘记密码？可删除隐私空间后重新设置，原记录无法恢复。") }
            }
        }
        .navigationTitle(L10n.text("隐私空间"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(submitting)
        .interactiveDismissDisabled(submitting)
        .onDisappear { clearFields() }
        .onChange(of: phase) { _, value in
            if value == .background { clearFields(); showDelete = false }
        }
        .alert(L10n.text("确认永久删除？"), isPresented: $showDelete) {
            Button("取消", role: .cancel) {}
            Button("永久删除", role: .destructive) {
                do {
                    try privacy.delete()
                    deleted = true
                } catch { self.error = error.localizedDescription }
            }.accessibilityIdentifier("privacy-delete-confirm")
        } message: {
            Text("将删除隐私密码、隐私书架、封面、所有浏览记录和阅读进度。普通书架和原文件不受影响。此操作无法撤销。")
        }
        .alert(L10n.text("隐私空间已删除"), isPresented: $deleted) {
            Button("好") {}
        }
    }

    private func clearFields() {
        focus = nil
        password = ""
        confirmation = ""
        error = nil
    }

    private func enter() {
        guard !submitting, !privacy.busy, privacy.retryAfter <= .now else { return }
        let secret = password
        let repeated = privacy.configured ? nil : confirmation
        clearFields()
        submitting = true
        Task { @MainActor in
            defer { submitting = false }
            do {
                try await privacy.enter(window: window, password: secret, confirmation: repeated)
            } catch is CancellationError {
            } catch {
                self.error = privacy.retryAfter > .now ? nil
                    : (error as? PrivacyError ?? .unavailable).localizedDescription
            }
        }
    }
}
