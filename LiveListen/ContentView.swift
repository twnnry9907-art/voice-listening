import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var listener: LiveListener

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button(action: listener.toggle) {
                        Label(buttonTitle, systemImage: listener.state == .stopped ? "ear" : "stop.fill")
                            .font(.title2.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(listener.state == .stopped ? .accentColor : .red)

                    ProgressView(value: listener.level)
                        .accessibilityLabel("Microphone level")

                    if let message = listener.message {
                        Text(message).foregroundStyle(.orange)
                    }
                } footer: {
                    Text("Put the iPhone near the person and wear your earbuds. Start with a low volume.")
                }

                Section("Audio route") {
                    LabeledContent("Microphone", value: listener.inputName)
                    LabeledContent("Listening on", value: listener.outputName)
                    if let latency = listener.latencyMs {
                        LabeledContent("Estimated delay", value: "\(latency) ms")
                    }
                }

                Section {
                    Picker("Microphone", selection: $listener.selectedMicrophone) {
                        Text("Automatic").tag(String?.none)
                        ForEach(listener.microphones, id: \.self) { Text($0).tag(String?.some($0)) }
                    }
                    Toggle("Isolate voices", isOn: $listener.isolateVoice)
                    VStack(alignment: .leading) {
                        Text("Background reduction: \(Int(listener.noiseReduction * 100))%")
                        Slider(value: $listener.noiseReduction, in: 0...1)
                            .accessibilityLabel("Background reduction")
                    }
                    Toggle("Enhance speech clarity", isOn: $listener.enhanceVoice)
                } header: {
                    Text("Focus on one person")
                } footer: {
                    Text(focusHelp)
                }

                Section("Volume boost") {
                    VStack(alignment: .leading) {
                        Text("\(Int(listener.gain)) dB")
                        Slider(value: $listener.gain, in: -20...20, step: 1)
                            .accessibilityLabel("Volume boost")
                    }
                }
            }
            .navigationTitle("Live Listen")
        }
    }

    private var buttonTitle: String {
        switch listener.state {
        case .stopped: "Start listening"
        case .starting: "Starting…"
        case .listening: "Stop"
        }
    }

    private var focusHelp: String {
        var text = "Choose the microphone that faces the person. More microphones appear after the first start."
        if listener.isDirectional { text += " Directional pickup is on." }
        if listener.isolationMissing { text += " Voice isolation is not available on this device." }
        return text
    }
}
