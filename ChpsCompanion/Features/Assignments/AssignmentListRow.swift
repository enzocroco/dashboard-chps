import AppKit
import SwiftData
import SwiftUI

/// Ligne de devoir : case « rendu », échéance, état de synchronisation, actions au survol.
struct AssignmentListRow: View {
    @Environment(AppRouter.self) private var router
    @Environment(CalendarSyncEngine.self) private var sync
    @Environment(\.modelContext) private var modelContext

    let assignment: Assignment
    var showsCourse = true

    @State private var isHovered = false
    @State private var isConfirmingDelete = false

    var body: some View {
        HStack(spacing: DS.Space.sm) {
            AnimatedCheckbox(isOn: assignment.isSubmitted,
                             tint: assignment.course?.tint.color ?? DS.Palette.ink) {
                withAnimation(DS.Motion.panel) { assignment.isSubmitted.toggle() }
            }
            .help(assignment.isSubmitted ? "Marquer comme non rendu" : "Marquer comme rendu")

            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(assignment.title)
                    .font(DS.Typography.bodyEmphasis)
                    .foregroundStyle(assignment.isSubmitted ? DS.Palette.inkTertiary : DS.Palette.ink)
                    .strikethrough(assignment.isSubmitted, color: DS.Palette.inkTertiary)
                    .lineLimit(1)
                HStack(spacing: DS.Space.xs) {
                    Tag(text: assignment.kind.rawValue,
                        tone: assignment.isUrgent && !assignment.isSubmitted ? .accent : .neutral)
                    if showsCourse, let course = assignment.course {
                        CourseCodeLabel(code: course.code, tint: course.tint)
                    }
                    if assignment.priority == .high && !assignment.isSubmitted {
                        Text("Priorité haute")
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Palette.accent)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if isHovered {
                HStack(spacing: DS.Space.xxs) {
                    if MoodleLinks.isAssignment(assignment.submitURL) && !assignment.isSubmitted {
                        Button {
                            router.submitToMoodle(link: assignment.submitURL, title: assignment.title)
                        } label: {
                            Image(systemName: "tray.and.arrow.up")
                        }
                        .buttonStyle(IconButtonStyle(diameter: 24))
                        .help("Déposer des fichiers sur Moodle…")
                    }
                    if let link = assignment.submitURL.flatMap(URL.init(string:)), link.scheme != nil {
                        Button {
                            NSWorkspace.shared.open(link)
                        } label: {
                            Image(systemName: "arrow.up.right.square")
                        }
                        .buttonStyle(IconButtonStyle(diameter: 24))
                        .help("Ouvrir le lien de rendu")
                    }
                    Button {
                        router.editAssignment(assignment)
                    } label: {
                        Image(systemName: "pencil")
                    }
                    .buttonStyle(IconButtonStyle(diameter: 24))
                    .help("Modifier")
                    Button {
                        isConfirmingDelete = true
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(IconButtonStyle(diameter: 24))
                    .help("Supprimer")
                }
                .transition(.opacity.combined(with: .move(edge: .trailing)))
            }

            SyncStateIcon(assignment: assignment)

            VStack(alignment: .trailing, spacing: DS.Space.xxs) {
                Text(DateText.dayMonthTime(assignment.dueDate))
                    .font(DS.Typography.body)
                    .monospacedDigit()
                    .foregroundStyle(DS.Palette.ink)
                Text(RelativeDue.text(for: assignment.dueDate))
                    .font(DS.Typography.caption)
                    .monospacedDigit()
                    .foregroundStyle(dueTone)
            }
            .frame(width: 136, alignment: .trailing)
        }
        .padding(.horizontal, DS.Space.sm)
        .frame(height: 52)
        .hoverRow(isHovered: $isHovered)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { router.editAssignment(assignment) }
        .contextMenu {
            Button("Modifier…") { router.editAssignment(assignment) }
            if MoodleLinks.isAssignment(assignment.submitURL) {
                Button("Déposer sur Moodle…") { router.submitToMoodle(link: assignment.submitURL, title: assignment.title) }
            }
            Button(assignment.isSubmitted ? "Marquer comme non rendu" : "Marquer comme rendu") {
                withAnimation(DS.Motion.panel) { assignment.isSubmitted.toggle() }
            }
            Divider()
            Button("Supprimer", role: .destructive) { isConfirmingDelete = true }
        }
        .confirmationDialog("Supprimer « \(assignment.title) » ?", isPresented: $isConfirmingDelete) {
            Button("Supprimer", role: .destructive) {
                sync.assignmentWillBeDeleted(assignment)
                withAnimation(DS.Motion.panel) { modelContext.delete(assignment) }
            }
        } message: {
            Text(assignment.googleEventID == nil
                 ? "Le devoir sera supprimé."
                 : "Le devoir et son événement Google Calendar seront supprimés.")
        }
    }

    private var dueTone: Color {
        if assignment.isSubmitted { return DS.Palette.inkTertiary }
        if assignment.dueDate < .now || assignment.isUrgent { return DS.Palette.accent }
        return DS.Palette.inkTertiary
    }
}

/// Icône d'état de synchronisation Google (aucune si le devoir reste local).
struct SyncStateIcon: View {
    @Environment(CalendarSyncEngine.self) private var sync
    let assignment: Assignment

    var body: some View {
        Group {
            if assignment.syncToCalendar {
                switch assignment.syncState {
                case .synced:
                    Image(systemName: "calendar.badge.checkmark")
                        .foregroundStyle(DS.Palette.success)
                        .help("Synchronisé avec Google Calendar")
                case .failed:
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(DS.Palette.accent)
                        .help(assignment.lastSyncError ?? "Échec de synchronisation")
                case .pending, .localOnly:
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .foregroundStyle(DS.Palette.inkTertiary)
                        .help(sync.isSignedIn ? "Synchronisation en attente" : "En attente de connexion à Google")
                }
            } else {
                Color.clear
            }
        }
        .symbolRenderingMode(.hierarchical)
        .font(.system(size: 12))
        .frame(width: 18)
    }
}

enum RelativeDue {
    /// « dans 2 j », « dans 5 h », « en retard de 1 j ».
    static func text(for date: Date, now: Date = .now) -> String {
        let interval = date.timeIntervalSince(now)
        let magnitude = abs(interval)
        let value: String
        if magnitude < 3600 {
            value = "\(max(1, Int(magnitude / 60))) min"
        } else if magnitude < 86_400 {
            value = "\(Int(magnitude / 3600)) h"
        } else {
            value = "\(Int(magnitude / 86_400)) j"
        }
        return interval >= 0 ? "dans \(value)" : "en retard de \(value)"
    }
}
