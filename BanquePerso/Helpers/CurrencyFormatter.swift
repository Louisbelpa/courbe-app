import Foundation
import SwiftUI

/// Créer un `NumberFormatter` est coûteux : partagés, sinon chaque ligne de liste en recrée un pendant le défilement.
private enum CurrencyFormatters {
    static let standard = make()
    static let signed: NumberFormatter = {
        let formatter = make()
        formatter.positivePrefix = "+"
        return formatter
    }()

    /// Grands chiffres : euros entiers, sans centimes.
    static let whole: NumberFormatter = {
        let formatter = make()
        formatter.maximumFractionDigits = 0
        return formatter
    }()

    private static func make() -> NumberFormatter {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.currencyCode = "EUR"
        return formatter
    }
}

extension Double {
    var currencyFormatted: String {
        CurrencyFormatters.standard.string(from: NSNumber(value: self)) ?? "\(self) €"
    }

    /// Euros entiers (« 1 284 € »), pour les grands chiffres.
    var wholeEuros: String {
        let value = rounded() + 0 // évite « -0 € »
        return CurrencyFormatters.whole.string(from: NSNumber(value: value)) ?? "\(Int(value)) €"
    }

    /// Format compact pour les axes de graphiques (ex: 5 k€, 1,2 k€).
    var compactChartCurrency: String {
        if self >= 1000 {
            let k = self / 1000
            if k.truncatingRemainder(dividingBy: 1) == 0 {
                return "\(Int(k)) k€"
            }
            return String(format: "%.1f k€", k)
        }
        if self == 0 { return "0" }
        return "\(Int(self)) €"
    }

    var signedCurrencyFormatted: String {
        CurrencyFormatters.signed.string(from: NSNumber(value: self)) ?? "\(self) €"
    }
}

extension Color {
    init?(hex: String) {
        var hexSanitized = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        hexSanitized = hexSanitized.replacingOccurrences(of: "#", with: "")

        var rgb: UInt64 = 0
        guard Scanner(string: hexSanitized).scanHexInt64(&rgb) else { return nil }

        let r = Double((rgb & 0xFF0000) >> 16) / 255.0
        let g = Double((rgb & 0x00FF00) >> 8) / 255.0
        let b = Double(rgb & 0x0000FF) / 255.0

        self.init(red: r, green: g, blue: b)
    }

    var hexString: String {
        let uiColor = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        uiColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}

extension Date {
    /// Ex : "il y a 5 minutes", "hier à 14:30", "le 28 févr."
    var relativeLabel: String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.unitsStyle = .full
        return formatter.localizedString(for: self, relativeTo: Date())
    }

    /// Ex : "14h32" (aujourd'hui) ou "27 fév. 14h32" (autre jour)
    var shortTimeLabel: String {
        let cal = Calendar.current
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        if cal.isDateInToday(self) {
            f.dateFormat = "HH'h'mm"
        } else {
            f.dateFormat = "d MMM HH'h'mm"
        }
        return f.string(from: self)
    }

    var monthYearString: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateFormat = "MMMM yyyy"
        return formatter.string(from: self).capitalized
    }

    /// Ex : "01/03/2026"
    var shortDateLabel: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateFormat = "dd/MM/yyyy"
        return formatter.string(from: self)
    }

    var startOfMonth: Date {
        Calendar.current.dateInterval(of: .month, for: self)!.start
    }

    var endOfMonth: Date {
        Calendar.current.dateInterval(of: .month, for: self)!.end
    }
}
