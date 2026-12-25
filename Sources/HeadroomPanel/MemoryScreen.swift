import HeadroomCore
import SwiftUI

struct MemoryScreen: View {
    let model: AppModel
    @State private var showsSmall = false
    private let small: UInt64 = 100 << 20

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ProcessRows(
                    model: model, groups: model.groups.filter { showsSmall || $0.footprint >= small },
                    itemValue: { Format.memory($0.footprint) }, groupValue: { Format.memory($0.footprint) })
                let hidden = model.groups.count { $0.footprint < small }
                if hidden > 0 {
                    Button(showsSmall ? "Hide small ones" : "Show \(hidden) small ones") { showsSmall.toggle() }
                        .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.tint).padding(12)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 14)
        }
    }
}
