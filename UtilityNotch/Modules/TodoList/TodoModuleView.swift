import SwiftUI
import UniformTypeIdentifiers

/// Todo module — full-shell Figma implementation, wired to AppState.
/// CSS source: /DesignReference/Css/todo.css
struct TodoModuleView: View {
    @Environment(AppState.self) private var appState
    @State private var showAddInput: Bool = false
    @State private var newTaskText: String = ""
    @FocusState private var isNewTaskFocused: Bool
    @State private var editingID: UUID? = nil
    @State private var editDraft: String = ""
    @State private var draggingID: UUID? = nil
    @State private var dragOriginalItems: [TodoItem]? = nil
    @State private var didCommitDrag: Bool = false
    @State private var localDragEndMonitor: Any? = nil
    @State private var globalDragEndMonitor: Any? = nil

    // Category filter + inline creator (shared category pool)
    @State private var activeFilter: TodoFilter? = nil
    @State private var showingAddCategory: Bool = false
    @State private var newCategoryName: String = ""
    @State private var addCategoryTargetID: UUID? = nil
    @FocusState private var isCategoryNameFocused: Bool

    /// Fixed gray used for the uncategorised legend row / chip.
    private let uncategorisedColor = Color.white.opacity(0.28)

    private var isUsingDummy: Bool { appState.todoItems.isEmpty }
    private var completedCount: Int { appState.completedCount }
    private var remainingCount: Int { appState.remainingCount }
    private var totalCount: Int { completedCount + remainingCount }
    private var allDone: Bool { !isUsingDummy && completedCount > 0 && remainingCount == 0 }
    private var canCreateCategory: Bool { !newCategoryName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Todos narrowed to the active category filter (if any).
    private var displayedTodos: [TodoItem] {
        guard let filter = activeFilter else { return appState.todoItems }
        switch filter {
        case .category(let id):
            return appState.todoItems.filter { $0.categoryID == id }
        case .uncategorised:
            return appState.todoItems.filter { appState.noteCategory(for: $0.categoryID) == nil }
        }
    }

    var body: some View {
        @Bindable var state = appState

        ModuleShellView(
            moduleTitle: "Todo",
            moduleIcon: "checklist",
            modules: shellNavItems(appState: appState),
            activeModuleID: appState.activeModuleID,
            onModuleSelect: { id in
                withAnimation(UNMotion.moduleSwitch) {
                    appState.selectModule(id)
                }
            },
            statusDotColor: Color.white.opacity(0.2),
            statusLeft: "\(completedCount) DONE",
            statusRight: allDone ? "ALL CLEAR" : "\(remainingCount) LEFT",
            actionButton: {
                AnyView(
                    Button {
                        showAddInput = true
                        isNewTaskFocused = true
                        appState.dismissalLocks.insert(.activeEditing)
                    } label: {
                        makeAddActionButton(icon: "plus", label: "ADD TASK")
                    }
                    .buttonStyle(.plain)
                )
            }
        ) {
            HStack(alignment: .top, spacing: UNConstants.moduleColumnGap) {
                todoSummaryPanel
                    .frame(width: 150)
                    .frame(maxHeight: .infinity)

                VStack(spacing: UNConstants.moduleRowGap) {
                    if showAddInput {
                        addInputRow
                    }

                    if isUsingDummy {
                        todoEmptyState
                    } else if displayedTodos.isEmpty {
                        filteredEmptyState
                    } else {
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(spacing: 8) {
                                ForEach(displayedTodos) { item in
                                    let isDragged = draggingID == item.id

                                    Group {
                                        if isDragged {
                                            dragInsertionRail
                                        } else {
                                            liveRow(item)
                                        }
                                    }
                                        .animation(UNMotion.dragLift, value: draggingID)
                                        .animation(UNMotion.dragDisplace, value: appState.todoItems.map(\.id))
                                        .if(activeFilter == nil && !item.isDone && editingID == nil && !isDragged) { view in
                                            view.onDrag {
                                                startDrag(item)
                                            } preview: {
                                                dragPreview(for: item)
                                            }
                                        }
                                        .onDrop(
                                            of: [UTType.plainText],
                                            delegate: TodoDropDelegate(
                                                target: item,
                                                items: $state.todoItems,
                                                draggingID: $draggingID,
                                                onCommit: { commitDrag() }
                                            )
                                        )
                                }
                            }
                            .animation(UNMotion.listItem, value: appState.todoItems.map(\.id))
                            .padding(.bottom, 4)
                        }
                        .clipped()
                        .onChange(of: draggingID) { _, newVal in
                            if newVal == nil {
                                appState.dismissalLocks.remove(.dragDrop)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear {
                resetDanglingDragState()
            }
            .onChange(of: appState.activeModuleID) { _, newValue in
                guard newValue != "todoList" else { return }
                cancelDrag()
            }
            .onDisappear {
                cancelDrag()
            }
            .overlay {
                if showingAddCategory {
                    ZStack {
                        overlayScrim { dismissAddCategory() }
                        addCategoryCard
                            .padding(.horizontal, 24)
                            .transition(.scale(scale: 0.92).combined(with: .opacity))
                    }
                }
            }
            .animation(UNMotion.gentle, value: showingAddCategory)
        }
    }

    private func overlayScrim(onTap: @escaping () -> Void) -> some View {
        UNConstants.overlayScrim
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
    }

    private var filteredEmptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(UNConstants.textPlaceholder)
            Text("no tasks in this category")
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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var todoEmptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "checklist")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(UNConstants.textPlaceholder)
            Text("nothing here yet")
                .font(.system(size: 14))
                .foregroundStyle(UNConstants.textSecondary)
            Button {
                showAddInput = true
                isNewTaskFocused = true
                appState.dismissalLocks.insert(.activeEditing)
            } label: {
                Text("add your first task")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(UNConstants.textPrimary)
                    .padding(.horizontal, 12)
                    .frame(height: UNConstants.compactControlHeight)
                    .background(Capsule().fill(UNConstants.controlSurface))
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var todoSummaryPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .lastTextBaseline, spacing: 2) {
                    if allDone {
                        Image(systemName: "checkmark")
                            .font(.system(size: 40, weight: .black))
                            .foregroundStyle(UNConstants.successGreen)
                            .transition(.scale(scale: 0.8).combined(with: .opacity))
                    } else {
                        Text("\(completedCount)")
                            .font(.system(size: 44, weight: .black))
                            .foregroundStyle(UNConstants.textPrimary)
                            .contentTransition(.numericText())
                            .transition(.scale(scale: 0.8).combined(with: .opacity))
                        Text("/ \(max(totalCount, 1))")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(UNConstants.textTertiary)
                    }
                }
                .animation(UNMotion.expressive, value: allDone)

                Text(allDone ? "all clear" : "done today")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(UNConstants.textSecondary)
            }

            categoriesLegend

            Spacer(minLength: 0)
        }
        .padding(12)
        .background {
            RoundedRectangle(cornerRadius: UNConstants.tileCornerRadius, style: .continuous)
                .fill(UNConstants.insetSurface)
                .overlay {
                    if allDone {
                        RoundedRectangle(cornerRadius: UNConstants.tileCornerRadius, style: .continuous)
                            .fill(UNConstants.successGreen.opacity(0.04))
                    }
                }
        }
    }

    // MARK: - Categories Legend

    /// Legend rows: every category in the shared pool (so all are filterable),
    /// plus a gray uncategorised row when any todo lacks a category.
    private var legendRows: [TodoLegendRow] {
        var rows = appState.noteCategories.map { cat -> TodoLegendRow in
            let count = appState.todoItems.filter { $0.categoryID == cat.id }.count
            return TodoLegendRow(id: cat.id.uuidString, color: cat.color, name: cat.name,
                                 count: count, filter: .category(cat.id))
        }
        let unc = appState.todoItems.filter { appState.noteCategory(for: $0.categoryID) == nil }.count
        if unc > 0 {
            rows.append(TodoLegendRow(id: "uncategorised", color: uncategorisedColor,
                                      name: "Uncategorised", count: unc, filter: .uncategorised))
        }
        return rows
    }

    private var categoriesLegend: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text("CATEGORIES")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(UNConstants.textTertiary)
                    .tracking(0.4)
                Spacer()
                Button { openAddCategory(target: nil) } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(UNConstants.textSecondary)
                        .frame(width: 16, height: 16)
                        .background(Circle().fill(UNConstants.controlSurface))
                }
                .buttonStyle(.plain)
                .help("New category")
            }

            if legendRows.isEmpty {
                Text("no categories yet")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(UNConstants.textTertiary)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 3) {
                        ForEach(legendRows) { row in
                            legendRow(row)
                        }
                    }
                }
                .frame(maxHeight: 96)
            }
        }
    }

    private func legendRow(_ row: TodoLegendRow) -> some View {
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

    // MARK: - Add Category Card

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

    // MARK: - Category Actions

    private func openAddCategory(target: UUID?) {
        newCategoryName = ""
        addCategoryTargetID = target
        showingAddCategory = true
        appState.dismissalLocks.insert(.activeEditing)
    }

    private func dismissAddCategory() {
        showingAddCategory = false
        newCategoryName = ""
        addCategoryTargetID = nil
        appState.dismissalLocks.remove(.activeEditing)
    }

    private func confirmAddCategory() {
        let name = newCategoryName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let newID = appState.addNoteCategory(name: name)
        if let target = addCategoryTargetID {
            appState.setTodoCategory(target, to: newID)
        }
        dismissAddCategory()
    }

    // MARK: - Add Input Row

    private var addInputRow: some View {
        HStack(spacing: 8) {
            TextField("", text: $newTaskText)
                .textFieldStyle(.plain)
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(UNConstants.textPrimary)
                .focused($isNewTaskFocused)
                .onSubmit { confirmAdd() }
                .overlay(alignment: .leading) {
                    if newTaskText.isEmpty {
                        Text("New task…")
                            .font(.system(size: 14, weight: .regular))
                            .foregroundStyle(UNConstants.textPlaceholder)
                            .allowsHitTesting(false)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(UNConstants.insetSurface)
                )

            Button { confirmAdd() } label: {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(UNConstants.textPrimary)
                    .frame(width: UNConstants.hudButtonSize, height: UNConstants.hudButtonSize)
                    .background(
                        Circle()
                            .fill(UNConstants.controlSurface)
                    )
            }
            .buttonStyle(.plain)

            Button { cancelAdd() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(UNConstants.textSecondary)
                    .frame(width: UNConstants.hudButtonSize, height: UNConstants.hudButtonSize)
                    .background(
                        Circle()
                            .fill(UNConstants.insetSurface)
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .frame(minHeight: 45)
        .background(
            RoundedRectangle(cornerRadius: UNConstants.rowCornerRadius, style: .continuous)
                .fill(UNConstants.rowSurface)
        )
        .onAppear { isNewTaskFocused = true }
    }

    // MARK: - Live Row

    @ViewBuilder
    private func liveRow(_ item: TodoItem) -> some View {
        LiveTaskRowView(
            item: item,
            category: appState.noteCategory(for: item.categoryID),
            categories: appState.noteCategories,
            isEditing: editingID == item.id,
            editDraft: $editDraft,
            onToggle: { toggleTask(item.id) },
            onDelete: { deleteTask(item.id) },
            onEdit: {
                editingID = item.id
                editDraft = item.title
                appState.dismissalLocks.insert(.activeEditing)
            },
            onSaveEdit: { newTitle in
                saveEdit(id: item.id, title: newTitle)
            },
            onCancelEdit: {
                editingID = nil
                editDraft = ""
                appState.dismissalLocks.remove(.activeEditing)
            },
            onSetCategory: { appState.setTodoCategory(item.id, to: $0) },
            onNewCategory: { openAddCategory(target: item.id) }
        )
    }

    private func dragPreview(for item: TodoItem) -> some View {
        LiveTaskRowView(
            item: item,
            category: appState.noteCategory(for: item.categoryID),
            categories: appState.noteCategories,
            isEditing: false,
            editDraft: .constant(""),
            onToggle: {},
            onDelete: {},
            onEdit: {},
            onSaveEdit: { _ in },
            onCancelEdit: {},
            onSetCategory: { _ in },
            onNewCategory: {}
        )
        .frame(width: 520)
        .background(UNConstants.overlayScrim, in: RoundedRectangle(cornerRadius: UNConstants.rowCornerRadius, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: UNConstants.rowCornerRadius, style: .continuous))
    }

    private var dragInsertionRail: some View {
        HStack {
            Capsule()
                .fill(
                    LinearGradient(
                        colors: [
                            UNConstants.iconActiveTint.opacity(0.55),
                            UNConstants.iconActiveTint,
                            UNConstants.iconActiveTint.opacity(0.55)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(height: 3)
        }
        .padding(.horizontal, 14)
        .frame(height: 12)
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }

    // MARK: - Actions

    private func confirmAdd() {
        let text = newTaskText.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { cancelAdd(); return }
        withAnimation(UNMotion.expressive) {
            appState.todoItems.insert(TodoItem(title: text), at: 0)
        }
        newTaskText = ""
        showAddInput = false
        appState.dismissalLocks.remove(.activeEditing)
    }

    private func cancelAdd() {
        newTaskText = ""
        showAddInput = false
        appState.dismissalLocks.remove(.activeEditing)
    }

    private func deleteTask(_ id: UUID) {
        withAnimation(UNMotion.listItem) {
            appState.todoItems.removeAll { $0.id == id }
        }
    }

    private func saveEdit(id: UUID, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty, let idx = appState.todoItems.firstIndex(where: { $0.id == id }) {
            appState.todoItems[idx].title = trimmed
        }
        editingID = nil
        editDraft = ""
        appState.dismissalLocks.remove(.activeEditing)
    }

    private func finishDrag(commit: Bool) {
        guard draggingID != nil || dragOriginalItems != nil else { return }

        uninstallDragEndMonitors()

        if !commit, let originalItems = dragOriginalItems {
            withAnimation(UNMotion.dragDisplace) {
                appState.todoItems = originalItems
            }
        }

        withAnimation(UNMotion.dragLift) {
            draggingID = nil
        }

        dragOriginalItems = nil
        didCommitDrag = false
        appState.dismissalLocks.remove(.dragDrop)
    }

    private func startDrag(_ item: TodoItem) -> NSItemProvider {
        dragOriginalItems = appState.todoItems
        didCommitDrag = false
        draggingID = item.id
        appState.dismissalLocks.insert(.dragDrop)
        installDragEndMonitors()
        return NSItemProvider(object: item.id.uuidString as NSString)
    }

    private func commitDrag() {
        didCommitDrag = true
        finishDrag(commit: true)
    }

    private func cancelDrag() {
        finishDrag(commit: false)
    }

    private func resetDanglingDragState() {
        guard draggingID != nil || dragOriginalItems != nil else { return }
        cancelDrag()
    }

    private func installDragEndMonitors() {
        uninstallDragEndMonitors()

        localDragEndMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseUp, .rightMouseUp, .otherMouseUp, .keyDown]
        ) { event in
            if event.type == .keyDown, event.keyCode == 53 {
                scheduleDragCleanupFallback()
            } else if event.type == .leftMouseUp ||
                        event.type == .rightMouseUp ||
                        event.type == .otherMouseUp {
                scheduleDragCleanupFallback()
            }
            return event
        }

        globalDragEndMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseUp, .rightMouseUp, .otherMouseUp]
        ) { _ in
            scheduleDragCleanupFallback()
        }
    }

    private func uninstallDragEndMonitors() {
        if let localDragEndMonitor {
            NSEvent.removeMonitor(localDragEndMonitor)
            self.localDragEndMonitor = nil
        }
        if let globalDragEndMonitor {
            NSEvent.removeMonitor(globalDragEndMonitor)
            self.globalDragEndMonitor = nil
        }
    }

    private func scheduleDragCleanupFallback() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            guard draggingID != nil else { return }
            finishDrag(commit: didCommitDrag)
        }
    }

    /// Toggle done/undone, then re-sort so undone items always precede done items.
    /// Filter-based sort avoids SwiftUI animation glitches from simultaneous item
    /// mutation + positional move in the same animation block.
    private func toggleTask(_ id: UUID) {
        guard let idx = appState.todoItems.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(UNMotion.listItem) {
            appState.todoItems[idx].isDone.toggle()
            let undone = appState.todoItems.filter { !$0.isDone }
            let done   = appState.todoItems.filter {  $0.isDone }
            appState.todoItems = undone + done
        }
    }
}

// MARK: - Model

struct TodoItem: Identifiable, Codable, Equatable {
    let id: UUID
    var title: String
    var description: String?
    var isDone: Bool
    /// Optional category from the shared category pool (`AppState.noteCategories`).
    var categoryID: UUID?

    init(id: UUID = UUID(), title: String, description: String? = nil, isDone: Bool = false, categoryID: UUID? = nil) {
        self.id = id
        self.title = title
        self.description = description
        self.isDone = isDone
        self.categoryID = categoryID
    }
}

// MARK: - Filter / Legend Models

/// Active category filter for the todo list.
enum TodoFilter: Equatable {
    case category(UUID)
    case uncategorised
}

/// One row in the todo category legend.
struct TodoLegendRow: Identifiable {
    let id: String
    let color: Color
    let name: String
    let count: Int
    let filter: TodoFilter
}

// MARK: - Drop Delegate (drag-to-reorder, undone items only)

private struct TodoDropDelegate: DropDelegate {
    let target: TodoItem
    @Binding var items: [TodoItem]
    @Binding var draggingID: UUID?
    let onCommit: () -> Void

    func dropUpdated(info: DropInfo) -> DropProposal? {
        return DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        onCommit()
        return true
    }

    func dropEntered(info: DropInfo) {
        guard
            let id   = draggingID,
            id      != target.id,
            !target.isDone,
            let from = items.firstIndex(where: { $0.id == id }),
            let to   = items.firstIndex(where: { $0.id == target.id }),
            !items[from].isDone
        else { return }

        withAnimation(UNMotion.dragDisplace) {
            items.move(
                fromOffsets: IndexSet(integer: from),
                toOffset: to > from ? to + 1 : to
            )
        }
    }
}

// MARK: - Conditional Modifier

private extension View {
    @ViewBuilder
    func `if`<Content: View>(_ condition: Bool, transform: (Self) -> Content) -> some View {
        if condition { transform(self) } else { self }
    }
}

// MARK: - Live Task Row View

private struct LiveTaskRowView: View {
    let item: TodoItem
    let category: NoteCategory?
    let categories: [NoteCategory]
    let isEditing: Bool
    @Binding var editDraft: String
    let onToggle: () -> Void
    let onDelete: () -> Void
    let onEdit: () -> Void
    let onSaveEdit: (String) -> Void
    let onCancelEdit: () -> Void
    let onSetCategory: (UUID?) -> Void
    let onNewCategory: () -> Void

    @State private var isHovering = false
    @State private var isConfirmingDelete = false
    @State private var checkPulse = false
    @FocusState private var isEditFocused: Bool

    var body: some View {
        HStack(spacing: 12) {
            // Checkbox — toggles done/undone
            Button(action: toggleWithPulse) {
                if item.isDone {
                    ZStack {
                        Circle()
                            .fill(UNConstants.successGreen)
                            .frame(width: 20, height: 20)
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Color.white)
                    }
                } else {
                    Circle()
                        .strokeBorder(Color.white.opacity(0.3), lineWidth: 1)
                        .frame(width: 20, height: 20)
                }
            }
            .buttonStyle(.plain)
            .scaleEffect(checkPulse ? 1.22 : 1.0)
            .animation(UNMotion.tap, value: checkPulse)

            // Inline edit field or task title
            if isEditing {
                TextField("", text: $editDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(UNConstants.textPrimary)
                    .focused($isEditFocused)
                    .onSubmit { onSaveEdit(editDraft) }
                    .frame(maxWidth: .infinity)
            } else {
                HStack(spacing: 6) {
                    Text(item.title)
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(item.isDone ? UNConstants.textMuted : UNConstants.textPrimary)
                        .strikethrough(item.isDone, color: Color.white.opacity(0.3))
                        .lineLimit(1)
                    if let category {
                        categoryChip(category)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Trailing: confirm (editing) | action buttons + drag handle (hovering) | passive state
            if isEditing {
                Button { onSaveEdit(editDraft) } label: {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(UNConstants.textPrimary)
                        .frame(width: 28, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.white.opacity(0.08))
                        )
                }
                .buttonStyle(.plain)
            } else if isHovering {
                HStack(spacing: 4) {
                    Button(action: onEdit) {
                        Image(systemName: "pencil")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.white.opacity(0.40))
                            .frame(width: 26, height: 26)
                    }
                    .buttonStyle(.plain)

                    // Category reassignment from the shared pool (+ inline creator)
                    Menu {
                        Button {
                            onSetCategory(nil)
                        } label: {
                            Label("None", systemImage: item.categoryID == nil ? "checkmark" : "")
                        }
                        if !categories.isEmpty {
                            Divider()
                            ForEach(categories) { cat in
                                Button {
                                    onSetCategory(cat.id)
                                } label: {
                                    Label(cat.name, systemImage: cat.id == item.categoryID ? "checkmark" : "")
                                }
                            }
                        }
                        Divider()
                        Button {
                            onNewCategory()
                        } label: {
                            Label("New category…", systemImage: "plus")
                        }
                    } label: {
                        Image(systemName: "tag")
                            .font(.system(size: 12))
                            .foregroundStyle(category?.color ?? Color.white.opacity(0.40))
                            .frame(width: 26, height: 26)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()

                    Button(action: confirmOrDelete) {
                        Image(systemName: isConfirmingDelete ? "trash.fill" : "trash")
                            .font(.system(size: 12))
                            .foregroundStyle(UNConstants.destructiveRed)
                            .frame(width: 26, height: 26)
                            .background(
                                Circle()
                                    .fill(isConfirmingDelete ? UNConstants.selectedSurface : Color.clear)
                            )
                            .scaleEffect(isConfirmingDelete ? 1.12 : 1.0)
                    }
                    .buttonStyle(.plain)

                    // Drag handle — visible for undone items, signals draggability
                    if !item.isDone {
                        Image(systemName: "line.3.horizontal")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.9))
                            .frame(width: 22, height: 26)
                    }
                }
                .transition(.opacity)
            } else {
                // Passive state: drag handle for undone, dash for done
                if !item.isDone {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.4))
                        .frame(width: 22, height: 26)
                } else {
                    Text("—")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.35))
                }
            }
        }
        .padding(12)
        .frame(minHeight: 45)
        .background(
            RoundedRectangle(cornerRadius: UNConstants.rowCornerRadius, style: .continuous)
                .fill(isEditing ? UNConstants.raisedSurface : (isHovering ? UNConstants.rowHoverSurface : UNConstants.rowSurface))
        )
        .contentShape(Rectangle())
        // Tap the row (outside buttons) → toggle done/undone
        .onTapGesture {
            guard !isEditing else { return }
            toggleWithPulse()
        }
        .onHover { h in withAnimation(UNMotion.hover) { isHovering = h } }
        .onChange(of: isEditing) { _, editing in
            if editing {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    isEditFocused = true
                }
            } else {
                isEditFocused = false
            }
        }
    }

    private func categoryChip(_ category: NoteCategory) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(category.color)
                .frame(width: 5, height: 5)
            Text(category.name.uppercased())
                .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(category.color.opacity(0.9))
                .tracking(0.4)
                .lineLimit(1)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Capsule().fill(category.color.opacity(0.14)))
    }

    private func toggleWithPulse() {
        if !item.isDone {
            withAnimation(UNMotion.tap) { checkPulse = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                withAnimation(UNMotion.tap) { checkPulse = false }
            }
        }
        onToggle()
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
}
