import SwiftUI

// MARK: - Sélecteur en pilules

/// Contrôle segmenté : la pilule active (encre) glisse entre les options.
struct PillPicker<Value: Hashable, Label: View>: View {
    let options: [Value]
    @Binding var selection: Value
    var size: TactileButtonStyle.Size = .regular
    @ViewBuilder let label: (Value) -> Label

    @Namespace private var namespace

    var body: some View {
        HStack(spacing: DS.Space.xxs) {
            ForEach(options, id: \.self) { option in
                PillOption(isSelected: option == selection,
                           size: size,
                           namespace: namespace) {
                    selection = option
                } label: {
                    label(option)
                }
            }
        }
        .padding(DS.Space.xxs)
        .background(DS.Palette.surfaceSunken, in: Capsule())
        .motion(DS.Motion.micro, value: selection)
    }
}

private struct PillOption<Label: View>: View {
    let isSelected: Bool
    let size: TactileButtonStyle.Size
    let namespace: Namespace.ID
    let action: () -> Void
    @ViewBuilder let label: Label

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            label
                .font(size.font)
                .foregroundStyle(isSelected ? DS.Palette.onInk : (isHovered ? DS.Palette.ink : DS.Palette.inkSecondary))
                .padding(.horizontal, size == .regular ? DS.Space.sm : DS.Space.xs)
                .frame(height: size == .regular ? 28 : 24)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(DS.Palette.ink)
                            .matchedGeometryEffect(id: "pill", in: namespace)
                    } else if isHovered {
                        Capsule().fill(DS.Palette.hoverFill)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .motion(DS.Motion.micro, value: isHovered)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Case à cocher animée

struct AnimatedCheckbox: View {
    let isOn: Bool
    var tint: Color = DS.Palette.ink
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .strokeBorder(isHovered ? DS.Palette.inkSecondary : DS.Palette.inkTertiary,
                                  lineWidth: 1.5)
                    .opacity(isOn ? 0 : 1)
                Circle()
                    .fill(tint)
                    .scaleEffect(isOn ? 1 : 0.4)
                    .opacity(isOn ? 1 : 0)
                CheckmarkShape()
                    .trim(from: 0, to: isOn ? 1 : 0)
                    .stroke(DS.Palette.onInk,
                            style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
                    .padding(DS.Space.xxs)
            }
            .frame(width: 16, height: 16)
            .contentShape(Circle().inset(by: -4))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .motion(DS.Motion.micro, value: isOn)
        .motion(DS.Motion.micro, value: isHovered)
        .accessibilityLabel(isOn ? "Terminée" : "À faire")
        .accessibilityAddTraits(.isToggle)
    }
}

struct CheckmarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.08, y: rect.minY + rect.height * 0.54))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.40, y: rect.minY + rect.height * 0.84))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.94, y: rect.minY + rect.height * 0.18))
        return path
    }
}

// MARK: - Chevron de groupe repliable

struct DisclosureHeader: View {
    let title: String
    let count: Int
    @Binding var isExpanded: Bool

    @State private var isHovered = false

    var body: some View {
        Button {
            isExpanded.toggle()
        } label: {
            HStack(spacing: DS.Space.xs) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .rotationEffect(.degrees(isExpanded ? 0 : -90))
                    .frame(width: 16)
                Text(title)
                    .font(DS.Typography.bodyEmphasis)
                CountBadge(count: count)
                Spacer()
            }
            .foregroundStyle(isHovered ? DS.Palette.ink : DS.Palette.inkSecondary)
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .motion(DS.Motion.micro, value: isExpanded)
        .motion(DS.Motion.micro, value: isHovered)
    }
}
