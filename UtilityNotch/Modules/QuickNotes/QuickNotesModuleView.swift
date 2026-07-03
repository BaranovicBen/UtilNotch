import SwiftUI

/// Quick Notes module — full-shell implementation, wired to AppState.
/// Left panel is a category donut (total notes in the middle, one colored
/// slice per category plus a gray slice for uncategorised) with a filterable
/// legend and an inline category creator. Notes carry an optional categoryID
/// and a markdown body rendered in the card.
struct QuickNotesModuleView: View {
    @Environment(AppState.self) private var appState

    // New/edit note popup
    @State private var showingNewNotePopup: Bool = false
    @State private var editingNote: QuickNote? = nil
    @State private var popupTitle: String = ""
    @State private var popupBody: String = ""
    @State private var popupCategoryID: UUID? = nil
    @State private var mdController = MarkdownEditorController()

    // Add-category popup
    @State private var showingAddCategory: Bool = false
    @State private var newCategoryName: String = ""

    // Card interaction
    @State private var pinnedExpandedNoteID: UUID? = nil
    @State private var hoveredNoteID: UUID? = nil

    // Category filter
    @State private var activeFilter: NoteFilter? = nil

    @FocusState private var isPopupTitleFocused: Bool
    @FocusState private var isCategoryNameFocused: Bool

    /// Fixed gray used for the uncategorised slice / chip.
    private let uncategorisedColor = Color.white.opacity(0.28)

    private var isEmpty: Bool { appState.quickNotes.isEmpty }
    private var isEditing: Bool { editingNote != nil }
    private var canCreate: Bool { !popupTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var canCreateCategory: Bool { !newCategoryName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var anyOverlay: Bool { showingNewNotePopup || showingAddCategory }

    var body: some View {
        ModuleShellView(
            moduleTitle: "Quick Notes",
            moduleIcon: "note.text",
            modules: shellNavItems(appState: appState),
            activeModuleID: appState.activeModuleID,
            onModuleSelect: { id in
                withAnimation(UNMotion.moduleSwitch) {
                    appState.selectModule(id)
                }
            },
            statusDotColor: Color.white.opacity(0.2),
            statusLeft: "SAVED TO DISK",
            statusRight: "\(appState.quickNotes.count) NOTES",
            actionButton: {
                AnyView(
                    Button { openNewNotePopup() } label: {
                        makeAddActionButton(icon: "plus", label: "NEW NOTE")
                    }
                    .buttonStyle(.plain)
                )
            }
        ) {
            ZStack(alignment: .center) {
                HStack(alignment: .top, spacing: UNConstants.moduleColumnGap) {
                    notesSummaryPanel
                        .frame(width: 176)
                        .frame(maxHeight: .infinity)

                    notesColumn
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if showingNewNotePopup {
                    overlayScrim { dismissPopup() }
                    popupCard
                        .padding(.horizontal, 24)
                        .transition(.scale(scale: 0.92).combined(with: .opacity))
                }

                if showingAddCategory {
                    overlayScrim { dismissAddCategory() }
                    addCategoryCard
                        .padding(.horizontal, 24)
                        .transition(.scale(scale: 0.92).combined(with: .opacity))
                }
            }
            .animation(UNMotion.gentle, value: showingNewNotePopup)
            .animation(UNMotion.gentle, value: showingAddCategory)
        }
    }

    private func overlayScrim(onTap: @escaping () -> Void) -> some View {
        UNConstants.overlayScrim
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
    }

    // MARK: - Notes column

    private var notesColumn: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 8) {
                if isEmpty {
                    notesEmptyState
                } else if displayedNotes.isEmpty {
                    filteredEmptyState
                } else {
                    ForEach(displayedNotes) { note in
                        liveNoteCard(note)
                            .transition(.opacity.combined(with: .move(edge: .trailing)))
                    }
                }
            }
            .padding(.bottom, 8)
        }
    }

    // MARK: - Summary Panel (donut + legend)

    private var notesSummaryPanel: some View {
        VStack(spacing: 12) {
            ZStack {
                NoteCategoryDonut(slices: donutSlices)
                    .frame(width: 120, height: 120)

                VStack(spacing: 2) {
                    Text("\(appState.quickNotes.count)")
                        .font(.system(size: 30, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(UNConstants.textPrimary)
                    Text("NOTES")
                        .font(.system(size: 8.5, design: .monospaced))
                        .foregroundStyle(UNConstants.textTertiary)
                        .tracking(0.6)
                }
            }
            .padding(.top, 4)

            VStack(spacing: 8) {
                categoriesHeader

                if legendRows.isEmpty {
                    Text("no categories yet")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(UNConstants.textTertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Spacer(minLength: 0)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 4) {
                            ForEach(legendRows) { row in
                                legendRow(row)
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            RoundedRectangle(cornerRadius: UNConstants.tileCornerRadius, style: .continuous)
                .fill(UNConstants.insetSurface)
        }
    }

    private var categoriesHeader: some View {
        HStack(spacing: 4) {
            Text("CATEGORIES")
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundStyle(UNConstants.textTertiary)
                .tracking(0.4)
            Spacer()
            Button { openAddCategory() } label: {
                Image(systemName: "plus")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(UNConstants.textSecondary)
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(UNConstants.controlSurface))
            }
            .buttonStyle(.plain)
            .help("New category")
        }
    }

    private func legendRow(_ row: NoteLegendRow) -> some View {
        let active = activeFilter == row.filter
        return Button {
            withAnimation(UNMotion.standard) {
                activeFilter = active ? nil : row.filter
            }
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(row.color)
                    .frame(width: 5, height: 5)
                Text(row.name.uppercased())
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(active ? UNConstants.textPrimary : UNConstants.textSecondary)
                    .tracking(0.3)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("\(row.count)")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(active ? row.color : UNConstants.textTertiary)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(active ? Color.white.opacity(0.06) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Donut slices — one per non-empty category, plus gray uncategorised.
    private var donutSlices: [DonutSlice] {
        var slices = appState.noteCategories.compactMap { cat -> DonutSlice? in
            let count = appState.quickNotes.filter { $0.categoryID == cat.id }.count
            guard count > 0 else { return nil }
            return DonutSlice(color: cat.color, count: count)
        }
        let unc = uncategorisedCount
        if unc > 0 {
            slices.append(DonutSlice(color: uncategorisedColor, count: unc))
        }
        return slices
    }

    /// Legend rows list every category (including brand-new empty ones so they
    /// appear immediately after creation), plus a gray uncategorised row.
    private var legendRows: [NoteLegendRow] {
        var rows = appState.noteCategories.map { cat -> NoteLegendRow in
            let count = appState.quickNotes.filter { $0.categoryID == cat.id }.count
            return NoteLegendRow(id: cat.id.uuidString, color: cat.color, name: cat.name,
                                 count: count, filter: .category(cat.id))
        }
        let unc = uncategorisedCount
        if unc > 0 {
            rows.append(NoteLegendRow(id: "uncategorised", color: uncategorisedColor, name: "Uncategorised",
                                      count: unc, filter: .uncategorised))
        }
        return rows
    }

    /// Notes with no category, or a category that no longer exists.
    private var uncategorisedCount: Int {
        appState.quickNotes.filter { appState.noteCategory(for: $0.categoryID) == nil }.count
    }

    private var orderedNotes: [QuickNote] {
        appState.quickNotes.sorted {
            if $0.isPinned != $1.isPinned { return $0.isPinned && !$1.isPinned }
            return $0.createdAt > $1.createdAt
        }
    }

    /// Ordered notes narrowed to the active category filter (if any).
    private var displayedNotes: [QuickNote] {
        guard let filter = activeFilter else { return orderedNotes }
        switch filter {
        case .category(let id):
            return orderedNotes.filter { $0.categoryID == id }
        case .uncategorised:
            return orderedNotes.filter { appState.noteCategory(for: $0.categoryID) == nil }
        }
    }

    private var notesEmptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "note.text")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(UNConstants.textPlaceholder)
            Text("nothing captured yet")
                .font(.system(size: 14))
                .foregroundStyle(UNConstants.textSecondary)
            Button { openNewNotePopup() } label: {
                Text("new note")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(UNConstants.textPrimary)
                    .padding(.horizontal, 12)
                    .frame(height: UNConstants.compactControlHeight)
                    .background(Capsule().fill(UNConstants.controlSurface))
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, minHeight: 180)
    }

    private var filteredEmptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(UNConstants.textPlaceholder)
            Text("no notes in this category")
                .font(.system(size: 13))
                .foregroundStyle(UNConstants.textSecondary)
            Button { withAnimation(UNMotion.standard) { activeFilter = nil } } label: {
                Text("show all")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(UNConstants.textPrimary)
                    .padding(.horizontal, 10)
                    .frame(height: UNConstants.compactControlHeight)
                    .background(Capsule().fill(UNConstants.controlSurface))
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, minHeight: 160)
    }

    // MARK: - Live Note Card

    @ViewBuilder
    private func liveNoteCard(_ note: QuickNote) -> some View {
        LiveNoteCardView(
            note: note,
            category: appState.noteCategory(for: note.categoryID),
            categories: appState.noteCategories,
            glowColor: appState.moduleColors.notesGlowColor,
            isExpanded: hoveredNoteID == note.id || pinnedExpandedNoteID == note.id,
            onHoverChanged: { hovering in
                setHovered(note.id, hovering: hovering)
            },
            onToggleExpanded: { togglePinnedExpansion(note.id) },
            onEdit: { openEditPopup(note) },
            onTogglePin: { togglePinned(note) },
            onCopy: { copyNote(note) },
            onSetCategory: { setCategory(note, to: $0) },
            onDelete: { deleteNote(note) }
        )
    }

    // MARK: - New/Edit Note Popup

    private var popupCard: some View {
        HStack(alignment: .top, spacing: 12) {
            formatToolbar

            VStack(alignment: .leading, spacing: 0) {
                Text(isEditing ? "Edit Note" : "New Note")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(UNConstants.textPrimary)

                Spacer().frame(height: 12)

                // Title field
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(UNConstants.insetSurface)

                    if popupTitle.isEmpty {
                        Text("Title…")
                            .font(.system(size: 14, weight: .regular))
                            .foregroundStyle(UNConstants.textPlaceholder)
                            .padding(.horizontal, 12)
                            .allowsHitTesting(false)
                    }

                    TextField("", text: $popupTitle)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(UNConstants.textPrimary)
                        .focused($isPopupTitleFocused)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                }
                .frame(height: 40)

                Spacer().frame(height: 8)

                // Body — markdown editor
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(UNConstants.insetSurface)

                    if popupBody.isEmpty {
                        Text("Add description…  (markdown)")
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(UNConstants.textPlaceholder)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 12)
                            .allowsHitTesting(false)
                    }

                    MarkdownTextEditor(text: $popupBody, controller: mdController)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 4)
                }
                .frame(height: 120)

                Spacer().frame(height: 12)

                // Category picker
                HStack(spacing: 8) {
                    Text("Category")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(UNConstants.textSecondary)
                    Spacer()
                    categoryMenu(
                        selectedID: popupCategoryID,
                        onSelect: { popupCategoryID = $0 }
                    )
                }

                Spacer().frame(height: 16)

                // Buttons
                HStack(spacing: 8) {
                    Button { dismissPopup() } label: {
                        Text("Cancel")
                            .font(.system(size: 14, weight: .regular))
                            .foregroundStyle(UNConstants.textSecondary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 36)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(UNConstants.controlSurface)
                            )
                    }
                    .buttonStyle(.plain)

                    Button { confirmPopup() } label: {
                        Text(isEditing ? "Save" : "Create")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(canCreate ? Color.white : Color.white.opacity(0.35))
                            .frame(maxWidth: .infinity)
                            .frame(height: 36)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(canCreate ? UNConstants.accentBlue : UNConstants.controlSurface)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(!canCreate)
                }
            }
            .frame(width: 320)
        }
        .padding(16)
        .background(UNConstants.panelBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
        )
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                isPopupTitleFocused = true
            }
        }
    }

    /// Vertical markdown format strip on the left of the note popup.
    private var formatToolbar: some View {
        VStack(spacing: 6) {
            fmtButton("bold", "Bold") { mdController.wrap(prefix: "**", suffix: "**") }
            fmtButton("italic", "Italic") { mdController.wrap(prefix: "*", suffix: "*") }
            fmtButton("underline", "Underline") { mdController.wrap(prefix: "<u>", suffix: "</u>") }
            fmtButton("strikethrough", "Strikethrough") { mdController.wrap(prefix: "~~", suffix: "~~") }

            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(width: 22, height: 0.5)
                .padding(.vertical, 2)

            fmtButton("list.bullet", "Bullet list") { mdController.linePrefix("- ") }
            fmtButton("textformat.size", "Heading") { mdController.linePrefix("# ") }
            fmtButton("chevron.left.forwardslash.chevron.right", "Inline code") { mdController.wrap(prefix: "`", suffix: "`") }

            Spacer(minLength: 0)
        }
        .frame(width: 40)
    }

    private func fmtButton(_ icon: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(UNConstants.textSecondary)
                .frame(width: 30, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(UNConstants.controlSurface)
                )
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: - Add Category Popup

    private var addCategoryCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("New Category")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(UNConstants.textPrimary)

            Spacer().frame(height: 12)

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(UNConstants.insetSurface)

                if newCategoryName.isEmpty {
                    Text("Category name…")
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(UNConstants.textPlaceholder)
                        .padding(.horizontal, 12)
                        .allowsHitTesting(false)
                }

                TextField("", text: $newCategoryName)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(UNConstants.textPrimary)
                    .focused($isCategoryNameFocused)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .onSubmit { confirmAddCategory() }
            }
            .frame(height: 40)

            Spacer().frame(height: 16)

            HStack(spacing: 8) {
                Button { dismissAddCategory() } label: {
                    Text("Cancel")
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(UNConstants.textSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(UNConstants.controlSurface)
                        )
                }
                .buttonStyle(.plain)

                Button { confirmAddCategory() } label: {
                    Text("Create")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(canCreateCategory ? Color.white : Color.white.opacity(0.35))
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(canCreateCategory ? UNConstants.accentBlue : UNConstants.controlSurface)
                        )
                }
                .buttonStyle(.plain)
                .disabled(!canCreateCategory)
            }
        }
        .padding(16)
        .frame(width: 300)
        .background(UNConstants.panelBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
        )
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                isCategoryNameFocused = true
            }
        }
    }

    /// Shared category dropdown used by the popup and the note-card menu.
    @ViewBuilder
    private func categoryMenu(selectedID: UUID?, onSelect: @escaping (UUID?) -> Void) -> some View {
        let selected = appState.noteCategory(for: selectedID)
        Menu {
            Button {
                onSelect(nil)
            } label: {
                Label("None", systemImage: selectedID == nil ? "checkmark" : "")
            }
            if !appState.noteCategories.isEmpty {
                Divider()
                ForEach(appState.noteCategories) { cat in
                    Button {
                        onSelect(cat.id)
                    } label: {
                        Label(cat.name, systemImage: cat.id == selectedID ? "checkmark" : "")
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(selected?.color ?? uncategorisedColor)
                    .frame(width: 7, height: 7)
                Text(selected?.name ?? "None")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(UNConstants.textPrimary)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9))
                    .foregroundStyle(UNConstants.textTertiary)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(UNConstants.controlSurface)
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    // MARK: - Note Actions

    private func openNewNotePopup() {
        popupTitle = ""
        popupBody = ""
        popupCategoryID = nil
        editingNote = nil
        showingNewNotePopup = true
        appState.dismissalLocks.insert(.activeEditing)
    }

    private func openEditPopup(_ note: QuickNote) {
        popupTitle = note.title
        popupBody = note.body
        popupCategoryID = note.categoryID
        editingNote = note
        showingNewNotePopup = true
        appState.dismissalLocks.insert(.activeEditing)
    }

    private func setHovered(_ id: UUID, hovering: Bool) {
        withAnimation(UNMotion.standard) {
            if hovering {
                hoveredNoteID = id
            } else if hoveredNoteID == id {
                hoveredNoteID = nil
            }
        }
    }

    private func togglePinnedExpansion(_ id: UUID) {
        withAnimation(UNMotion.standard) {
            pinnedExpandedNoteID = pinnedExpandedNoteID == id ? nil : id
        }
    }

    private func dismissPopup() {
        showingNewNotePopup = false
        editingNote = nil
        popupTitle = ""
        popupBody = ""
        popupCategoryID = nil
        appState.dismissalLocks.remove(.activeEditing)
    }

    private func confirmPopup() {
        let title = popupTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let body = popupBody.trimmingCharacters(in: .whitespacesAndNewlines)
        withAnimation(UNMotion.expressive) {
            if let editing = editingNote,
               let idx = appState.quickNotes.firstIndex(where: { $0.id == editing.id }) {
                appState.quickNotes[idx].title = title
                appState.quickNotes[idx].body = body
                appState.quickNotes[idx].categoryID = popupCategoryID
            } else {
                appState.quickNotes.insert(
                    QuickNote(title: title, body: body, categoryID: popupCategoryID),
                    at: 0
                )
            }
        }
        dismissPopup()
    }

    private func copyNote(_ note: QuickNote) {
        let text = note.body.isEmpty ? note.title : "\(note.title)\n\(note.body)"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func togglePinned(_ note: QuickNote) {
        guard let idx = appState.quickNotes.firstIndex(where: { $0.id == note.id }) else { return }
        withAnimation(UNMotion.listItem) {
            appState.quickNotes[idx].isPinned.toggle()
        }
    }

    private func setCategory(_ note: QuickNote, to categoryID: UUID?) {
        guard let idx = appState.quickNotes.firstIndex(where: { $0.id == note.id }) else { return }
        withAnimation(UNMotion.standard) {
            appState.quickNotes[idx].categoryID = categoryID
        }
    }

    private func deleteNote(_ note: QuickNote) {
        withAnimation(UNMotion.listItem) {
            appState.quickNotes.removeAll { $0.id == note.id }
        }
        if pinnedExpandedNoteID == note.id { pinnedExpandedNoteID = nil }
        if hoveredNoteID == note.id { hoveredNoteID = nil }
    }

    // MARK: - Category Actions

    private func openAddCategory() {
        newCategoryName = ""
        showingAddCategory = true
        appState.dismissalLocks.insert(.activeEditing)
    }

    private func dismissAddCategory() {
        showingAddCategory = false
        newCategoryName = ""
        appState.dismissalLocks.remove(.activeEditing)
    }

    private func confirmAddCategory() {
        let name = newCategoryName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        appState.addNoteCategory(name: name)
        dismissAddCategory()
    }
}

// MARK: - Filter / Donut / Legend Models

/// Active category filter for the notes list.
enum NoteFilter: Equatable {
    case category(UUID)
    case uncategorised
}

/// One colored arc in the category donut.
struct DonutSlice: Equatable {
    let color: Color
    let count: Int
}

/// One row in the summary legend.
struct NoteLegendRow: Identifiable {
    let id: String
    let color: Color
    let name: String
    let count: Int
    let filter: NoteFilter
}

// MARK: - Category Donut

/// Ring chart of category shares. Total lives in the center (drawn by caller).
struct NoteCategoryDonut: View {
    let slices: [DonutSlice]

    var body: some View {
        Canvas { ctx, size in
            let cx = size.width / 2
            let cy = size.height / 2
            let outer = min(cx, cy) - 4
            let inner = outer * 0.68

            let segs = slices.filter { $0.count > 0 }
            let total = segs.reduce(0) { $0 + $1.count }

            // Empty state — faint full ring.
            guard total > 0 else {
                var ring = Path()
                ring.addArc(center: CGPoint(x: cx, y: cy), radius: (outer + inner) / 2,
                            startAngle: .degrees(0), endAngle: .degrees(360), clockwise: false)
                ctx.stroke(ring, with: .color(.white.opacity(0.06)), lineWidth: outer - inner)
                return
            }

            // Single slice — solid ring in its color.
            if segs.count == 1 {
                var ring = Path()
                ring.addArc(center: CGPoint(x: cx, y: cy), radius: (outer + inner) / 2,
                            startAngle: .degrees(0), endAngle: .degrees(360), clockwise: false)
                ctx.stroke(ring, with: .color(segs[0].color), lineWidth: outer - inner)
                return
            }

            var start = Angle.degrees(-90)
            for seg in segs {
                let sweep = Angle.degrees(360 * Double(seg.count) / Double(total))
                var path = Path()
                path.addArc(center: CGPoint(x: cx, y: cy), radius: outer,
                            startAngle: start, endAngle: start + sweep, clockwise: false)
                path.addArc(center: CGPoint(x: cx, y: cy), radius: inner,
                            startAngle: start + sweep, endAngle: start, clockwise: true)
                path.closeSubpath()
                ctx.fill(path, with: .color(seg.color))
                start += sweep
            }
        }
    }
}

// MARK: - Live Note Card View

private struct LiveNoteCardView: View {
    let note: QuickNote
    let category: NoteCategory?
    let categories: [NoteCategory]
    let glowColor: Color
    let isExpanded: Bool
    let onHoverChanged: (Bool) -> Void
    let onToggleExpanded: () -> Void
    let onEdit: () -> Void
    let onTogglePin: () -> Void
    let onCopy: () -> Void
    let onSetCategory: (UUID?) -> Void
    let onDelete: () -> Void

    @State private var isHovering = false
    @State private var isFlashing = false
    @State private var isConfirmingDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                if note.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(UNConstants.amber)
                }

                Text(note.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(UNConstants.textPrimary)
                    .lineLimit(isExpanded ? 2 : 1)
                Spacer()
                if isHovering {
                    hoverActions
                        .transition(.opacity)
                } else {
                    Text(formatTimestamp(note.createdAt))
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(UNConstants.textTertiary)
                }
            }

            if let category {
                categoryChip(category)
            }

            if !note.body.isEmpty {
                Text(NoteMarkdown.attributed(from: note.body))
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(UNConstants.textSecondary)
                    .lineLimit(isExpanded ? nil : 2)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: UNConstants.rowCornerRadius, style: .continuous)
                .fill(isFlashing ? UNConstants.raisedSurface : (isHovering ? UNConstants.rowHoverSurface : UNConstants.rowSurface))
        )
        .overlay(
            RoundedRectangle(cornerRadius: UNConstants.rowCornerRadius, style: .continuous)
                .strokeBorder(
                    note.isPinned
                        ? UNConstants.amber.opacity(0.32)
                        : (isExpanded ? glowColor.opacity(0.55) : Color.clear),
                    lineWidth: isExpanded ? 1.5 : 1
                )
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onToggleExpanded)
        .onHover { hovering in
            withAnimation(UNMotion.hover) {
                isHovering = hovering
            }
            onHoverChanged(hovering)
        }
    }

    private func categoryChip(_ category: NoteCategory) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(category.color)
                .frame(width: 6, height: 6)
            Text(category.name.uppercased())
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundStyle(category.color.opacity(0.9))
                .tracking(0.4)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(
            Capsule().fill(category.color.opacity(0.14))
        )
    }

    @ViewBuilder
    private var hoverActions: some View {
        HStack(spacing: 8) {
            Button(action: onEdit) {
                Image(systemName: "pencil")
                    .font(.system(size: 13))
                    .foregroundStyle(UNConstants.textSecondary)
            }
            .buttonStyle(.plain)

            // Category reassignment
            Menu {
                Button {
                    onSetCategory(nil)
                } label: {
                    Label("None", systemImage: note.categoryID == nil ? "checkmark" : "")
                }
                if !categories.isEmpty {
                    Divider()
                    ForEach(categories) { cat in
                        Button {
                            onSetCategory(cat.id)
                        } label: {
                            Label(cat.name, systemImage: cat.id == note.categoryID ? "checkmark" : "")
                        }
                    }
                }
            } label: {
                Image(systemName: "tag")
                    .font(.system(size: 13))
                    .foregroundStyle(category?.color ?? UNConstants.textSecondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()

            Button(action: onTogglePin) {
                Image(systemName: note.isPinned ? "pin.slash" : "pin")
                    .font(.system(size: 13))
                    .foregroundStyle(note.isPinned ? UNConstants.amber : UNConstants.textSecondary)
            }
            .buttonStyle(.plain)

            Button {
                onCopy()
                withAnimation(UNMotion.flashOn) { isFlashing = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                    withAnimation(UNMotion.flashOff) { isFlashing = false }
                }
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 13))
                    .foregroundStyle(UNConstants.textSecondary)
            }
            .buttonStyle(.plain)

            Button(action: confirmOrDelete) {
                Image(systemName: isConfirmingDelete ? "trash.fill" : "trash")
                    .font(.system(size: 13))
                    .foregroundStyle(UNConstants.destructiveRed)
                    .frame(width: 22, height: 22)
                    .background(
                        Circle()
                            .fill(isConfirmingDelete ? UNConstants.selectedSurface : Color.clear)
                    )
                    .scaleEffect(isConfirmingDelete ? 1.12 : 1.0)
            }
            .buttonStyle(.plain)
        }
    }

    private func confirmOrDelete() {
        if isConfirmingDelete {
            isConfirmingDelete = false
            onDelete()
        } else {
            withAnimation(UNMotion.tap) { isConfirmingDelete = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                withAnimation(UNMotion.tap) { isConfirmingDelete = false }
            }
        }
    }

    private func formatTimestamp(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            let f = DateFormatter(); f.dateFormat = "HH:mm"
            return f.string(from: date)
        } else if cal.isDateInYesterday(date) {
            return "Yesterday"
        } else {
            let f = DateFormatter(); f.dateFormat = "EEE"
            return f.string(from: date)
        }
    }
}
