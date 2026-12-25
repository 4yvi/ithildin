import Foundation
import IthildinKit
import PixelCore

/// All the flags by name, for the settings.
public struct CountryList: Sendable {
    public struct Country: Equatable, Sendable, Identifiable {
        /// Two letters in upper case.
        public var id: String
        public var name: String
        /// Names in both languages and the code, in lower case: any of them finds the country.
        var words: String
    }

    private let countries: [Country]

    private static let lists: [Lang: CountryList] = [.en: CountryList(.en), .ru: CountryList(.ru)]

    public static func inOrder(_ lang: Lang) -> CountryList { lists[lang] ?? CountryList(lang) }

    init(_ lang: Lang) {
        let en = Formatters(.en), ru = Formatters(.ru), locale = Locale(identifier: lang == .en ? "en_US" : "ru_RU")
        countries = Flags.codes.map { code in
            let names = (en: en.country(code), ru: ru.country(code))
            return Country(
                id: code, name: lang == .en ? names.en : names.ru, words: "\(names.ru) \(names.en) \(code)".lowercased()
            )
        }
        .sorted { $0.name.compare($1.name, locale: locale) == .orderedAscending }
    }

    public func find(_ text: String) -> [Country] {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return text.isEmpty ? countries : countries.filter { $0.words.contains(text) }
    }
}
