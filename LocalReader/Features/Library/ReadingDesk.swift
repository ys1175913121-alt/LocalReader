import SwiftUI
import UIKit

struct ResumeDock: View {
    let book: ShelfItem
    let loader: any ShelfCoverLoading
    let resume: () -> Void
    let showDesk: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: resume) {
                HStack(spacing: 12) {
                    ShelfCoverView(item: book, loader: loader).frame(width: 38, height: 54)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(book.displayName).font(.headline).lineLimit(1).truncationMode(.middle)
                        Text(book.pageSummary ?? "").font(.caption.monospacedDigit()).opacity(0.74)
                            .lineLimit(1).minimumScaleFactor(0.75)
                    }
                    Spacer(minLength: 0)
                    Text("续读").font(.subheadline.bold()).foregroundStyle(WelcomePaper.onInk)
                        .padding(.horizontal, 14).frame(minHeight: 38)
                        .background(WelcomePaper.ink, in: Capsule())
                }.contentShape(Rectangle())
            }
            .accessibilityIdentifier("continue-reading")
            .accessibilityLabel(L10n.text("继续阅读，%@，%@", book.displayName, book.pageSummary ?? ""))
            Divider().frame(height: 32)
            Button(action: showDesk) {
                VStack(spacing: 3) {
                    Image(systemName: "rectangle.stack").font(.title3)
                    Text("书桌").font(.caption.weight(.medium))
                }.frame(minWidth: 44, minHeight: 48)
            }
            .accessibilityIdentifier("open-desk")
        }
        .buttonStyle(.plain)
        .padding(10)
        .foregroundStyle(WelcomePaper.ink)
        .background(WelcomePaper.surface, in: RoundedRectangle(cornerRadius: 19))
        .overlay(RoundedRectangle(cornerRadius: 19).strokeBorder(WelcomePaper.ink.opacity(0.12)))
        .shadow(color: Color(hex: "#604926").opacity(0.16), radius: 12, y: 5)
        .frame(maxWidth: 600)
        .padding(.horizontal, 16).padding(.vertical, 6)
    }
}

private struct PageRibbon: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: .zero)
            path.addLine(to: CGPoint(x: rect.maxX, y: 0))
            path.addLine(to: CGPoint(x: rect.maxX * 0.86, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: 0, y: rect.maxY))
            path.closeSubpath()
        }
    }
}

// Catalyst doesn't reliably route unmodified arrows to SwiftUI button shortcuts.
private struct DeskArrowKeys: UIViewControllerRepresentable {
    let turn: (Int) -> Void

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.turn = turn
    }

    static func dismantleUIViewController(_ controller: Controller, coordinator: ()) {
        controller.turn = nil
        controller.resignFirstResponder()
    }

    final class Controller: UIViewController {
        var turn: ((Int) -> Void)?
        override var canBecomeFirstResponder: Bool { turn != nil }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            becomeFirstResponder()
        }

        override var keyCommands: [UIKeyCommand]? {
            [UIKeyCommand.inputLeftArrow, UIKeyCommand.inputRightArrow].map { input in
                let key = UIKeyCommand(input: input, modifierFlags: [], action: #selector(handleArrow(_:)))
                key.wantsPriorityOverSystemBehavior = true
                key.allowsAutomaticMirroring = false
                return key
            }
        }

        @objc private func handleArrow(_ key: UIKeyCommand) {
            guard isFirstResponder, viewIfLoaded?.window?.isKeyWindow == true,
                  presentedViewController == nil else { return }
            turn?(key.input == UIKeyCommand.inputLeftArrow ? -1 : 1)
        }
    }
}

struct ReadingDesk<Actions: View>: View {
    let books: [ShelfItem]
    let total: Int
    let loader: any ShelfCoverLoading
    @Binding var selected: UUID?
    let keysEnabled: Bool
    let open: (ShelfItem) -> Void
    let edit: (ShelfItem) -> Void
    let folders: [ShelfFolder]
    let createCategory: (ShelfItem) -> Void
    let categorize: (ShelfItem, UUID?) -> Void
    let allFiles: () -> Void
    let recent: () -> Void
    @ViewBuilder let actions: () -> Actions

    @Environment(\.isPrivateLibrary) private var isPrivate
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @GestureState private var drag: CGFloat = 0
    private let ink = WelcomePaper.ink

    private var index: Int { books.firstIndex { $0.id == selected } ?? 0 }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let wide = size.width >= 740 && size.width > size.height * 1.1 && !typeSize.isAccessibilitySize
            let compact = size.width < 550
            let layout = wide ? AnyLayout(HStackLayout(spacing: min(90, size.width * 0.07)))
                              : AnyLayout(VStackLayout(spacing: compact ? 15 : 32))
            let width = wide ? min(510, size.width * 0.43, max(210, (size.height - 180) / 1.15))
                             : min(440, size.width * 0.91, max(165, (size.height - 355) / 1.15))
            VStack(spacing: 0) {
                HStack(spacing: compact ? 0 : 12) {
                    Text(isPrivate ? L10n.text("隐私书架") : L10n.text("书桌")).font(.system(size: compact ? 31 : 38, weight: .bold, design: .serif))
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Spacer()
                    actions()
                }
                .font(.title2)
                .padding(.top, compact ? 6 : 22)
                .frame(minHeight: 52)

                ScrollView {
                    if !books.isEmpty {
                        layout {
                            stack(width: width)
                            details(books[index], wide: wide, compact: compact)
                                .frame(maxWidth: wide ? min(size.width * 0.37, 402) : 410)
                        }
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity)
                        .containerRelativeFrame(.vertical) { length, _ in
                            max(length, width * 1.15 + (wide ? 28 : 205))
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.hidden)

                Divider().overlay(ink.opacity(0.26))
                HStack {
                    Button(action: allFiles) {
                        HStack(spacing: 9) {
                            Text("全部文件").font(.headline)
                            Text(L10n.text("%@ 本", String(total))).font(.subheadline).opacity(0.67)
                            Image(systemName: "chevron.down").font(.body.bold())
                        }.frame(minHeight: 56).contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("desk-all-files")
                    Spacer()
                    Button(action: recent) {
                        Label("最近阅读", systemImage: "clock").font(.subheadline.weight(.medium))
                            .frame(minHeight: 56)
                    }
                    .accessibilityIdentifier("desk-recent")
                }
                .lineLimit(1).minimumScaleFactor(0.75)
                .padding(.bottom, compact ? 2 : 20)
            }
            .padding(.horizontal, compact ? 22 : min(80, size.width * 0.06))
            .frame(maxWidth: 1400).frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .foregroundStyle(ink)
        .contentShape(Rectangle())
        .background {
            if keysEnabled && books.count > 1 {
                DeskArrowKeys { delta in turn(to: index + delta) }
                    .frame(width: 0, height: 0)
            }
        }
    }

    private func details(_ book: ShelfItem, wide: Bool, compact: Bool) -> some View {
        let info = [book.sample == nil ? nil : L10n.text("内置样书"), book.isComic ? L10n.text("漫画") : book.format.rawValue.uppercased(),
                    book.pageSummary, book.countSummary].compactMap { $0 }.joined(separator: "  ·  ")
        return VStack(alignment: wide ? .leading : .center, spacing: wide ? 20 : 10) {
            HStack(spacing: 7) {
                Text(book.displayName)
                    .font(.system(size: compact ? 30 : 48, weight: .bold, design: .serif))
                    .lineLimit(2).minimumScaleFactor(0.6)
                    .multilineTextAlignment(wide ? .leading : .center)
                Button { edit(book) } label: {
                    Image(systemName: "pencil").font(.title3).opacity(0.65).frame(width: 44, height: 44)
                }
                .accessibilityLabel("编辑书籍").accessibilityIdentifier("desk-edit")
            }
            Text(info).font(.subheadline.monospacedDigit()).opacity(0.75)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(wide ? .leading : .center)
            if wide, let excerpt = book.sample?.excerpt {
                Text(excerpt).font(.system(.body, design: .serif)).lineSpacing(7).opacity(0.84)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button { open(book) } label: {
                Label(book.readingProgress == nil ? L10n.text("开始阅读") : L10n.text("继续阅读"), systemImage: "book")
                    .font(.headline).frame(maxWidth: wide ? 245 : 255, minHeight: 54)
                    .foregroundStyle(WelcomePaper.onInk).background(ink, in: Capsule())
            }
            .padding(.top, wide ? 13 : 6)
            .accessibilityIdentifier("desk-read")
            if books.count > 1 {
                HStack(spacing: 15) {
                    Button { turn(to: index - 1) } label: {
                        Image(systemName: "chevron.left").frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("上一本").accessibilityIdentifier("desk-previous")
                    Text("\(index + 1)  /  \(books.count)").font(.body.monospacedDigit())
                        .accessibilityIdentifier("desk-position")
                    Button { turn(to: index + 1) } label: {
                        Image(systemName: "chevron.right").frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("下一本").accessibilityIdentifier("desk-next")
                }.font(.title3)
            }
        }
        .frame(maxWidth: .infinity, alignment: wide ? .leading : .center)
    }

    private func turn(to newIndex: Int) {
        guard books.count > 1 else { return }
        withAnimation(reduceMotion ? nil : .spring(duration: 0.4, bounce: 0.16)) {
            selected = books[(newIndex + books.count) % books.count].id
        }
    }

    private func stack(width w: CGFloat) -> some View {
        let entries = (0..<min(books.count, 3)).map { books[(index + $0) % books.count] }
        let scale = w / 350
        return ZStack {
            ForEach(Array(entries.enumerated()), id: \.element.id) { i, book in
                let tilt = [-5.0, 5, 10][i]
                let shift = i == 0 && !reduceMotion ? drag : 0
                Group {
                    ShelfCoverView(item: book, loader: loader)
                        .frame(width: 221 * scale, height: 332 * scale)
                        .overlay(alignment: .leading) {
                            LinearGradient(colors: [.black.opacity(0.28), .white.opacity(0.15), .black.opacity(0.12), .clear],
                                           startPoint: .leading, endPoint: .trailing)
                                .frame(width: 16 * scale).clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                        .padding(.bottom, 5 * scale)
                        .background(LinearGradient(colors: [.white, Color(hex: "#C8B997"), .white, Color(hex: "#AF9970")],
                                                   startPoint: .init(x: 0.5, y: 0.982), endPoint: .bottom),
                                    in: RoundedRectangle(cornerRadius: 6))
                        .shadow(color: .black.opacity(0.24), radius: 9, x: 2, y: 8)
                }
                .contentShape(Rectangle())
                .onTapGesture { open(book) }
                .contextMenu {
                    Button("编辑书籍", systemImage: "pencil") { edit(book) }
                    CategoryActions(item: book, folders: folders, create: { createCategory(book) },
                                    move: { categorize(book, $0) })
                }
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { open(book) }
                .accessibilityLabel(L10n.text("打开%@", book.displayName))
                .accessibilityIdentifier("desk-cover-\(i)")
                .rotationEffect(.degrees(tilt + Double(shift / 16)))
                .offset(x: ([CGFloat(-35), 0, 12][i] * scale) + shift,
                        y: [CGFloat(15), -3, -13][i] * scale)
                .zIndex(Double(3 - i))
            }
            ForEach(Array(entries.enumerated()), id: \.element.id) { i, book in
                if let progress = book.readingProgress {
                    Button { open(book) } label: {
                        Text(String(progress.pageIndex + 1))
                            .font(.system(size: 24 * scale, weight: .bold, design: .serif))
                            .foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.58)
                            .padding(.trailing, 6).padding(.horizontal, 5)
                            .frame(width: 64 * scale, height: 40 * scale)
                            .background(LinearGradient(colors: [Color(hex: "#861909"), Color(hex: "#D33318"), Color(hex: "#B62611")],
                                                       startPoint: .leading, endPoint: .trailing), in: PageRibbon())
                            .shadow(color: .black.opacity(0.16), radius: 2, y: 2)
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.text("%@，第 %@ 页", book.displayName, String(progress.pageIndex + 1)))
                    .accessibilityIdentifier("desk-ribbon-\(i)")
                    .rotationEffect(.degrees([-5.0, 5, 10][i]))
                    .offset(x: [CGFloat(99), 127, 140][i] * scale + (i == 0 && !reduceMotion ? drag : 0),
                            y: [CGFloat(105), 0, -105][i] * scale)
                    .zIndex(5)
                }
            }
        }
        .frame(width: w, height: w * 1.15)
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 14)
            .updating($drag) { value, offset, _ in
                if books.count > 1 && abs(value.translation.width) > abs(value.translation.height) {
                    offset = max(-w * 0.48, min(w * 0.48, value.translation.width))
                }
            }
            .onEnded { value in
                let dx = value.translation.width
                if abs(dx) > 32 && abs(dx) > abs(value.translation.height) {
                    turn(to: index + (dx < 0 ? 1 : -1))
                }
            })
        .sensoryFeedback(.selection, trigger: index)
    }

}
