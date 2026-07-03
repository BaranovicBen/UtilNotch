import SwiftUI

/// Network utility module — live throughput, reachability, latency, interface and
/// IP details, with a mirrored usage graph. Upload/download colors are customizable
/// in Settings → Colors → Network.
struct NetworkModule: UtilityModule {
    let id = "network"
    let name = "Network"
    let icon = "network"
    let contentTint = UNConstants.networkContentTint
    var isEnabled: Bool = true

    func makeMainView() -> AnyView {
        AnyView(NetworkModuleView())
    }
}
