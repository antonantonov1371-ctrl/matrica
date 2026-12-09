import Foundation
import CoreLocation
import WeatherKit

struct WidgetRates: Codable {
    let date: String
    let prices: [String: Decimal]
    let fetchedAt: Date
    static let codes = ["USD", "EUR", "CNY"]

    static func load() async -> Self? {
        let cached: Self? = FeedCache.read("rates")
        if let cached, Date().timeIntervalSince(cached.fetchedAt) < 3600 { return cached }
        do {
            let url = URL(string: "https://www.cbr.ru/scripts/XML_daily.asp")!
            let data = try await FeedCache.download(url)
            let delegate = RateParser()
            let parser = XMLParser(data: data)
            parser.delegate = delegate
            guard parser.parse(), !delegate.date.isEmpty,
                  Self.codes.allSatisfy({ delegate.prices[$0] != nil }) else { return cached }
            let rates = Self(date: delegate.date, prices: delegate.prices, fetchedAt: Date())
            FeedCache.write(rates, name: "rates")
            return rates
        } catch { return cached }
    }
}

private final class RateParser: NSObject, XMLParserDelegate {
    var date = ""
    var prices = [String: Decimal]()
    private var code = ""
    private var nominal = ""
    private var value = ""
    private var text = ""

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        text = ""
        if elementName == "ValCurs" { date = attributes["Date"] ?? "" }
        if elementName == "Valute" { code = ""; nominal = ""; value = "" }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        let field = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "CharCode": code = field
        case "Nominal": nominal = field
        case "Value": value = field
        case "Valute":
            let locale = Locale(identifier: "en_US_POSIX")
            guard WidgetRates.codes.contains(code),
                  let units = Decimal(string: nominal, locale: locale), units > 0,
                  let rate = Decimal(string: value.replacingOccurrences(of: ",", with: "."), locale: locale) else { return }
            prices[code] = rate / units
        default: break
        }
    }
}

struct WidgetWeather: Codable {
    let city: String
    let symbol: String
    let low: Int
    let high: Int
    let legalURL: URL
    let lightMark: Data
    let darkMark: Data
    let fetchedAt: Date

    static func load(city: String) async -> Self? {
        let previous: Self? = FeedCache.read("weather")
        let cached = previous.flatMap { $0.city == city ? $0 : nil }
        if let cached, Calendar.current.isDateInToday(cached.fetchedAt),
           Date().timeIntervalSince(cached.fetchedAt) < 1800 { return cached }
        do {
            let locations = try await CLGeocoder().geocodeAddressString(city)
            guard let location = locations.first?.location else { return nil }
            let service = WeatherService.shared
            async let forecast = service.weather(for: location, including: .daily)
            async let attribution = service.attribution
            guard let day = try await forecast.forecast.first else { return nil }
            let credit = try await attribution
            async let light = FeedCache.download(credit.combinedMarkLightURL)
            async let dark = FeedCache.download(credit.combinedMarkDarkURL)
            let result = try await Self(
                city: city, symbol: day.symbolName,
                low: Int(day.lowTemperature.converted(to: .celsius).value.rounded()),
                high: Int(day.highTemperature.converted(to: .celsius).value.rounded()),
                legalURL: credit.legalPageURL, lightMark: light, darkMark: dark, fetchedAt: Date()
            )
            FeedCache.write(result, name: "weather")
            return result
        } catch {
            return cached.flatMap { Calendar.current.isDateInToday($0.fetchedAt) ? $0 : nil }
        }
    }
}

private enum FeedCache {
    static func read<T: Decodable>(_ name: String) -> T? {
        guard let url = WidgetSnapshot.container?.appendingPathComponent(name + ".json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
    static func write<T: Encodable>(_ value: T, name: String) {
        guard let url = WidgetSnapshot.container?.appendingPathComponent(name + ".json"),
              let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }
    static func download(_ url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 8))
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              !data.isEmpty, data.count < 1_000_000 else { throw URLError(.badServerResponse) }
        return data
    }
}
