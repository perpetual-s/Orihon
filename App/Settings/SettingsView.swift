import OrihonCore
import SwiftUI

/// The Settings tab.
///
/// It must reveal nothing about locked content: no count, no titles, no hint whether anything is
/// locked. That a passcode exists is all it shows of the lock.
struct SettingsView: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        NavigationStack {
            Form {
                ThemeSection()
                ImportSection()
                if let biometry = appModel.biometry {
                    LockedFoldersSection(biometry: biometry)
                }
                FavoritesFileSection()
                AboutSection()
            }
            .scrollContentBackground(.hidden)
            .paperBackground()
            .navigationTitle("Settings")
        }
        // Enrolment can change in the system Settings app between visits.
        .task { await appModel.refreshBiometricUnlock() }
    }
}

/// Importing folders and comic files from the Files picker into the top of the library
/// (`AppModel.importPicked`).
/// It is here, beside the favorites' import, because that is where the owner looked for it
/// (2026-11-27); a shelf's own menu imports into that shelf. Like the rest of this tab it says
/// nothing of locked content.
private struct ImportSection: View {
    @Environment(AppModel.self) private var appModel
    @State private var isPickerPresented = false

    var body: some View {
        Section {
            Button {
                isPickerPresented = true
            } label: {
                Label {
                    Text("Import from Files…", comment: "Settings button: opens the system's file picker to copy folders and comic files into the library. Files is Apple's app of that name.")
                } icon: {
                    Image(systemName: "square.and.arrow.down.on.square")
                }
            }
            .raisedRowBackground()
            .importPicker(isPresented: $isPickerPresented) { picked in
                Task { await appModel.importPicked(picked, into: appModel.documents) }
            }
        } header: {
            Text("Library", comment: "Settings section heading.").foregroundStyle(.secondaryText)
        } footer: {
            Text(
                "Copies folders and comic files (PDF, CBZ, EPUB) from the Files app, such as another app’s files on this iPhone, into your library. In the picker, tap a file, or open the folder you want and tap Open. A comic file becomes a folder of its pages. The originals stay where they are. To add to a shelf instead, open the shelf and choose Import into This Folder in its ··· menu.",
                comment: "Settings footer. A comic file is one file holding a whole comic. Open is the system picker's button; use the name iOS gives it in this language. Import into This Folder is this app's menu item; use its translation without the ellipsis. A shelf is a folder that holds books.")
                .foregroundStyle(.secondaryText)
        }
    }
}

/// The biometric unlock switch. Shown only when the device has a face or finger enrolled.
private struct LockedFoldersSection: View {
    let biometry: Biometry

    @Environment(AppModel.self) private var appModel

    var body: some View {
        let hasPasscode = appModel.vaultState != .noPasscode
        Section {
            Toggle(isOn: Binding(get: { appModel.biometricSwitchPosition }, set: { appModel.setBiometricUnlock($0) })) {
                Label(Biometry.unlockWith(biometry), systemImage: biometry.symbolName)
            }
            .disabled(!hasPasscode || appModel.requestedBiometricUnlock != nil)
            // The switch keeps the system's own colour in every theme: a dark theme's light ink
            // would put the white knob on a cream track.
            .tint(nil)
            .raisedRowBackground()
        } header: {
            Text("Locked folders", comment: "Settings section heading.").foregroundStyle(.secondaryText)
        } footer: {
            if let failure = appModel.biometricSwitchFailure {
                Text(failure).foregroundStyle(.warningText)
            } else if hasPasscode {
                Text("Your passcode always keeps working.", comment: "Settings footer under the Face ID or Touch ID switch.").foregroundStyle(.secondaryText)
            } else {
                Text("You’ll create a passcode the first time you lock a folder.", comment: "Settings footer under the Face ID or Touch ID switch, before any passcode exists.")
                    .foregroundStyle(.secondaryText)
            }
        }
    }
}

/// Exporting the favorites to a file in Orihon's folder and importing them from it. Like the
/// rest of this tab it says nothing of locked content: the file lists visible folders only, and
/// the sentence saying so is the same whatever is locked.
private struct FavoritesFileSection: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        @Bindable var appModel = appModel
        Section {
            Button {
                appModel.exportFavorites()
            } label: {
                Label {
                    Text("Export Favorites", comment: "Settings button: writes the favorites to a text file Finder shows.")
                } icon: {
                    Image(systemName: "square.and.arrow.up")
                }
            }
            .raisedRowBackground()
            .confirmationCard(
                isPresented: $appModel.showsReplaceFavoritesFile,
                Confirmation(
                    title: String(localized: "Replace the Favorites File?", comment: "Confirmation card title before an export replaces the file."),
                    message: String(
                        localized: "“\(FavoritesFile.name)” is already in Orihon’s folder. Exporting replaces it with the favorites on this iPhone.",
                        comment: "Confirmation card message. The placeholder is the file's name."),
                    confirmTitle: String(localized: "Replace", comment: "Red button of the card that asks before an export replaces the favorites file."),
                    isDestructive: true)
            ) {
                appModel.writeFavoritesFile()
            } artwork: {
                CardSymbol(systemImage: "doc.text", isDestructive: true)
            }
            Button {
                Task { await appModel.importFavorites() }
            } label: {
                Label {
                    Text("Import Favorites", comment: "Settings button: adds the favorites listed in the text file.")
                } icon: {
                    Image(systemName: "square.and.arrow.down")
                }
            }
            .raisedRowBackground()
        } header: {
            Text("Favorites", comment: "Settings section heading.").foregroundStyle(.secondaryText)
        } footer: {
            Text(
                "Export writes your favorites to “\(FavoritesFile.name)” in Orihon’s folder, which Finder shows when this iPhone is connected to a Mac. Import adds the favorites that file lists. Locked folders are never written to it.",
                comment: "Settings footer. The placeholder is the file's name. Export and Import are the two buttons above it.")
                .foregroundStyle(.secondaryText)
        }
    }
}

private struct AboutSection: View {
    var body: some View {
        Section {
            LabeledContent {
                Text(version).foregroundStyle(.secondaryText)
            } label: {
                Text(appName)
            }
            .raisedRowBackground()
        } header: {
            Text("About", comment: "Settings section heading.").foregroundStyle(.secondaryText)
        } footer: {
            Text("Orihon is open source under the GNU General Public License, version 3.", comment: "Settings footer. Orihon is the app's name.").foregroundStyle(.secondaryText)
        }
    }

    private var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Orihon"
    }

    private var version: String {
        let marketing = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        guard let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String else {
            return String(localized: "Version \(marketing)", comment: "Settings, beside the app's name. The placeholder is a version number such as 0.1.0.")
        }
        return String(
            localized: "Version \(marketing) (\(build))",
            comment: "Settings, beside the app's name. The first placeholder is a version number such as 0.1.0, the second a build number.")
    }
}
