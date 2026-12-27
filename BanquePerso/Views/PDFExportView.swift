import SwiftUI
import SwiftData

struct SalaryPeriodEntry: Identifiable {
    let id = UUID()
    let start: Date
    let end: Date
    let label: String
}

/// Vue pour sélectionner une période salaire et exporter le relevé PDF.
struct PDFExportView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(ProfileManager.self) private var profileManager

    @State private var selectedPeriod: SalaryPeriodEntry?
    @State private var isGenerating = false
    @State private var sharedFile: SharedFile?
    @State private var errorMessage: String?
    @State private var periodsWithData: [SalaryPeriodEntry] = []

    private var salaryDay: Int { profileManager.effectiveSalaryDay() }
    private var salaryPeriodDefaultsProfileId: UUID {
        profileManager.salaryPeriodSourceProfileId(for: profileManager.activeProfile)
    }

    /// Dates de début de période issues de la détection automatique (comme le dashboard).
    private func detectedPeriodStarts() -> [Date] {
        let ctx = profileManager.modelContextForSalaryPeriodDetection
        return SalaryDetection.monthPeriodStartDates(
            from: ctx,
            salaryDay: salaryDay,
            defaultsProfileId: salaryPeriodDefaultsProfileId
        )
    }

    private func buildPeriods() -> [SalaryPeriodEntry] {
        let detected = detectedPeriodStarts() // du plus récent au plus ancien
        if detected.isEmpty {
            // Fallback : construire à partir du salaryDay fixe
            var result: [SalaryPeriodEntry] = []
            var current = Date().startOfSalaryPeriod(salaryDay: salaryDay)
            for _ in 0..<24 {
                let end = current.endOfSalaryPeriod(salaryDay: salaryDay)
                let label = current.salaryPeriodLabel(salaryDay: salaryDay)
                result.append(SalaryPeriodEntry(start: current, end: end, label: label))
                current = current.previousSalaryPeriodStart(salaryDay: salaryDay)
            }
            return result
        }

        // Construire les périodes à partir des vrais dates de salaire détectées
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())) ?? Date()
        var result: [SalaryPeriodEntry] = []
        for (i, start) in detected.enumerated() {
            let end: Date
            if i == 0 {
                // Période courante : s'arrête à demain (pour inclure aujourd'hui, exclure le futur)
                end = tomorrow
            } else {
                // Période passée : se termine au début de la période suivante
                end = detected[i - 1]
            }
            let label: String
            if i == 0 {
                // Label de la période courante avec la vraie date de fin = aujourd'hui
                label = Date.periodLabel(start: start, endExclusive: tomorrow)
            } else {
                label = Date.periodLabel(start: start, endExclusive: end)
            }
            result.append(SalaryPeriodEntry(start: start, end: end, label: label))
        }
        return result
    }

    private func refreshPeriodsWithData() {
        let all = buildPeriods()
        periodsWithData = all.filter { period in
            let report = PDFExportService.buildReport(
                from: period.start,
                to: period.end,
                context: modelContext,
                profileId: profileManager.activeProfile.id
            )
            return !report.transactions.isEmpty
        }
    }

    var body: some View {
        List {
            Group {
                Section {
                    VStack(spacing: 12) {
                        Image(systemName: "doc.text.fill")
                            .font(.system(size: 36))
                            .foregroundStyle(AppDesign.accent)
                        Text("Générez un relevé PDF de vos transactions par période de salaire.")
                            .font(.subheadline)
                            .foregroundStyle(AppDesign.captionColor)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }

                Section("Sélectionnez une période") {
                    if periodsWithData.isEmpty {
                        Text("Aucune période avec des transactions.")
                            .font(.subheadline)
                            .foregroundStyle(AppDesign.captionColor)
                    } else {
                        ForEach(periodsWithData) { period in
                            Button {
                                selectedPeriod = period
                                generatePDF(period: period)
                            } label: {
                                HStack {
                                    Text(period.label)
                                        .font(.subheadline)
                                        .foregroundStyle(AppDesign.titleColor)
                                    Spacer()
                                    if isGenerating && selectedPeriod?.id == period.id {
                                        ProgressView()
                                    } else {
                                        Image(systemName: "arrow.down.doc.fill")
                                            .foregroundStyle(AppDesign.accent)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if let error = errorMessage {
                    Section {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(AppDesign.rose)
                    }
                }
            }.appRowBackground()
        }
        .appListStyle()
        .scrollContentBackground(.hidden)
        .background(AppDesign.background)
        .navigationTitle("Export PDF")
        .appPageHeader()
        .onAppear { refreshPeriodsWithData() }
        .sheet(item: $sharedFile) { file in
            ShareSheet(items: [file.url])
        }
    }

    private func generatePDF(period: SalaryPeriodEntry) {
        isGenerating = true
        errorMessage = nil

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            if let url = PDFExportService.generatePDF(
                from: period.start,
                to: period.end,
                context: modelContext,
                profileId: profileManager.activeProfile.id
            ) {
                sharedFile = SharedFile(url: url)
                HapticService.transactionSaved()
            } else {
                errorMessage = "Impossible de générer le PDF. Réessayez."
                HapticService.error()
            }
            isGenerating = false
        }
    }
}
