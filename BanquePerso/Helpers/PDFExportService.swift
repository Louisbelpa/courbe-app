import Foundation
import SwiftData
import UIKit

/// Point 10 — Export PDF relevé mensuel.
/// Génère un PDF propre avec le résumé du mois + liste des transactions.
@MainActor
enum PDFExportService {
    private static let currencyFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = "EUR"
        formatter.locale = Locale(identifier: "fr_FR")
        return formatter
    }()

    private static let fileDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()

    struct MonthlyReport {
        let periodStart: Date
        let periodEnd: Date
        let totalIncome: Double
        let totalExpenses: Double
        /// Revenus − dépenses sur la période (pas le solde bancaire).
        let netCashFlowFromOperations: Double
        let transactions: [Transaction]
        let expensesByCategory: [(name: String, icon: String, amount: Double)]
        let hasEnableBankingSession: Bool
        /// Dernier solde agrégé connu (UserDefaults, aligné sur le tableau de bord).
        let bankBalanceCached: Double
        let bankBalanceCachedAt: Date?
    }

    /// Génère les données du rapport pour une période (période salaire ou mois calendaire).
    static func buildReport(from start: Date, to end: Date, context: ModelContext, profileId: UUID) -> MonthlyReport {

        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())) ?? Date()
        // Même filtre que DashboardTotalsEngine : exclut PDNG/OTHR et les transactions futures
        let transactions = QueryOptimization.fetchTransactions(
            context: context, from: start, to: end, limit: 2000, sortDescending: true
        ).filter { !$0.isHidden && $0.date < tomorrow && !$0.isPendingBankBooking }

        let income = transactions.filter { $0.type == .income }.reduce(0) { $0 + $1.amount }
        let expenses = transactions.filter { $0.type == .expense }.reduce(0) { $0 + $1.amount }

        // Dépenses par catégorie
        var catTotals: [String: (icon: String, amount: Double)] = [:]
        for tx in transactions where tx.type == .expense {
            if !tx.splitItems.isEmpty {
                for split in tx.splitItems {
                    let name = split.category?.name ?? "Sans catégorie"
                    let icon = split.category?.icon ?? "questionmark.circle"
                    catTotals[name, default: (icon, 0)].amount += split.amount
                }
            } else {
                let name = tx.category?.name ?? "Sans catégorie"
                let icon = tx.category?.icon ?? "questionmark.circle"
                catTotals[name, default: (icon, 0)].amount += tx.amount
            }
        }
        let byCategory = catTotals.map { (name: $0.key, icon: $0.value.icon, amount: $0.value.amount) }
            .sorted { $0.amount > $1.amount }

        let net = income - expenses
        let hasEB = KeychainHelper.loadEBSessionId(profileId: profileId.uuidString) != nil
        let cacheKey = ProfileStore.defaultsKey("lastApiBalanceForNotifications", profileId: profileId)
        let cacheDateKey = ProfileStore.defaultsKey("lastApiBalanceForNotificationsDate", profileId: profileId)
        let bankCached = UserDefaults.standard.double(forKey: cacheKey)
        let bankDate = UserDefaults.standard.object(forKey: cacheDateKey) as? Date

        return MonthlyReport(
            periodStart: start,
            periodEnd: end,
            totalIncome: income,
            totalExpenses: expenses,
            netCashFlowFromOperations: net,
            transactions: transactions,
            expensesByCategory: byCategory,
            hasEnableBankingSession: hasEB,
            bankBalanceCached: bankCached,
            bankBalanceCachedAt: bankDate
        )
    }

    /// Génère un PDF à partir du rapport et retourne l'URL du fichier temporaire.
    static func generatePDF(from periodStart: Date, to periodEnd: Date, context: ModelContext, profileId: UUID) -> URL? {
        let report = buildReport(from: periodStart, to: periodEnd, context: context, profileId: profileId)

        let pageWidth: CGFloat = 595.28  // A4
        let pageHeight: CGFloat = 841.89
        let margin: CGFloat = 40
        let contentWidth = pageWidth - 2 * margin

        let pdfRenderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight))

        let data = pdfRenderer.pdfData { ctx in
            var yPos: CGFloat = 0

            func newPage() {
                ctx.beginPage()
                yPos = margin
            }

            func checkPageBreak(_ needed: CGFloat) {
                if yPos + needed > pageHeight - margin {
                    newPage()
                }
            }

            // MARK: - Page 1 : Résumé
            newPage()

            // Titre
            let titleFont = UIFont.systemFont(ofSize: 22, weight: .bold)
            let title = "Relevé – \(Date.periodLabel(start: report.periodStart, endExclusive: report.periodEnd))"
            drawText(title, at: CGPoint(x: margin, y: yPos), font: titleFont, color: .black, maxWidth: contentWidth)
            yPos += 34

            // Date d'export
            let subtitleFont = UIFont.systemFont(ofSize: 10, weight: .regular)
            drawText("Généré le \(Date().formatted(.dateTime.day().month().year().locale(Locale(identifier: "fr_FR"))))", at: CGPoint(x: margin, y: yPos), font: subtitleFont, color: .gray, maxWidth: contentWidth)
            yPos += 24

            // Ligne séparatrice
            drawLine(from: CGPoint(x: margin, y: yPos), to: CGPoint(x: pageWidth - margin, y: yPos), color: .lightGray)
            yPos += 16

            // Résumé financier
            let sectionFont = UIFont.systemFont(ofSize: 14, weight: .semibold)
            let bodyFont = UIFont.systemFont(ofSize: 12, weight: .regular)
            let boldBodyFont = UIFont.systemFont(ofSize: 12, weight: .semibold)

            drawText("Opérations sur la période", at: CGPoint(x: margin, y: yPos), font: sectionFont, color: .black, maxWidth: contentWidth)
            yPos += 22

            let net = report.netCashFlowFromOperations
            let summaryItems: [(String, String, UIColor)] = [
                ("Revenus", "+\(formatCurrency(report.totalIncome))", UIColor(red: 0.06, green: 0.72, blue: 0.51, alpha: 1)),
                ("Dépenses", "-\(formatCurrency(report.totalExpenses))", UIColor(red: 0.96, green: 0.25, blue: 0.37, alpha: 1)),
                ("Flux net (revenus − dépenses)", (net >= 0 ? "+" : "") + formatCurrency(net), net >= 0 ? .systemGreen : .systemRed)
            ]

            for (label, value, color) in summaryItems {
                drawText(label, at: CGPoint(x: margin, y: yPos), font: bodyFont, color: .darkGray, maxWidth: 280)
                drawText(value, at: CGPoint(x: pageWidth - margin - 150, y: yPos), font: boldBodyFont, color: color, maxWidth: 150, alignment: .right)
                yPos += 20
            }

            let noteFont = UIFont.systemFont(ofSize: 9, weight: .regular)
            drawText(
                "Le flux net est la différence entre revenus et dépenses sur la période ;",
                at: CGPoint(x: margin, y: yPos),
                font: noteFont,
                color: .gray,
                maxWidth: contentWidth
            )
            yPos += 12
            drawText(
                "il ne correspond pas au solde affiché sur votre compte bancaire.",
                at: CGPoint(x: margin, y: yPos),
                font: noteFont,
                color: .gray,
                maxWidth: contentWidth
            )
            yPos += 22

            drawLine(from: CGPoint(x: margin, y: yPos), to: CGPoint(x: pageWidth - margin, y: yPos), color: .lightGray)
            yPos += 16

            drawText("Solde bancaire (comptes courants liés)", at: CGPoint(x: margin, y: yPos), font: sectionFont, color: .black, maxWidth: contentWidth)
            yPos += 22

            if report.hasEnableBankingSession {
                let hasBankFigure = report.bankBalanceCachedAt != nil || report.bankBalanceCached != 0
                if hasBankFigure {
                    drawText(
                        (report.bankBalanceCached >= 0 ? "" : "−") + formatCurrency(report.bankBalanceCached),
                        at: CGPoint(x: margin, y: yPos),
                        font: boldBodyFont,
                        color: .black,
                        maxWidth: contentWidth
                    )
                    yPos += 20
                } else {
                    drawText("Non disponible — synchronisez depuis l’app pour enregistrer le solde.", at: CGPoint(x: margin, y: yPos), font: bodyFont, color: .darkGray, maxWidth: contentWidth)
                    yPos += 20
                }
                let updatedStr: String = {
                    guard let d = report.bankBalanceCachedAt else { return "Dernière mise à jour : —" }
                    return "Dernière mise à jour : " + d.formatted(.dateTime.day().month(.wide).year().hour().minute().locale(Locale(identifier: "fr_FR")))
                }()
                drawText(updatedStr, at: CGPoint(x: margin, y: yPos), font: noteFont, color: .gray, maxWidth: contentWidth)
                yPos += 22
            } else {
                drawText(
                    "Connectez Enable Banking dans l’app pour afficher le solde agrégé de vos comptes courants liés.",
                    at: CGPoint(x: margin, y: yPos),
                    font: bodyFont,
                    color: .darkGray,
                    maxWidth: contentWidth
                )
                yPos += 36
            }
            yPos += 8

            // Dépenses par catégorie
            if !report.expensesByCategory.isEmpty {
                drawLine(from: CGPoint(x: margin, y: yPos), to: CGPoint(x: pageWidth - margin, y: yPos), color: .lightGray)
                yPos += 16

                drawText("Dépenses par catégorie", at: CGPoint(x: margin, y: yPos), font: sectionFont, color: .black, maxWidth: contentWidth)
                yPos += 22

                for cat in report.expensesByCategory {
                    checkPageBreak(20)
                    let pct = report.totalExpenses > 0 ? (cat.amount / report.totalExpenses * 100) : 0
                    drawText(cat.name, at: CGPoint(x: margin + 10, y: yPos), font: bodyFont, color: .darkGray, maxWidth: 250)
                    drawText(String(format: "%.0f%%", pct), at: CGPoint(x: margin + 280, y: yPos), font: bodyFont, color: .gray, maxWidth: 50)
                    drawText(formatCurrency(cat.amount), at: CGPoint(x: pageWidth - margin - 100, y: yPos), font: boldBodyFont, color: .darkGray, maxWidth: 100, alignment: .right)
                    yPos += 18
                }
                yPos += 12
            }

            // MARK: - Transactions
            drawLine(from: CGPoint(x: margin, y: yPos), to: CGPoint(x: pageWidth - margin, y: yPos), color: .lightGray)
            yPos += 16

            drawText("Transactions (\(report.transactions.count))", at: CGPoint(x: margin, y: yPos), font: sectionFont, color: .black, maxWidth: contentWidth)
            yPos += 22

            // En-tête tableau
            let headerFont = UIFont.systemFont(ofSize: 10, weight: .semibold)
            let cellFont = UIFont.systemFont(ofSize: 10, weight: .regular)
            drawText("Date", at: CGPoint(x: margin, y: yPos), font: headerFont, color: .gray, maxWidth: 70)
            drawText("Description", at: CGPoint(x: margin + 75, y: yPos), font: headerFont, color: .gray, maxWidth: 250)
            drawText("Catégorie", at: CGPoint(x: margin + 330, y: yPos), font: headerFont, color: .gray, maxWidth: 100)
            drawText("Montant", at: CGPoint(x: pageWidth - margin - 80, y: yPos), font: headerFont, color: .gray, maxWidth: 80, alignment: .right)
            yPos += 16

            for tx in report.transactions {
                checkPageBreak(16)
                let dateStr = tx.date.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "fr_FR")))
                let desc = tx.displayTitle
                let cat = tx.category?.name ?? "—"
                let amountStr = tx.type == .expense ? "-\(formatCurrency(tx.amount))" : "+\(formatCurrency(tx.amount))"
                let amountColor: UIColor = tx.type == .expense
                    ? UIColor(red: 0.96, green: 0.25, blue: 0.37, alpha: 1)
                    : UIColor(red: 0.06, green: 0.72, blue: 0.51, alpha: 1)

                drawText(dateStr, at: CGPoint(x: margin, y: yPos), font: cellFont, color: .darkGray, maxWidth: 70)
                drawText(desc, at: CGPoint(x: margin + 75, y: yPos), font: cellFont, color: .black, maxWidth: 250)
                drawText(cat, at: CGPoint(x: margin + 330, y: yPos), font: cellFont, color: .gray, maxWidth: 100)
                drawText(amountStr, at: CGPoint(x: pageWidth - margin - 80, y: yPos), font: cellFont, color: amountColor, maxWidth: 80, alignment: .right)
                yPos += 15
            }
        }

        // Écrire dans un fichier temporaire
        let fileName = "Releve_\(fileDateFormatter.string(from: report.periodStart)).pdf"
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        do {
            try data.write(to: tempURL)
            AppLogger.data.info("PDF généré : \(fileName), \(report.transactions.count) transactions")
            return tempURL
        } catch {
            AppLogger.data.error("Erreur écriture PDF : \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - Drawing Helpers

    private static func drawText(_ text: String, at point: CGPoint, font: UIFont, color: UIColor, maxWidth: CGFloat, alignment: NSTextAlignment = .left) {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineBreakMode = .byTruncatingTail
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: style
        ]
        let rect = CGRect(x: point.x, y: point.y, width: maxWidth, height: font.lineHeight + 2)
        (text as NSString).draw(in: rect, withAttributes: attrs)
    }

    private static func drawLine(from start: CGPoint, to end: CGPoint, color: UIColor) {
        let path = UIBezierPath()
        path.move(to: start)
        path.addLine(to: end)
        color.setStroke()
        path.lineWidth = 0.5
        path.stroke()
    }

    private static func formatCurrency(_ value: Double) -> String {
        currencyFormatter.string(from: NSNumber(value: abs(value))) ?? "\(abs(value)) €"
    }
}
