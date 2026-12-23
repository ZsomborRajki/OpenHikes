import OpenHikesData
import SwiftUI

/// Apple Maps' mode bar: the four modes as one segmented control, icons only.
/// Each segment is a `Label`, so that it is *spoken* by its word while it is
/// *drawn* by its symbol.
///
/// Reads only the chosen mode, so a route arriving does not rebuild it.
struct TrailTravelModePicker: View {
    let maker: TrailDraftController

    var body: some View {
        Picker("Travel Mode", selection: selection) {
            ForEach(TrailTravelMode.allCases, id: \.self) { mode in
                Label(mode.label, systemImage: mode.symbolName)
                    .labelStyle(.iconOnly)
                    .tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityIdentifier("trail-draft-mode")
        .sensoryFeedback(.selection, trigger: maker.draft.travelMode)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
    }

    private var selection: Binding<TrailTravelMode> {
        Binding(
            get: { maker.draft.travelMode },
            set: { maker.setTravelMode($0) }
        )
    }
}
