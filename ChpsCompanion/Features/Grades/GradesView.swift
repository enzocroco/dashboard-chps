import AppKit
import SwiftData
import SwiftUI

/// Section Notes (⌘8) : notes provisoires de THoR, relevées via eduVPN le temps strictement nécessaire.
struct GradesView: View {
    @Environment(GradesService.self) private var grades
    @Environment(AppRouter.self) private var router
    @Query(sort: \Course.code) private var courses: [Course]
    @State private var semesterName: String?

    private var semesters: [ThorSemester] { grades.snapshot?.semesters ?? [] }

    private var selected: ThorSemester? {
        if let semesterName, let match = semesters.first(where: { $0.name == semesterName }) { return match }
        return semesters.first { $0.semesterCode == router.semester } ?? semesters.first
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.xl) {
                header
                GradesStatusBanner()
                if let selected {
                    if semesters.count > 1 {
                        PillPicker(options: semesters.map(\.name), selection: Binding(
                            get: { selected.name }, set: { semesterName = $0 })) { name in
                            Text(name)
                        }
                    }
                    SemesterSummary(semester: selected)
                    VStack(spacing: DS.Space.md) {
                        ForEach(selected.units) { unit in
                            ThorUnitCard(unit: unit, course: courses.first { unit.matches($0) })
                        }
                    }
                } else if !grades.isBusy {
                    emptyState
                }
            }
            .padding(DS.Space.xxl)
            .frame(maxWidth: 1080, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .motion(DS.Motion.panel, value: grades.phase)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: DS.Space.md) {
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text("Notes")
                    .font(DS.Typography.pageTitle)
                    .foregroundStyle(DS.Palette.ink)
                Group {
                    if let snapshot = grades.snapshot {
                        Text("THoR · relevé \(DateText.relativeDay(snapshot.fetchedAt).lowercased()) à \(TimeText.time(snapshot.fetchedAt)) · notes provisoires, non officielles")
                    } else {
                        Text("THoR · thor.univ-reims.fr, accessible via eduVPN")
                    }
                }
                .font(DS.Typography.body)
                .monospacedDigit()
                .foregroundStyle(DS.Palette.inkSecondary)
            }
            Spacer()
            Button {
                grades.refresh()
            } label: {
                Label("Actualiser", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.tactile(.primary))
            .disabled(grades.isBusy)
            .keyboardShortcut("r", modifiers: .command)
            .help("Relever les notes (⌘R) : ouvre eduVPN seulement si THoR n'est pas joignable")
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Aucune note relevée", systemImage: "list.number")
        } description: {
            Text("THoR n'est joignable que par le VPN de l'URCA. « Actualiser » ouvre eduVPN : clique sur Connecter, l'app lit tes notes puis coupe le VPN aussitôt. Elles restent ensuite consultables hors VPN.")
        } actions: {
            Button("Relever mes notes") { grades.refresh() }
                .buttonStyle(.tactile(.accent))
        }
        .frame(maxWidth: .infinity, minHeight: 360)
    }
}

// MARK: - État du relevé

private struct GradesStatusBanner: View {
    @Environment(GradesService.self) private var grades

    var body: some View {
        switch grades.phase {
        case .idle:
            if let note = grades.vpnNote {
                banner(symbol: note.hasPrefix("Pense") ? "exclamationmark.shield" : "checkmark.shield",
                       tone: note.hasPrefix("Pense") ? DS.Palette.accent : DS.Palette.success, text: note)
            } else if !grades.lastNewGrades.isEmpty {
                banner(symbol: "sparkles", tone: DS.Palette.accent,
                       text: grades.lastNewGrades.count == 1 ? "1 nouvelle note depuis le dernier relevé."
                                                              : "\(grades.lastNewGrades.count) nouvelles notes depuis le dernier relevé.")
            }
        case .checking:
            progress("Recherche de THoR sur le réseau…")
        case .fetching:
            progress("Lecture des notes sur THoR…")
        case .waitingForVPN:
            HStack(alignment: .top, spacing: DS.Space.md) {
                Image(systemName: "network.badge.shield.half.filled")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(DS.Palette.accent)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    Text("Clique sur « Connecter » dans eduVPN")
                        .font(DS.Typography.cardTitle)
                        .foregroundStyle(DS.Palette.ink)
                    Text("eduVPN ne peut pas être démarré par une autre app. Dès que THoR répond, les notes sont lues et le VPN est coupé automatiquement.")
                        .font(DS.Typography.body)
                        .foregroundStyle(DS.Palette.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                ProgressView().controlSize(.small)
                Button("Rouvrir eduVPN") { EduVPN.openApp() }
                    .buttonStyle(.tactile(.secondary, size: .small))
                Button("Annuler") { grades.cancel() }
                    .buttonStyle(.tactile(.ghost, size: .small))
            }
            .padding(DS.Space.lg)
            .cardSurface(fill: DS.Palette.accentSoft.opacity(0.5), stroke: DS.Palette.accent.opacity(0.3))
        case .failed(let message):
            HStack(spacing: DS.Space.sm) {
                banner(symbol: "exclamationmark.triangle", tone: DS.Palette.accent, text: message)
                Button("Réessayer") { grades.refresh() }
                    .buttonStyle(.tactile(.secondary, size: .small))
            }
        }
    }

    private func progress(_ text: String) -> some View {
        HStack(spacing: DS.Space.sm) {
            ProgressView().controlSize(.small)
            Text(text)
                .font(DS.Typography.body)
                .foregroundStyle(DS.Palette.inkSecondary)
            Spacer()
        }
        .padding(.horizontal, DS.Space.md)
        .frame(height: 44)
        .cardSurface(radius: DS.Radius.field, fill: DS.Palette.surfaceSunken)
    }

    private func banner(symbol: String, tone: Color, text: String) -> some View {
        HStack(spacing: DS.Space.sm) {
            Image(systemName: symbol)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(tone)
                .frame(width: 18)
            Text(text)
                .font(DS.Typography.body)
                .foregroundStyle(DS.Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(.horizontal, DS.Space.md)
        .padding(.vertical, DS.Space.sm)
        .cardSurface(radius: DS.Radius.field, fill: DS.Palette.surfaceSunken)
    }
}

// MARK: - Synthèse du semestre

private struct SemesterSummary: View {
    let semester: ThorSemester

    var body: some View {
        let graded = semester.units.reduce(0) { $0 + $1.gradedCount }
        let exams = semester.units.reduce(0) { $0 + $1.exams.filter { $0.results.first != nil }.count }
        let ects = semester.units.compactMap(\.ects).reduce(0, +)
        HStack(spacing: DS.Space.md) {
            metric(title: "Moyenne du semestre",
                   value: graded > 0 ? semester.total?.grade.map(GradeText.format).map { "\($0) / 20" } ?? "—" : "—",
                   detail: semester.total.map { total in
                       total.isComplete ? "définitive" : "partielle · \(total.note ?? "notes manquantes")"
                   } ?? "")
            metric(title: "Points", value: semester.total.flatMap { total in
                total.points.map { "\(GradeText.format($0)) / \(Int(total.maxPoints ?? 0))" } } ?? "—", detail: "barème THoR")
            metric(title: "Épreuves notées", value: "\(graded) / \(exams)", detail: "session 1")
            metric(title: "Crédits", value: "\(ects) ECTS", detail: "\(semester.units.count) UE")
        }
    }

    private func metric(title: String, value: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            SectionLabel(text: title)
            Text(value)
                .font(DS.Typography.metricSmall)
                .foregroundStyle(DS.Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(detail)
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Palette.inkTertiary)
                .lineLimit(1)
        }
        .padding(DS.Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }
}

// MARK: - UE

private struct ThorUnitCard: View {
    @Environment(AppRouter.self) private var router
    let unit: ThorUnit
    let course: Course?
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.md) {
            HStack(alignment: .firstTextBaseline, spacing: DS.Space.sm) {
                if let course {
                    Circle().fill(course.tint.color).frame(width: 8, height: 8)
                }
                Text(course?.code ?? unit.code)
                    .font(DS.Typography.code)
                    .foregroundStyle(DS.Palette.inkSecondary)
                Text(unit.title)
                    .font(DS.Typography.cardTitle)
                    .foregroundStyle(DS.Palette.ink)
                    .lineLimit(1)
                if let ects = unit.ects {
                    Tag(text: "\(ects) ECTS")
                }
                Spacer()
                total
                if let course {
                    Button {
                        router.open(courseCode: course.code, semester: course.semester)
                    } label: {
                        Image(systemName: "arrow.up.right")
                    }
                    .buttonStyle(IconButtonStyle(diameter: 24))
                    .opacity(isHovered ? 1 : 0)
                    .help("Ouvrir la fiche \(course.code)")
                }
            }
            Grid(alignment: .leading, horizontalSpacing: DS.Space.lg, verticalSpacing: DS.Space.xs) {
                GridRow {
                    SectionLabel(text: "Épreuve")
                    ForEach(Array(unit.sessions.enumerated()), id: \.offset) { _, session in
                        SectionLabel(text: session)
                            .gridColumnAlignment(.trailing)
                    }
                }
                ForEach(unit.exams) { exam in
                    GridRow {
                        Text(exam.name)
                            .font(DS.Typography.body)
                            .foregroundStyle(DS.Palette.ink)
                        ForEach(Array(unit.sessions.indices), id: \.self) { index in
                            cell(exam.results[safe: index] ?? nil)
                        }
                    }
                }
            }
        }
        .padding(DS.Space.lg)
        .cardSurface(fill: isHovered ? DS.Palette.surfaceRaised : DS.Palette.surface)
        .onHover { isHovered = $0 }
        .motion(DS.Motion.micro, value: isHovered)
    }

    @ViewBuilder
    private var total: some View {
        if let first = unit.totals.first {
            HStack(alignment: .lastTextBaseline, spacing: DS.Space.xxs) {
                if unit.gradedCount > 0, let grade = first.grade {
                    Text(GradeText.format(grade))
                        .font(DS.Typography.metricSmall)
                        .monospacedDigit()
                        .foregroundStyle(grade < 10 ? DS.Palette.accent : DS.Palette.ink)
                    Text("/ 20")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.inkTertiary)
                    if !first.isComplete {
                        Tag(text: "partielle")
                    }
                } else {
                    Text("Pas encore de note")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.inkTertiary)
                }
            }
            .help(first.text + (first.note.map { " · \($0)" } ?? ""))
        }
    }

    @ViewBuilder
    private func cell(_ result: ThorResult?) -> some View {
        if let result {
            HStack(alignment: .firstTextBaseline, spacing: DS.Space.xs) {
                if let grade = result.grade {
                    Text(GradeText.format(grade))
                        .font(DS.Typography.bodyEmphasis)
                        .foregroundStyle(grade < 10 ? DS.Palette.accent : DS.Palette.ink)
                } else {
                    Text(result.text.isEmpty || result.text == "-" ? "—" : result.text)
                        .font(DS.Typography.body)
                        .foregroundStyle(DS.Palette.inkTertiary)
                }
                if let weight = result.weight {
                    Text("\(Int(weight)) %")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.inkTertiary)
                        .frame(minWidth: 36, alignment: .trailing)
                }
            }
            .monospacedDigit()
        } else {
            Text("")
        }
    }
}
