import OrihonCore
import UIKit

/// The reader's options menu, built from the current settings.
@MainActor
enum ReaderMenu {
    /// `change` receives an edit to apply to the settings the menu was built from.
    static func elements(
        for settings: BookSettings,
        change: @escaping ((inout BookSettings) -> Void) -> Void
    ) -> [UIMenuElement] {
        let directions = ReadingDirection.allCases.map { direction in
            UIAction(title: title(of: direction), state: settings.direction == direction ? .on : .off) { _ in
                change { $0.direction = direction }
            }
        }
        let cover = UIAction(
            title: String(
                localized: "Cover Stands Alone",
                comment: "Reader option: the first page is shown alone, as inside a printed cover, so later two-page spreads pair up as in print."),
            subtitle: String(localized: "Two-page spreads only", comment: "Under the Cover Stands Alone option: it applies only when two pages are shown side by side."),
            state: settings.coverStandsAlone ? .on : .off
        ) { _ in
            change { $0.coverStandsAlone.toggle() }
        }
        let layouts = LayoutPreference.allCases.map { layout in
            UIAction(title: title(of: layout), state: settings.layout == layout ? .on : .off) { _ in
                change { $0.layout = layout }
            }
        }
        return [
            UIMenu(
                title: String(localized: "Reading Direction", comment: "Heading of the reader's page-turn direction options."),
                options: .displayInline, children: directions),
            UIMenu(
                title: String(localized: "Spreads", comment: "Heading of the reader's option about two pages shown side by side."),
                options: .displayInline, children: [cover]),
            UIMenu(
                title: String(localized: "Layout", comment: "Heading of the reader's one-page or two-page options."),
                options: .displayInline, children: layouts),
        ]
    }

    private static func title(of direction: ReadingDirection) -> String {
        switch direction {
        case .rightToLeft:
            String(localized: "Right to Left", comment: "Reading direction: pages turn from right to left, as in most manga.")
        case .leftToRight:
            String(localized: "Left to Right", comment: "Reading direction: pages turn from left to right.")
        }
    }

    private static func title(of layout: LayoutPreference) -> String {
        switch layout {
        case .auto:
            String(localized: "Automatic", comment: "Reader layout: one page when the phone is closed, two side by side when it is open.")
        case .single:
            String(localized: "Single Page", comment: "Reader layout: always one page.")
        case .double:
            String(localized: "Two-Page Spread", comment: "Reader layout: always two pages side by side.")
        }
    }
}
