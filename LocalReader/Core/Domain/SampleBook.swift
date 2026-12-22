import Foundation

enum SampleBook: String, CaseIterable, Sendable {
    case moon = "月球旅店"
    case mountains = "群山来信"
    case rain = "铁雨"
    case night = "夜航线"
    case shore = "海岸手记"
    case cat = "花与猫"

    var excerpt: String? {
        switch self {
        case .moon: "月球旅店只有一间朝地球开的房。每隔二十八天，总有一个人从很远的地方打来电话，预订这间房。"
        case .mountains: "信是星期四寄出的。收到时，邮票上的雪山已经露出青色的山脊。"
        case .rain: "雨点敲在修理厂的铁皮屋顶上，声音大得听不见人说话。"
        case .night: nil
        case .shore: "清早六点，旅馆的窗帘被海风吹成了一面帆。"
        case .cat: "花店的第一位员工是一只橘猫。它在招聘告示贴出去之前就来上班了。"
        }
    }

    var url: URL {
        get throws {
            guard let url = Bundle.main.url(forResource: rawValue, withExtension: self == .night ? "cbz" : "pdf")
            else { throw CocoaError(.fileNoSuchFile) }
            return url
        }
    }

    // The app bundle moves during updates. Resolve only these packaged resources by name.
    var bookmark: Data { Data("LocalReader.sample.v1/\(rawValue)".utf8) }

    private static let byBookmark = Dictionary(uniqueKeysWithValues: allCases.map { ($0.bookmark, $0) })

    static func matching(_ data: Data) -> Self? {
        guard data.count < 80 else { return nil }
        return byBookmark[data]
    }
}

extension ShelfItem {
    var sample: SampleBook? { SampleBook.matching(bookmarkData) }
}
