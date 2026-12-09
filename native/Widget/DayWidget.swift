import AppIntents
import SwiftUI
import WidgetKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct DayWidgetSettings: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "План дня"
    @Parameter(title: "Город для прогноза", default: "Москва") var city: String
}

struct ChangeWidgetQuadrant: AppIntent {
    static let title: LocalizedStringResource = "Перелистнуть квадрант"
    static let openAppWhenRun = false
    @Parameter(title: "Направление") var direction: Int

    init() {}
    init(_ direction: Int) { self.direction = direction }

    static var selection: Int {
        let value = UserDefaults(suiteName: WidgetSnapshot.group)?.integer(forKey: "widget.quadrant") ?? 0
        return (0...3).contains(value) ? value : 0
    }

    func perform() async throws -> some IntentResult {
        let next = (Self.selection + (direction < 0 ? 3 : 1)) % 4
        UserDefaults(suiteName: WidgetSnapshot.group)?.set(next, forKey: "widget.quadrant")
        return .result()
    }
}

struct DayWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
    let quadrant: Int
    var rates: WidgetRates? = nil
    var weather: WidgetWeather? = nil

    var zone: TimeZone { snapshot.flatMap { TimeZone(identifier: $0.timeZone) } ?? .current }
    var day: String { WidgetSnapshot.day(date, zone: zone) }

    var tasks: [WidgetTask] {
        (snapshot?.tasks ?? []).filter { $0.day == day }
    }

    var next: WidgetTask? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = "HH:mm"
        let time = formatter.string(from: date)
        return tasks.filter { !$0.time.isEmpty && $0.time >= time }.min { $0.time < $1.time }
    }
}

struct DayWidgetProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> DayWidgetEntry { preview() }

    func snapshot(for configuration: DayWidgetSettings, in context: Context) async -> DayWidgetEntry {
        if context.isPreview { return preview() }
        return DayWidgetEntry(date: .now, snapshot: WidgetSnapshot.load(), quadrant: ChangeWidgetQuadrant.selection)
    }

    func timeline(for configuration: DayWidgetSettings, in context: Context) async -> Timeline<DayWidgetEntry> {
        let now = Date()
        let snapshot = WidgetSnapshot.load()
        let quadrant = ChangeWidgetQuadrant.selection
        var entry = DayWidgetEntry(date: now, snapshot: snapshot, quadrant: quadrant)
        #if os(macOS)
        let city = configuration.city.trimmingCharacters(in: .whitespacesAndNewlines)
        async let rates = WidgetRates.load()
        async let weather = WidgetWeather.load(city: city.isEmpty ? "Москва" : String(city.prefix(120)))
        entry.rates = await rates
        entry.weather = await weather
        #endif

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = entry.zone
        let midnight = calendar.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0), matchingPolicy: .nextTime)
        let refresh = min(midnight ?? .distantFuture, now.addingTimeInterval(30 * 60))
        var entries = [entry]
        if let midnight, midnight == refresh {
            entries.append(DayWidgetEntry(date: midnight, snapshot: snapshot, quadrant: quadrant, rates: entry.rates))
        }
        return Timeline(entries: entries, policy: .after(refresh))
    }

    private func preview() -> DayWidgetEntry {
        let now = Date()
        let zone = TimeZone.current
        let day = WidgetSnapshot.day(now, zone: zone)
        let titles = ["Позвонить клиенту", "Подготовить предложение", "Передать документы", "Разобрать заметки"]
        let tasks = titles.enumerated().map { index, title in
            WidgetTask(id: String(index), title: title, day: day, time: index == 0 ? "14:00" : "", quadrant: index)
        }
        return DayWidgetEntry(date: now, snapshot: WidgetSnapshot(timeZone: zone.identifier, through: day, tasks: tasks), quadrant: 0)
    }
}

private struct DayWidgetView: View {
    @Environment(\.colorScheme) var colorScheme
    let entry: DayWidgetEntry
    private let names = ["Срочно и важно", "Важно, не срочно", "Срочно, не важно", "Не срочно, не важно"]
    private let colors: [Color] = [.pink, .green, .orange, .blue]
    private let columns = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if entry.snapshot == nil || entry.day > (entry.snapshot?.through ?? "") {
                Text(entry.snapshot == nil
                    ? "Откройте приложение и войдите, чтобы показать задачи."
                    : "Откройте приложение, чтобы обновить задачи.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            } else {
                #if os(macOS)
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(0..<4) { quadrant($0, limit: 3) }
                }
                if let item = entry.next {
                    Label("\(item.time) · \(item.title)", systemImage: "clock")
                        .font(.caption2).lineLimit(1).foregroundStyle(.secondary)
                }
                #else
                quadrant(entry.quadrant, limit: 4)
                #endif
                Spacer(minLength: 0)
            }
        }
        .environment(\.timeZone, entry.zone)
        .containerBackground(for: .widget) { Color.primary.opacity(0.04) }
        .privacySensitive()
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Text(entry.date, format: .dateTime.day()).font(.title2.bold())
                Text(entry.date, format: .dateTime.month(.wide)).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            #if os(macOS)
            rates
            Spacer(minLength: 0)
            weather
            #else
            Button(intent: ChangeWidgetQuadrant(-1)) {
                Image(systemName: "chevron.left").frame(width: 30, height: 30)
            }.buttonStyle(.borderless).accessibilityLabel("Предыдущий квадрант")
            Text("\(entry.quadrant + 1) / 4").font(.caption.monospacedDigit())
            Button(intent: ChangeWidgetQuadrant(1)) {
                Image(systemName: "chevron.right").frame(width: 30, height: 30)
            }.buttonStyle(.borderless).accessibilityLabel("Следующий квадрант")
            Spacer(minLength: 0)
            Image(systemName: "square.grid.2x2").foregroundStyle(.secondary).accessibilityHidden(true)
            #endif
        }
    }

    private var rates: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
                ForEach(WidgetRates.codes, id: \.self) { code in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(code).font(.caption2).foregroundStyle(.secondary)
                        Text(entry.rates?.prices[code].map { $0.formatted(.number.precision(.fractionLength(2))) } ?? "—")
                            .font(.caption.monospacedDigit())
                    }
                }
            }
            if let date = entry.rates?.date {
                Text("ЦБ РФ · \(date.prefix(5))").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .accessibilityLabel("Курсы ЦБ РФ в рублях")
    }

    @ViewBuilder private var weather: some View {
        if let weather = entry.weather, let mark = weatherMark(weather) {
            VStack(alignment: .trailing, spacing: 2) {
                Label("\(weather.low)°…\(weather.high)°", systemImage: weather.symbol).font(.caption)
                Text(weather.city).font(.caption2).lineLimit(1).foregroundStyle(.secondary)
                Link(destination: weather.legalURL) {
                    mark.resizable().scaledToFit().frame(width: 62, height: 12, alignment: .trailing)
                }.accessibilityLabel("Apple Weather, источники данных")
            }
        } else {
            VStack(alignment: .trailing, spacing: 2) {
                Image(systemName: "cloud")
                Text("Нет прогноза").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func weatherMark(_ weather: WidgetWeather) -> Image? {
        let data = colorScheme == .dark ? weather.lightMark : weather.darkMark
        #if os(macOS)
        return NSImage(data: data).map { Image(nsImage: $0) }
        #else
        return UIImage(data: data).map { Image(uiImage: $0) }
        #endif
    }

    private func quadrant(_ index: Int, limit: Int) -> some View {
        let tasks = entry.tasks.filter { $0.quadrant == index }
        return VStack(alignment: .leading, spacing: 3) {
            Text(names[index]).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(colors[index])
            if tasks.isEmpty {
                Text("Нет задач").font(.caption2).foregroundStyle(.secondary)
            }
            ForEach(tasks.prefix(limit)) { task in
                HStack(spacing: 4) {
                    Image(systemName: "circle").font(.system(size: 7)).foregroundStyle(colors[index])
                        .accessibilityHidden(true)
                    if !task.time.isEmpty { Text(task.time).monospacedDigit().foregroundStyle(.secondary) }
                    Text(task.title).lineLimit(1)
                }.font(.caption2)
            }
            if tasks.count > limit {
                Text("Ещё \(tasks.count - limit)").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(6)
        .background(colors[index].opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
    }
}

@main struct MatricaDayWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetSnapshot.kind, intent: DayWidgetSettings.self, provider: DayWidgetProvider()) {
            DayWidgetView(entry: $0)
        }
        .configurationDisplayName("План дня")
        .description("Задачи по четырём приоритетам.")
        #if os(macOS)
        .supportedFamilies([.systemLarge])
        #else
        .supportedFamilies([.systemMedium, .systemLarge])
        #endif
    }
}
