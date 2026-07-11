import SwiftUI

/// System Overview module — live battery, CPU/GPU load, storage and machine
/// identity for the Mac this app is running on. All data comes from
/// `SystemOverviewStore`; the view is presentation only.
struct SystemOverviewModule: UtilityModule {
    let id = "systemOverview"
    let name = "System Overview"
    let icon = "gauge.with.dots.needle.67percent"
    var isEnabled: Bool = true

    func makeMainView() -> AnyView {
        AnyView(SystemOverviewModuleView())
    }
}
