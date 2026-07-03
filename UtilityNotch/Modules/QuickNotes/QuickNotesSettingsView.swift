import SwiftUI

/// Per-module settings for Quick Notes — manage categories (name + color).
/// Deleting a category reassigns its notes to uncategorised (handled in AppState).
struct QuickNotesSettingsView: View {
    @Environment(AppState.self) private var appState

    @State private var newName: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Categories")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)

            if appState.noteCategories.isEmpty {
                Text("no categories yet")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(appState.noteCategories) { category in
                    HStack(spacing: 10) {
                        Circle()
                            .fill(category.color)
                            .frame(width: 12, height: 12)

                        TextField("Name", text: nameBinding(for: category))
                            .textFieldStyle(.roundedBorder)

                        Button(role: .destructive) {
                            appState.deleteNoteCategory(category.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }

                Text("Colors are set in Settings → Colors → Categories.")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }

            Divider()

            HStack(spacing: 10) {
                TextField("New category", text: $newName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { addCategory() }

                Button { addCategory() } label: {
                    Image(systemName: "plus")
                }
                .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: - Actions

    private func addCategory() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        appState.addNoteCategory(name: name)
        newName = ""
    }

    // MARK: - Element Bindings

    private func nameBinding(for category: NoteCategory) -> Binding<String> {
        Binding(
            get: { appState.noteCategories.first { $0.id == category.id }?.name ?? category.name },
            set: { newValue in
                guard let idx = appState.noteCategories.firstIndex(where: { $0.id == category.id }) else { return }
                appState.noteCategories[idx].name = newValue
            }
        )
    }
}
