import SwiftUI

enum PaperAppearance: String, CaseIterable {
    case paper, system, night
    var scheme: ColorScheme? {
        switch self {
        case .paper: .light
        case .night: .dark
        case .system: nil
        }
    }
    var title: String {
        switch self {
        case .paper: L10n.text("纸色")
        case .system: L10n.text("跟随系统")
        case .night: L10n.text("夜间")
        }
    }
}

struct WelcomePaper: View {
    nonisolated static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { @Sendable traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }

    static let ink = adaptive(0x202B46, 0xF3E9D7)
    static let surface = adaptive(0xFFFCF5, 0x302E32)
    static let onInk = adaptive(0xFFFFFF, 0x262427)
    static let card = adaptive(0xFFFFFF, 0x353238)

    var body: some View {
        LinearGradient(colors: [Self.adaptive(0xF2EBDD, 0x211F23), Self.adaptive(0xFBF8F0, 0x19191D),
                                Self.adaptive(0xF7F3EA, 0x252327)],
                       startPoint: .bottomLeading, endPoint: .topTrailing)
    }
}

struct EmptyShelfView: View {
    let openFile: () -> Void
    let openFolder: () -> Void
    @Environment(\.isPrivateLibrary) private var isPrivate
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showHelp = false
    private let ink = WelcomePaper.ink

    var body: some View {
        GeometryReader { area in
            let wide = area.size.width >= 810 && area.size.width > area.size.height * 1.12 && !typeSize.isAccessibilitySize
            let compact = area.size.width < 550
            let layout = wide ? AnyLayout(HStackLayout(spacing: min(88, area.size.width * 0.065)))
                              : AnyLayout(VStackLayout(spacing: compact ? 22 : 44))
            ScrollView {
                layout {
                    WelcomeBooks()
                        .frame(width: artWidth(area.size, wide: wide, compact: compact))
                    actions(compact: compact, wide: wide)
                        .frame(maxWidth: wide ? min(406, area.size.width * 0.36) : 410)
                }
                .padding(.horizontal, compact ? 26 : 40)
                .padding(.top, 22)
                .padding(.bottom, wide ? 68 : 36)
                .frame(maxWidth: .infinity, minHeight: area.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .foregroundStyle(ink)
        .sheet(isPresented: $showHelp) {
            ImportHelp()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    private func artWidth(_ area: CGSize, wide: Bool, compact: Bool) -> CGFloat {
        if wide { return min(515, area.width * 0.43, max(282, area.height * 0.8)) }
        if compact { return min(area.width * 0.8, max(174, area.height * 0.44)) }
        return min(440, area.width * 0.7, max(230, area.height * 0.48))
    }

    private func actions(compact: Bool, wide: Bool) -> some View {
        VStack(alignment: wide ? .leading : .center, spacing: 0) {
            Text(isPrivate ? L10n.text("隐私书架") : L10n.text("翻开第一本书"))
                .font(.system(size: compact ? 33 : 48, weight: .bold, design: .serif))
                .tracking(compact ? 1 : 2)
                .lineLimit(1).minimumScaleFactor(0.65)
            Text(isPrivate ? L10n.text("在这里添加的书籍和阅读记录只在隐私空间显示。") : L10n.text("从本机或 iCloud 导入，自动保存阅读进度。"))
                .font(.body).foregroundStyle(ink.opacity(0.72))
                .multilineTextAlignment(wide ? .leading : .center)
                .padding(.top, 12)
                .padding(.bottom, compact ? 26 : 35)
            importButton(title: L10n.text("打开文件"), symbol: "doc.badge.plus",
                         detail: L10n.text("PDF、EPUB、漫画压缩包"), primary: true, action: openFile)
            importButton(title: L10n.text("导入文件夹（含子文件夹）"), symbol: "folder",
                         detail: L10n.text("只选父文件夹，按目录分册"), primary: false, action: openFolder)
                .padding(.top, 13)
            if !isPrivate {
                Button { showHelp = true } label: {
                    Label("如何把书传到这里？", systemImage: "questionmark.circle")
                        .font(.subheadline.weight(.medium)).foregroundStyle(ink.opacity(0.73))
                        .frame(minHeight: 44)
                }
                .padding(.top, compact ? 12 : 18)
                .accessibilityIdentifier("empty-help")
            }
        }
    }

    private func importButton(title: String, symbol: String, detail: String,
                              primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: symbol).font(.system(size: 25, weight: .regular)).frame(width: 32)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    Text(detail).font(.subheadline).opacity(0.78)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.subheadline.weight(.medium)).opacity(0.8)
            }
            .padding(.horizontal, 22).padding(.vertical, 15)
            .frame(maxWidth: .infinity, minHeight: 80)
            .foregroundStyle(primary ? WelcomePaper.onInk : ink)
            .background(primary ? ink : WelcomePaper.surface.opacity(0.72), in: RoundedRectangle(cornerRadius: 17))
            .overlay {
                RoundedRectangle(cornerRadius: 17).strokeBorder(ink.opacity(primary ? 0 : 0.2))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(primary ? "empty-open-file" : "empty-open-folder")
    }
}

private struct ImportHelp: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 25) {
                    help(L10n.text("从“文件”选择"), L10n.text("点“打开文件”，选择本机或 iCloud 云盘中的 PDF、电子书或漫画压缩包，再点“加入书架”。"), "doc")
                    help(L10n.text("从电脑传书"), L10n.text("用隔空投送将书存到“文件”，也可以用 Mac 访达的“文件”标签，把书拖到“本地阅读”。"), "laptopcomputer")
                    help(L10n.text("自动加入书架"), L10n.text("把书移到“文件”App 的本机目录下的“本地阅读”文件夹。回到书架会自动扫描，也可在加号菜单中手动扫描。"), "folder")
                }.padding(26)
            }
            .navigationTitle(L10n.text("导入图书")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
    }

    private func help(_ title: String, _ text: String, _ symbol: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: symbol).font(.title2).frame(width: 28)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                Text(text).font(.body).foregroundStyle(.secondary)
            }
        }
    }
}

// A local atlas of original cover illustrations. Nothing is added to the user's library.
struct WelcomeBooks: View {
    private let covers = [5, 0, 3]
    private static let art: UIImage? = {
        guard let url = Bundle.main.url(forResource: "ShelfArt", withExtension: "jpg") else { return nil }
        return UIImage(contentsOfFile: url.path)
    }()
    @State private var front = 0
    @GestureState private var offset: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Color.clear.aspectRatio(1.03, contentMode: .fit)
            .overlay {
                GeometryReader { proxy in
                    let w = proxy.size.width
                    let h = proxy.size.height
                    ForEach(covers, id: \.self) { id in
                        let position = ((covers.firstIndex(of: id) ?? 0) - front + covers.count) % covers.count
                        let slide = position == 0 && !reduceMotion ? offset : 0
                        Self.volume(id, width: w * 0.54)
                            .rotationEffect(.degrees([-9.0, 3, 14][position] + slide / 15))
                            .position(x: w * [0.396, 0.503, 0.612][position] + slide,
                                      y: h * [0.535, 0.49, 0.476][position])
                            .zIndex(Double(3 - position))
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { turn(1) }
            .simultaneousGesture(DragGesture(minimumDistance: 16)
                .updating($offset) { value, state, _ in
                    if abs(value.translation.width) > abs(value.translation.height) {
                        state = min(125, max(-125, value.translation.width))
                    }
                }
                .onEnded { value in
                    let dx = value.translation.width
                    if abs(dx) > 32, abs(dx) > abs(value.translation.height) { turn(dx < 0 ? 1 : -1) }
                })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("切换示例封面")
            .accessibilityValue(["月球旅店", "夜航线", "海岸手记"][front])
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { turn(1) }
            .accessibilityIdentifier("welcome-covers")
    }

    private func turn(_ step: Int) {
        withAnimation(reduceMotion ? nil : .spring(duration: 0.45, bounce: 0.12)) {
            front = (front + step + covers.count) % covers.count
        }
    }

    static func volume(_ id: Int, width w: CGFloat) -> some View {
        let h = w * 1.5
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: w * 0.026)
                .fill(Color(hex: "#6E5139")).offset(y: w * 0.037)
            RoundedRectangle(cornerRadius: w * 0.02)
                .fill(LinearGradient(colors: [Color(hex: "#9F8768"), Color(hex: "#FFFAED"), Color(hex: "#DAC5A6")],
                                     startPoint: .leading, endPoint: .trailing))
                .padding(.horizontal, 2).offset(y: w * 0.029)
            Rectangle().fill(.clear)
                .overlay {
                    if let art = Self.art {
                        Image(uiImage: art).resizable()
                            .frame(width: w * 3.03, height: h * 2.02)
                            .offset(x: CGFloat(1 - id % 3) * w * 1.01, y: id >= 3 ? -h * 0.505 : h * 0.505)
                    }
                }
                .overlay {
                    LinearGradient(stops: [
                        .init(color: .black.opacity(0.38), location: 0),
                        .init(color: .white.opacity(0.2), location: 0.018),
                        .init(color: .black.opacity(0.18), location: 0.04),
                        .init(color: .clear, location: 0.06)
                    ], startPoint: .leading, endPoint: .trailing)
                }
                .clipShape(RoundedRectangle(cornerRadius: w * 0.022))
                .overlay(RoundedRectangle(cornerRadius: w * 0.022).strokeBorder(.black.opacity(0.15)))
            if id == 5 {
                BookmarkTail()
                    .fill(LinearGradient(colors: [Color(hex: "#AE2819"), Color(hex: "#D84223")],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: w * 0.113, height: w * 0.18)
                    .offset(x: w * 0.73, y: h + w * 0.01)
                    .shadow(color: .black.opacity(0.19), radius: 2, y: 2)
            }
        }
        .frame(width: w, height: h)
        .shadow(color: Color(hex: "#382817").opacity(0.23), radius: 4, y: 6)
        .shadow(color: Color(hex: "#473321").opacity(0.19), radius: w * 0.065, x: w * 0.01, y: w * 0.075)
    }
}

private struct BookmarkTail: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: .zero)
            path.addLine(to: CGPoint(x: rect.width, y: 0))
            path.addLine(to: CGPoint(x: rect.width, y: rect.height))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.height * 0.78))
            path.addLine(to: CGPoint(x: 0, y: rect.height))
            path.closeSubpath()
        }
    }
}
