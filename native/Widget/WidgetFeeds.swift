import Foundation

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
