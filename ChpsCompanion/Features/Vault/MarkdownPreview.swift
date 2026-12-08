import SwiftUI

/// Aperçu lisible d'une note : titres, listes à cocher (cliquables), code, maths, wikilinks cliquables.
struct MarkdownPreview: View {
    let text: String
    let onToggleCheckbox: (Int) -> Void

    var body: some View {
        let blocks = MarkdownBlock.parse(text)
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            ForEach(blocks) { block in
                view(for: block)
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: 720, alignment: .leading)
    }

    @ViewBuilder
    private func view(for block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text, _):
            Text(Self.inline(text))
                .font(.system(size: level == 1 ? 24 : level == 2 ? 18 : 15, weight: .semibold))
                .foregroundStyle(DS.Palette.ink)
                .padding(.top, level <= 2 ? DS.Space.sm : DS.Space.xxs)
        case .paragraph(let text, _):
            Text(Self.inline(text))
                .font(.system(size: 14))
                .lineSpacing(4)
                .foregroundStyle(DS.Palette.ink)
        case .listItem(let indent, let checked, let text, let line):
            HStack(alignment: .firstTextBaseline, spacing: DS.Space.xs) {
                if let checked {
                    AnimatedCheckbox(isOn: checked) { onToggleCheckbox(line) }
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
                } else {
                    Circle().fill(DS.Palette.inkTertiary).frame(width: 4, height: 4)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 4 }
                        .frame(width: 16)
                }
                Text(Self.inline(text))
                    .font(.system(size: 14))
                    .foregroundStyle(checked == true ? DS.Palette.inkTertiary : DS.Palette.ink)
                    .strikethrough(checked == true, color: DS.Palette.inkTertiary)
            }
            .padding(.leading, CGFloat(indent) * DS.Space.lg)
        case .code(let language, let text, _):
            CodeBlockView(language: language, code: text)
        case .math(let text, _):
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text("LaTeX")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.inkTertiary)
                Text(text)
                    .font(DS.Typography.code)
                    .foregroundStyle(DS.Palette.ink)
            }
            .padding(DS.Space.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: DS.Radius.row, style: .continuous))
        case .quote(let text, _):
            HStack(spacing: DS.Space.sm) {
                Capsule().fill(DS.Palette.strokeStrong).frame(width: 3)
                Text(Self.inline(text))
                    .font(.system(size: 14))
                    .italic()
                    .foregroundStyle(DS.Palette.inkSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .rule:
            Divider().overlay(DS.Palette.hairline).padding(.vertical, DS.Space.xs)
        }
    }

    /// Markdown en ligne + `[[wikilinks]]` (lien `chps-note:`) + `$maths$` en police mono.
    static func inline(_ text: String) -> AttributedString {
        var source = text
        source = source.replacing(#/\[\[([^\]\|#]+)(#[^\]\|]*)?(?:\|([^\]]*))?\]\]/#) { match in
            let target = String(match.1).trimmingCharacters(in: .whitespaces)
            let label = match.3.map(String.init) ?? target
            let encoded = target.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? target
            return "[\(label)](chps-note:\(encoded))"
        }
        source = source.replacing(#/\$([^\$\n]+)\$/#) { match in "`\(match.1)`" }

        var attributed = (try? AttributedString(markdown: source,
                                                options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
        for run in attributed.runs {
            if run.inlinePresentationIntent?.contains(.code) == true {
                attributed[run.range].font = DS.Typography.code
                attributed[run.range].backgroundColor = DS.Palette.surfaceSunken
            }
            if run.link != nil {
                attributed[run.range].foregroundColor = DS.Palette.accent
            }
        }
        return attributed
    }
}

/// Bloc de code (coloration HPC en Phase 4).
struct CodeBlockView: View {
    let language: String
    let code: String

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            if !language.isEmpty {
                Text(language)
                    .font(DS.Typography.codeSmall)
                    .foregroundStyle(DS.Palette.inkTertiary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(DS.Typography.code)
                    .foregroundStyle(DS.Palette.ink)
                    .fixedSize()
            }
        }
        .padding(DS.Space.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: DS.Radius.row, style: .continuous))
    }
}
