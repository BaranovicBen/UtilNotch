import SwiftUI
import ServiceManagement

/// Centralized app state — single source of truth for the shell.
/// Owns: active utility, enabled utilities, panel visibility, all settings.
/// Persists: todos, notes, module order, and key settings to local JSON via PersistenceManager.
@Observable
final class AppState {

    /// Shared instance — used by both SwiftUI scenes and AppDelegate
    static let shared = AppState()

    // MARK: - Init / Persistence

    private let defaults = UserDefaults.standard
    private let persistence = PersistenceManager.shared
    @ObservationIgnored private var todoCleanupTimer: Timer?

    private init() {
        // Load persisted data
        let savedTodos = persistence.load([TodoItem].self, key: .todos)
        let savedNotes = persistence.load([QuickNote].self, key: .notes)
        let savedCategories = persistence.load([NoteCategory].self, key: .noteCategories)
        let savedOrder = persistence.load([String].self, key: .moduleOrder)
        let savedSettings = persistence.load(PersistedSettings.self, key: .settings)

        // Apply per-module custom colors
        _moduleColors = persistence.load(ModuleColorConfig.self, key: .moduleColors) ?? .default

        // Apply todos
        _todoItems = savedTodos ?? []

        // Apply notes
        _quickNotes = savedNotes ?? []
        _noteCategories = savedCategories ?? []

        // Apply module order
        let defaultOrder = ["todoList", "clipboardHistory", "filesTray", "activeApps", "network", "calendar", "quickNotes", "musicControl", "systemOverview"]
        // Stale IDs from the removed File Converter / standalone Audio Visualizer slots are
        // dropped by validateActiveModule() (it filters IDs with no registered module).
        _enabledModuleIDs = savedOrder ?? defaultOrder

        // Apply settings
        if let s = savedSettings {
            _menuBarSummaryMode = TodoSummaryMode(rawValue: s.menuBarSummaryMode) ?? .counts
            _showHoverLabels = s.showHoverLabels
            _inactivityTimeout = s.inactivityTimeout
            _defaultModuleID = s.defaultModuleID
            _activeModuleID = s.activeModuleID
            _showMusicWaveform = s.showMusicWaveform
            _panelStyle = PanelStyle(rawValue: s.panelStyle ?? "") ?? .expandedPanel
            _deleteCompletedTodosEndOfDay = s.deleteCompletedTodosEndOfDay ?? false
            _lastTodoCleanupDay = s.lastTodoCleanupDay
            _showAmbientPill = s.showAmbientPill ?? true
        } else if let raw = defaults.string(forKey: "menuBarSummaryMode"),
                  let mode = TodoSummaryMode(rawValue: raw) {
            // Migrate from old UserDefaults
            _menuBarSummaryMode = mode
        }

        _launchAtLogin = Self.isLaunchAtLoginEnabled
        cleanupCompletedTodosIfNeeded()
        scheduleTodoCleanupTimer()
        validateActiveModule()
    }

    // MARK: - Panel State

    var isPanelVisible: Bool = false
    var panelPresentationRevision: Int = 0

    /// True when the cursor is inside the panel bounds (used to defer close while hovering within UI)
    var isPointerInsidePanel: Bool = false

    /// Composable lock set — modules insert/remove specific locks instead of toggling bool flags.
    var dismissalLocks: DismissalLock = []

    /// Whether the panel should resist auto-close right now (mouse-leave and inactivity).
    var shouldSuppressClose: Bool {
        isPointerInsidePanel || !dismissalLocks.isEmpty
    }

    /// Whether active work should block an explicit outside-click dismiss.
    /// `.activeEditing` does NOT block click-outside — clicking outside naturally unfocuses text fields.
    var shouldSuppressClickOutside: Bool {
        !dismissalLocks.subtracting(.activeEditing).isEmpty
    }

    // MARK: - Module State

    private var _activeModuleID: String = "todoList"
    /// Currently displayed module ID
    var activeModuleID: String {
        get { _activeModuleID }
        set { _activeModuleID = newValue; saveSettings() }
    }

    private var _enabledModuleIDs: [String] = ["todoList", "clipboardHistory", "filesTray", "activeApps", "network", "calendar", "quickNotes", "musicControl", "systemOverview"]
    /// Ordered list of enabled module IDs (also defines rail order)
    var enabledModuleIDs: [String] {
        get { _enabledModuleIDs }
        set { _enabledModuleIDs = newValue; persistence.save(newValue, key: .moduleOrder) }
    }

    // MARK: - Settings

    private var _showHoverLabels: Bool = true
    var showHoverLabels: Bool {
        get { _showHoverLabels }
        set { _showHoverLabels = newValue; saveSettings() }
    }

    private var _launchAtLogin: Bool = false
    var launchAtLogin: Bool {
        get { _launchAtLogin }
        set {
            do {
                if newValue {
                    if SMAppService.mainApp.status != .enabled {
                        try SMAppService.mainApp.register()
                    }
                } else if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                #if DEBUG
                print("Launch at login update failed: \(error)")
                #endif
            }
            _launchAtLogin = Self.isLaunchAtLoginEnabled
        }
    }

    var launchAtLoginStatusText: String {
        switch SMAppService.mainApp.status {
        case .enabled: return "Enabled"
        case .requiresApproval: return "Requires approval in System Settings"
        case .notRegistered: return "Off"
        case .notFound: return "Unavailable"
        @unknown default: return "Unknown"
        }
    }

    private var _inactivityTimeout: Double = 0
    var inactivityTimeout: Double {
        get { _inactivityTimeout }
        set { _inactivityTimeout = newValue; saveSettings() }
    }

    private var _defaultModuleID: String? = nil
    var defaultModuleID: String? {
        get { _defaultModuleID }
        set { _defaultModuleID = newValue; saveSettings() }
    }

    private var _menuBarSummaryMode: TodoSummaryMode = .counts
    var menuBarSummaryMode: TodoSummaryMode {
        get { _menuBarSummaryMode }
        set {
            _menuBarSummaryMode = newValue
            defaults.set(newValue.rawValue, forKey: "menuBarSummaryMode")
            saveSettings()
        }
    }

    private var _showMusicWaveform: Bool = true
    var showMusicWaveform: Bool {
        get { _showMusicWaveform }
        set { _showMusicWaveform = newValue; saveSettings() }
    }

    private var _panelStyle: PanelStyle = .expandedPanel
    /// The visual style used for the notch panel (persisted).
    var panelStyle: PanelStyle {
        get { _panelStyle }
        set { _panelStyle = newValue; saveSettings() }
    }

    private var _deleteCompletedTodosEndOfDay: Bool = false
    var deleteCompletedTodosEndOfDay: Bool {
        get { _deleteCompletedTodosEndOfDay }
        set {
            _deleteCompletedTodosEndOfDay = newValue
            cleanupCompletedTodosIfNeeded()
            scheduleTodoCleanupTimer()
            saveSettings()
        }
    }

    private var _lastTodoCleanupDay: String?

    private var _showAmbientPill: Bool = true
    var showAmbientPill: Bool {
        get { _showAmbientPill }
        set { _showAmbientPill = newValue; saveSettings() }
    }

    // MARK: - Todo State (shared for menu bar)

    private var _todoItems: [TodoItem] = []
    var todoItems: [TodoItem] {
        get { _todoItems }
        set { _todoItems = newValue; persistence.save(newValue, key: .todos) }
    }

    var nextPendingTask: String? {
        todoItems.first(where: { !$0.isDone })?.title
    }

    var completedCount: Int { todoItems.filter { $0.isDone }.count }
    var remainingCount: Int { todoItems.count - completedCount }

    /// Toggle a todo's done state, keeping undone items ahead of done ones.
    /// Shared by the module row and the menu-bar dropdown.
    func toggleTodo(_ id: UUID) {
        guard let idx = _todoItems.firstIndex(where: { $0.id == id }) else { return }
        var items = _todoItems
        items[idx].isDone.toggle()
        todoItems = items.filter { !$0.isDone } + items.filter { $0.isDone }
    }

    /// Assign (or clear, with nil) a todo's category from the shared category pool.
    func setTodoCategory(_ id: UUID, to categoryID: UUID?) {
        guard let idx = _todoItems.firstIndex(where: { $0.id == id }) else { return }
        var items = _todoItems
        items[idx].categoryID = categoryID
        todoItems = items
    }

    var commandShelfStatusText: String {
        var parts: [String] = ["local"]
        if let nextPendingTask, !nextPendingTask.isEmpty {
            parts.append("todo \(Self.truncatedStatus(nextPendingTask, limit: 22))")
        } else if remainingCount == 0, completedCount > 0 {
            parts.append("all clear")
        }
        if !quickNotes.isEmpty {
            parts.append("\(quickNotes.count) notes")
        }
        return parts.joined(separator: "  ·  ")
    }

    var ambientPillIcon: String {
        if let activity = highestPriorityLiveActivity {
            return activity.icon
        }
        switch activeModuleID {
        case "filesTray": return "tray"
        case "clipboardHistory": return "doc.on.clipboard"
        case "calendar": return "calendar"
        case "musicControl": return "music.note"
        case "activeApps": return "app.badge"
        default: return ModuleRegistry.module(for: activeModuleID)?.icon ?? "rectangle.expand.vertical"
        }
    }

    var ambientPillText: String {
        if let activity = highestPriorityLiveActivity {
            if let progress = activity.progress {
                return "\(activity.title) · \(Int(progress * 100))%"
            }
            return activity.title
        }
        let title = moduleTitle.isEmpty ? "urNotch" : moduleTitle
        let right = moduleFooterRight.trimmingCharacters(in: .whitespacesAndNewlines)
        let left = moduleFooterLeft.trimmingCharacters(in: .whitespacesAndNewlines)
        let detail = !right.isEmpty && right != "—" ? right : left
        guard !detail.isEmpty else { return title }
        return "\(title) · \(Self.truncatedStatus(detail.lowercased(), limit: 18))"
    }

    // MARK: - Module UI Metadata
    // Set by the active module view (via ModuleShellView) on appear/change.
    // Read by CanonicalShellView, which lives above the module-switching layer.
    // This is what allows the shell to be stable across module switches.

    /// Module title shown in the shell header (e.g. "Todo", not "Todo List")
    var moduleTitle: String = ""

    /// Footer left text — dynamic (e.g. "3 REMAINING") — updated on appear and on change
    var moduleFooterLeft: String = ""

    /// Footer right text — dynamic
    var moduleFooterRight: String = ""

    /// Incremented each time the module action button changes.
    /// CanonicalShellView observes this to know when to re-read the builder.
    var moduleActionButtonRevision: Int = 0

    /// Non-observable store for the current module's header action button builder.
    /// Access via moduleActionButtonBuilder; trigger a re-render by bumping moduleActionButtonRevision.
    @ObservationIgnored
    private let _moduleActionButtonStore = _ModuleActionButtonStore()

    /// The current module's action button factory closure, or nil if the module has none.
    var moduleActionButtonBuilder: (() -> AnyView)? {
        _moduleActionButtonStore.build
    }

    /// Call from a module view's onAppear to register its header action button.
    /// Pass nil if the module has no action button.
    func setModuleActionButton(_ build: (() -> AnyView)?) {
        _moduleActionButtonStore.build = build
        moduleActionButtonRevision &+= 1
    }

    // MARK: - Quick Notes / Shared Drop Payloads

    private var _quickNotes: [QuickNote] = []
    var quickNotes: [QuickNote] {
        get { _quickNotes }
        set { _quickNotes = newValue; persistence.save(newValue, key: .notes) }
    }

    /// User-defined Quick Notes categories (name + color). Empty by default.
    private var _noteCategories: [NoteCategory] = []
    var noteCategories: [NoteCategory] {
        get { _noteCategories }
        set { _noteCategories = newValue; persistence.save(newValue, key: .noteCategories) }
    }

    /// Look up a category by id (nil id or missing → nil = uncategorised).
    func noteCategory(for id: UUID?) -> NoteCategory? {
        guard let id else { return nil }
        return _noteCategories.first { $0.id == id }
    }

    /// Add a new category with an automatically assigned unused color.
    /// Returns the new category's id so callers can immediately assign it.
    @discardableResult
    func addNoteCategory(name: String) -> UUID {
        let (r, g, b) = Self.randomUnusedNoteCategoryColor(existing: _noteCategories)
        let category = NoteCategory(name: name, red: r, green: g, blue: b)
        noteCategories.append(category)
        return category.id
    }

    private static let noteCategoryPalette: [(Double, Double, Double)] = [
        (0.04, 0.52, 1.00), // blue
        (0.20, 0.78, 0.35), // green
        (1.00, 0.62, 0.04), // amber
        (0.69, 0.32, 0.87), // purple
        (1.00, 0.22, 0.37), // red
        (0.00, 0.78, 0.75), // teal
        (0.93, 0.33, 0.73), // pink
        (0.56, 0.58, 1.00), // indigo
        (0.84, 0.55, 0.25), // bronze
        (0.40, 0.80, 0.95), // cyan
        (0.74, 0.86, 0.24), // lime
        (0.95, 0.45, 0.30)  // coral
    ]

    private static func randomUnusedNoteCategoryColor(existing: [NoteCategory]) -> (Double, Double, Double) {
        let used = Set(existing.map { noteCategoryColorKey($0.red, $0.green, $0.blue) })
        let unusedPalette = noteCategoryPalette.filter { !used.contains(noteCategoryColorKey($0.0, $0.1, $0.2)) }

        if let color = unusedPalette.randomElement() {
            return color
        }

        for _ in 0..<40 {
            let color = Color(
                hue: Double.random(in: 0..<1),
                saturation: Double.random(in: 0.52...0.72),
                brightness: Double.random(in: 0.78...0.95)
            ).rgbComponents
            if !used.contains(noteCategoryColorKey(color.0, color.1, color.2)) {
                return color
            }
        }

        return noteCategoryPalette.randomElement() ?? (0.04, 0.52, 1.00)
    }

    private static func noteCategoryColorKey(_ red: Double, _ green: Double, _ blue: Double) -> String {
        let r = Int((red * 255).rounded())
        let g = Int((green * 255).rounded())
        let b = Int((blue * 255).rounded())
        return "\(r)-\(g)-\(b)"
    }

    /// Delete a category and reassign every note AND todo using it to uncategorised.
    /// Categories are a shared pool, so both modules must be cleaned up.
    func deleteNoteCategory(_ id: UUID) {
        noteCategories.removeAll { $0.id == id }

        var notes = _quickNotes
        var notesChanged = false
        for i in notes.indices where notes[i].categoryID == id {
            notes[i].categoryID = nil
            notesChanged = true
        }
        if notesChanged { quickNotes = notes }

        var todos = _todoItems
        var todosChanged = false
        for i in todos.indices where todos[i].categoryID == id {
            todos[i].categoryID = nil
            todosChanged = true
        }
        if todosChanged { todoItems = todos }
    }

    /// User-customized per-module colors (music glow/accent, visualizer zones, module accents).
    private var _moduleColors: ModuleColorConfig = .default
    var moduleColors: ModuleColorConfig {
        get { _moduleColors }
        set { _moduleColors = newValue; persistence.save(newValue, key: .moduleColors) }
    }

    /// URLs captured by FileDragReceiverZone when files are dropped at the notch before
    /// the Files Tray panel finishes opening. FilesTrayModuleView drains this on appear/change.
    var pendingTrayURLs: [URL] = []

    /// True while the user is actively dragging files over the notch/panel.
    /// Drives FileDropChoiceView — the Files Tray drop surface shown in place of
    /// the active module during the drag session.
    var isExternalFileDrag: Bool = false

    /// The module that was active before the external drag started.
    /// Restored if the drag is cancelled without a drop.
    var preDragModuleID: String? = nil

    var liveActivities: [LiveActivity] = []

    var highestPriorityLiveActivity: LiveActivity? {
        liveActivities
            .sorted {
                if $0.priority != $1.priority { return $0.priority > $1.priority }
                return $0.timestamp > $1.timestamp
            }
            .first
    }

    // MARK: - Helpers

    func togglePanel() {
        if isPanelVisible {
            forceHidePanel()
        } else {
            showPanel()
        }
    }

    func showPanel() {
        let wasVisible = isPanelVisible
        isPanelVisible = true
        if !wasVisible {
            panelPresentationRevision &+= 1
        }
    }

    func hidePanel() {
        guard !shouldSuppressClose else {
            return
        }
        isPanelVisible = false
        dismissalLocks.remove(.activeEditing)
        isPointerInsidePanel = false
        isExternalFileDrag = false
        preDragModuleID = nil
    }

    /// Force-hide even when interacting (e.g. user pressed Escape or hotkey).
    func forceHidePanel() {
        isPanelVisible = false
        dismissalLocks = []
        isPointerInsidePanel = false
        isExternalFileDrag = false
        preDragModuleID = nil
    }

    /// Select a module; only if it's enabled. Clears activeEditing lock.
    func selectModule(_ id: String) {
        guard enabledModuleIDs.contains(id) else { return }
        if _activeModuleID != id {
            dismissalLocks.remove(.activeEditing)
        }
        _activeModuleID = id
        saveSettings()
    }

    func beginExternalFileDrag() {
        if preDragModuleID == nil {
            preDragModuleID = activeModuleID
        }
        isExternalFileDrag = true
        dismissalLocks.insert(.externalDragDrop)
        showPanel()
    }

    func finishExternalFileDrag(selecting moduleID: String? = nil) {
        isExternalFileDrag = false
        preDragModuleID = nil
        dismissalLocks.remove(.dragDrop)
        dismissalLocks.remove(.externalDragDrop)
        if let moduleID {
            selectModule(moduleID)
        }
    }

    func cancelExternalFileDrag(restorePreviousModule: Bool = true) {
        isExternalFileDrag = false
        dismissalLocks.remove(.dragDrop)
        dismissalLocks.remove(.externalDragDrop)
        if restorePreviousModule, let preDragModuleID {
            selectModule(preDragModuleID)
        }
        preDragModuleID = nil
    }

    /// Ensure activeModuleID is still valid after enable/disable changes
    func validateActiveModule() {
        _enabledModuleIDs = _enabledModuleIDs.filter { ModuleRegistry.module(for: $0) != nil }

        if _enabledModuleIDs.isEmpty {
            _enabledModuleIDs = ["todoList", "clipboardHistory", "filesTray", "activeApps", "network", "calendar", "quickNotes", "musicControl", "systemOverview"]
        }

        if let defaultModuleID,
           !enabledModuleIDs.contains(defaultModuleID) || ModuleRegistry.module(for: defaultModuleID) == nil {
            _defaultModuleID = nil
        }

        if !enabledModuleIDs.contains(activeModuleID) || ModuleRegistry.module(for: activeModuleID) == nil {
            activeModuleID = defaultModuleID ?? enabledModuleIDs.first ?? "todoList"
        }
    }

    func summaryTextForMenuBar() -> String {
        menuBarSummaryMode.render(done: completedCount, remaining: remainingCount, next: nextPendingTask)
    }

    private static var isLaunchAtLoginEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    private static func truncatedStatus(_ value: String, limit: Int) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        return "\(trimmed.prefix(max(limit - 1, 1)))…"
    }

    private func cleanupCompletedTodosIfNeeded(now: Date = Date()) {
        guard _deleteCompletedTodosEndOfDay else { return }

        let today = Self.todoCleanupDayString(for: now)
        guard _lastTodoCleanupDay != today else { return }

        if _lastTodoCleanupDay != nil {
            _todoItems.removeAll { $0.isDone }
            persistence.save(_todoItems, key: .todos)
        }

        _lastTodoCleanupDay = today
        saveSettings()
    }

    private func scheduleTodoCleanupTimer() {
        todoCleanupTimer?.invalidate()
        todoCleanupTimer = nil
        guard _deleteCompletedTodosEndOfDay else { return }

        let calendar = Calendar.current
        let nextMidnight = calendar.nextDate(
            after: Date(),
            matching: DateComponents(hour: 0, minute: 0, second: 1),
            matchingPolicy: .nextTime
        ) ?? Date().addingTimeInterval(24 * 60 * 60)

        let timer = Timer(fire: nextMidnight, interval: 0, repeats: false) { _ in
            AppState.shared.cleanupCompletedTodosIfNeeded()
            AppState.shared.scheduleTodoCleanupTimer()
        }
        todoCleanupTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private static func todoCleanupDayString(for date: Date) -> String {
        let components = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return "\(components.year ?? 0)-\(components.month ?? 0)-\(components.day ?? 0)"
    }

    // MARK: - Settings Persistence

    private func saveSettings() {
        let snapshot = PersistedSettings(
            menuBarSummaryMode: _menuBarSummaryMode.rawValue,
            showHoverLabels: _showHoverLabels,
            inactivityTimeout: _inactivityTimeout,
            defaultModuleID: _defaultModuleID,
            activeModuleID: _activeModuleID,
            showMusicWaveform: _showMusicWaveform,
            panelStyle: _panelStyle.rawValue,
            deleteCompletedTodosEndOfDay: _deleteCompletedTodosEndOfDay,
            lastTodoCleanupDay: _lastTodoCleanupDay,
            showAmbientPill: _showAmbientPill
        )
        persistence.save(snapshot, key: .settings)
    }
}

// MARK: - Internal helper (module action button store)

/// Reference-type store for the current module's action button builder.
/// Stored outside @Observable tracking so the closure is not diffed by the observation system.
/// CanonicalShellView triggers re-reads via AppState.moduleActionButtonRevision instead.
private final class _ModuleActionButtonStore {
    var build: (() -> AnyView)?
}

// MARK: - Dismissal Lock

/// Composable OptionSet controlling when the panel should resist being dismissed.
/// Insert/remove specific locks from modules; the panel only auto-closes when the set is empty.
struct DismissalLock: OptionSet {
    let rawValue: Int

    /// A drag-and-drop session is targeting the panel.
    static let dragDrop      = DismissalLock(rawValue: 1 << 0)
    /// A system or custom picker (color, file, date) is open in a module.
    static let pickerOpen    = DismissalLock(rawValue: 1 << 1)
    /// A long-running task is in progress (e.g. file conversion).
    static let activeConvert = DismissalLock(rawValue: 1 << 2)
    /// A text field inside a module has focus / the user is typing.
    /// NOTE: does NOT block click-outside — clicking outside naturally unfocuses the field.
    static let activeEditing = DismissalLock(rawValue: 1 << 3)
    /// A drag or gesture within module UI (list reorder, scroll momentum, etc.).
    static let moduleGesture = DismissalLock(rawValue: 1 << 4)
    /// A file drag has entered the notch trigger strip (panel is opening, file in transit).
    static let externalDragDrop = DismissalLock(rawValue: 1 << 5)
}

// MARK: - Models / Settings

enum TodoSummaryMode: String, CaseIterable, Identifiable {
    case counts
    case countsWithNext
    case remainingWithNext
    case doneWithNext
    case nextOnly

    var id: String { rawValue }
    var label: String {
        switch self {
        case .counts: return "✓ 2  ○ 4"
        case .countsWithNext: return "✓ 2  ○ 4  |  Next"
        case .remainingWithNext: return "○ 4  |  Next"
        case .doneWithNext: return "✓ 2  |  Next"
        case .nextOnly: return "Next task"
        }
    }

    func render(done: Int, remaining: Int, next: String?) -> String {
        let truncated = next?.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextText: String? = {
            guard let truncated, !truncated.isEmpty else { return nil }
            let limit = 36
            if truncated.count > limit {
                let prefix = truncated.prefix(limit - 1)
                return "\(prefix)…"
            }
            return truncated
        }()
        switch self {
        case .counts:
            return "✓ \(done)  ○ \(remaining)"
        case .countsWithNext:
            if let nextText { return "✓ \(done)  ○ \(remaining)  |  \(nextText)" }
            return "✓ \(done)  ○ \(remaining)"
        case .remainingWithNext:
            if let nextText { return "○ \(remaining)  |  \(nextText)" }
            return remaining > 0 ? "○ \(remaining)" : "Idle"
        case .doneWithNext:
            if let nextText { return "✓ \(done)  |  \(nextText)" }
            return "✓ \(done)"
        case .nextOnly:
            if let nextText { return nextText }
            return remaining > 0 ? "Next task" : "All clear"
        }
    }
}

// MARK: - Panel Style

enum PanelStyle: String, CaseIterable, Identifiable {
    case expandedPanel = "expandedPanel"
    case dynamicIsland = "dynamicIsland"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .expandedPanel: return "Expanded Panel"
        case .dynamicIsland: return "Dynamic Island"
        }
    }
}

struct LiveActivity: Identifiable, Codable, Equatable {
    let id: UUID
    var title: String
    var subtitle: String
    var icon: String
    var progress: Double?
    var priority: Int
    var timestamp: Date
    var destinationModuleID: String

    init(
        id: UUID = UUID(),
        title: String,
        subtitle: String,
        icon: String,
        progress: Double? = nil,
        priority: Int = 0,
        timestamp: Date = Date(),
        destinationModuleID: String
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.progress = progress
        self.priority = priority
        self.timestamp = timestamp
        self.destinationModuleID = destinationModuleID
    }
}

struct QuickNote: Identifiable, Codable, Equatable {
    let id: UUID
    var title: String
    var body: String
    var createdAt: Date
    var isPinned: Bool
    /// Assigned category id, or nil for uncategorised.
    var categoryID: UUID?

    init(id: UUID = UUID(), title: String, body: String, createdAt: Date = .init(), isPinned: Bool = false, categoryID: UUID? = nil) {
        self.id = id
        self.title = title
        self.body = body
        self.createdAt = createdAt
        self.isPinned = isPinned
        self.categoryID = categoryID
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, body, createdAt, isPinned, categoryID
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        body = try container.decode(String.self, forKey: .body)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        categoryID = try container.decodeIfPresent(UUID.self, forKey: .categoryID)
    }
}

/// A user-defined Quick Notes category — a name plus an sRGB color.
/// Color is stored as raw components so it round-trips through Codable.
struct NoteCategory: Identifiable, Codable, Equatable, Hashable {
    let id: UUID
    var name: String
    var red: Double
    var green: Double
    var blue: Double

    var color: Color { Color(red: red, green: green, blue: blue) }

    init(id: UUID = UUID(), name: String, red: Double, green: Double, blue: Double) {
        self.id = id
        self.name = name
        self.red = red
        self.green = green
        self.blue = blue
    }
}

extension Color {
    /// sRGB components (0...1) for persistence. Falls back to mid-gray if conversion fails.
    var rgbComponents: (Double, Double, Double) {
        guard let srgb = NSColor(self).usingColorSpace(.sRGB) else { return (0.5, 0.5, 0.5) }
        return (Double(srgb.redComponent), Double(srgb.greenComponent), Double(srgb.blueComponent))
    }
}
