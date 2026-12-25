import HeadroomCore
import SwiftUI

struct ProcessorScreen: View {
    let model: AppModel
    @State private var showsAll = false
    /// A fixed number of rows. With a limit such as 1%, rows would come and go every two seconds.
    private let count = 8

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                if model.cpu != nil {
                    ProcessRows(
                        model: model, groups: showsAll ? model.groups : Array(model.groups.prefix(count)),
                        itemValue: { Format.percent($0.cpu) }, groupValue: { Format.percent($0.cpu) })
                    let hidden = model.groups.count - count
                    if hidden > 0 {
                        Button(showsAll ? "Show fewer" : "Show \(hidden) more") { showsAll.toggle() }
                            .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.tint).padding(12)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 14)
        }
    }
}
