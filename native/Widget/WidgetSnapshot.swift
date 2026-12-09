import Foundation
import WidgetKit

struct WidgetTask: Codable, Identifiable {
    let id: String
    let title: String
    let day: String
    let time: String
    let quadrant: Int
}

struct WidgetSnapshot: Codable {
    static let kind = "MatricaDayWidget"
    static let group = "group.ru.antonantonov.matrica.native"
    static var container: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    }

    let timeZone: String
    let through: String
    let tasks: [WidgetTask]

    static func day(_ date: Date, zone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    static func load() -> Self? {
        guard let file = container?.appendingPathComponent("widget-tasks.json"),
              let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    static func publish(_ snapshot: Self?) {
        guard let file = container?.appendingPathComponent("widget-tasks.json") else { return }
        if let snapshot, let data = try? JSONEncoder().encode(snapshot) {
            guard (try? Data(contentsOf: file)) != data else { return }
            #if os(iOS)
            guard (try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil else { return }
            #else
            guard (try? data.write(to: file, options: .atomic)) != nil else { return }
            #endif
        } else {
            try? FileManager.default.removeItem(at: file)
        }
        WidgetCenter.shared.reloadTimelines(ofKind: kind)
    }
}
