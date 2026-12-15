import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @Environment(LiveActivityManager.self) private var liveActivities
    @Environment(\.dismiss) private var dismiss
    @AppStorage("apiBaseURL") private var apiBaseURL = ""

    var body: some View {
        @Bindable var appState = appState
        NavigationStack {
            Form {
                Section {
                    Toggle("Puck drop alerts", isOn: $appState.puckDropAlerts)
                    Toggle("Goal alerts", isOn: $appState.goalAlerts)
                    Toggle("Close game alerts", isOn: $appState.closeGameAlerts)
                    Toggle("Overtime alerts", isOn: $appState.overtimeAlerts)
                    Toggle("Final score alerts", isOn: $appState.finalAlerts)
                    Toggle("Auto-start Live Activities", isOn: $appState.autoStartLiveActivities)
                } header: {
                    Text("My Teams")
                } footer: {
                    Text("Alerts and Live Activities are sent for teams you follow. A close game is tied or within one goal late in the 3rd period. Live Activities show the score on your Lock Screen and in the Dynamic Island.")
                }

                if !liveActivities.areActivitiesEnabled {
                    Section {
                        Label("Live Activities are off. Turn them on in Settings → Barnburner.", systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                    }
                }

                Section {
                    TextField("http://127.0.0.1:8080", text: $apiBaseURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Server")
                } footer: {
                    Text("Leave blank to use the default. Using: \(APIClient.configuredBaseURL.absoluteString)")
                }

                Section("Sources") {
                    LabeledContent("Scores & stats", value: "SportsEngine (MSHSL)")
                    LabeledContent("News", value: "Follow The Puck, Let's Play Hockey, Legacy Hockey")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}
