import SwiftUI

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var expressionManager = ExpressionManager()
    @StateObject private var assistant = AssistantViewModel()

    var body: some View {
        GeometryReader { geometry in
            let showTranscript = !assistant.transcript.isEmpty
                && (assistant.state == .listening
                    || assistant.state == .processing
                    || assistant.state == .searching
                    || assistant.isSessionActive)
            // Side panel + face shift only when there's a real question or a reply —
            // not for wake-word-only (transcript stays empty while the face animates).
            let showSidePanel = assistant.finished.first != nil || showTranscript || !assistant.response.isEmpty
            // Disp-front.stl has a 123.6 × 59.2 mm opening. Leave additional
            // clearance for rounded corners, the notch and mounting tolerance.
            VStack(spacing: 6) {
                GeometryReader { area in
                    let panelWidth = min(area.size.width * 0.49, 340)
                    let available = area.size.width - (showSidePanel ? panelWidth + 16 : 0)
                    // The smile ends at about 80% of the square artwork. Trim the
                    // transparent space below it when placing the unmute button.
                    let scale = assistant.isMuted ? 0.84 : 1.0
                    let diameter = max(0, min(geometry.size.height * (assistant.isMuted ? 0.61 : 0.74),
                                              area.size.height / scale, available))
                    ZStack {
                        faceControl(diameter: diameter, height: diameter * scale)
                            .simultaneousGesture(muteHold)
                            .offset(x: showSidePanel ? -(panelWidth + 16) / 2 : 0)
                        if let alarm = assistant.finished.first {
                            VStack(spacing: 12) {
                                Text("\(alarm.name.capitalized) finished")
                                    .font(.title2.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(2)
                                    .accessibilityIdentifier("finished")
                                HStack(spacing: 12) {
                                    Button("Cancel") { Task { await assistant.answerTimer(repeatTimer: false) } }
                                        .tint(.black.opacity(0.44))
                                        .accessibilityIdentifier("dismissTimer")
                                    Button("Repeat") { Task { await assistant.answerTimer(repeatTimer: true) } }
                                        .accessibilityIdentifier("repeatTimer")
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.large)
                                .tint(.indigo)
                            }
                            .frame(width: panelWidth)
                            .offset(x: (diameter + 16) / 2)
                        } else if showSidePanel {
                            dialogueSidePanel(showTranscript: showTranscript,
                                              maxHeight: area.size.height * 0.58)
                                .frame(width: panelWidth)
                                .simultaneousGesture(muteHold)
                                .simultaneousGesture(cancelTap)
                                .offset(x: (diameter + 16) / 2)
                                .transition(.opacity)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .animation(reduceMotion ? nil : .easeInOut(duration: showSidePanel ? 0.35 : 0.75),
                               value: showSidePanel)
                }
                if !assistant.countdowns.isEmpty {
                    CountdownStrip(deadlines: assistant.countdowns)
                }
                if assistant.isMuted {
                    Button {
                        Task { if assistant.isMuted { await assistant.toggleMute() } }
                    } label: {
                        Text("Muted · Tap to unmute")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .frame(minHeight: 44)
                            .background(.black.opacity(0.35), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("unmute")
                }
                if let error = assistant.error {
                    Text(error)
                        .accessibilityIdentifier("error")
                        .font(.caption)
                        .foregroundColor(.white)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.red.opacity(0.8))
                        .cornerRadius(8)
                        .simultaneousGesture(muteHold)
                        .simultaneousGesture(cancelTap)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 8)
                }
            }
            .frame(maxHeight: assistant.isMuted ? geometry.size.height * 0.66 : .infinity)
            .padding(.top, assistant.isMuted ? 22 : 0)
            .frame(maxHeight: .infinity)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: assistant.isMuted)
            .overlay(alignment: .topLeading) {
                if assistant.showsCancellation {
                    Text("Chat canceled")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(.black.opacity(0.55), in: Capsule())
                        .accessibilityIdentifier("cancellation")
                        .allowsHitTesting(false)
                        .onAppear { AccessibilityNotification.Announcement("Chat canceled").post() }
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: assistant.showsCancellation)
            .overlay(alignment: .topTrailing) {
                #if DEBUG
                if assistant.isUITestFlow {
                    Button("Next") { Task { await assistant.advanceUITest() } }
                        .accessibilityIdentifier("advance")
                        .accessibilityValue(assistant.uiTestProgress)
                }
                #endif
            }
            .padding(.horizontal, geometry.size.width * 0.09)
            .padding(.vertical, geometry.size.height * 0.09)
        }
        .background {
            // Keep the full-screen hold target separate from the face's tap
            // target, even when the face is the only accessible control.
            Color.clear
                .contentShape(Rectangle())
                .gesture(muteHold)
                .simultaneousGesture(cancelTap)
                .accessibilityHidden(true)
        }
        .ignoresSafeArea()
        #if DEBUG
        .opacity(ProcessInfo.processInfo.environment["HEYMAC_UI_TEST"] == "background" ? 0 : 1)
        #endif
        .persistentSystemOverlays(.hidden)
        .background {
            Image("G4Background")
                .resizable()
                .scaledToFill()
                .ignoresSafeArea()
        }
        .statusBar(hidden: true)
        .onChange(of: scenePhase) { _, phase in
            assistant.timerVisibility(phase == .active)
        }
        .onAppear {
            assistant.expressionManager = expressionManager
            Task { await assistant.startContinuousListening() }
        }
    }

    private var cancelTap: some Gesture {
        TapGesture().onEnded {
            Task { await assistant.handleTap(onFace: false) }
        }
    }

    private var muteHold: some Gesture {
        LongPressGesture(minimumDuration: 2, maximumDistance: 28)
            .onEnded { _ in
                Task { if !assistant.isMuted { await assistant.toggleMute() } }
            }
    }

    private func dialogueSidePanel(showTranscript: Bool, maxHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if showTranscript {
                Text(assistant.transcript)
                    .accessibilityIdentifier("transcript")
                    .lineLimit(3)
                    .font(assistant.response.isEmpty ? .body : .caption)
                    .foregroundColor(.black.opacity(assistant.response.isEmpty ? 0.85 : 0.55))
                    .padding(assistant.response.isEmpty ? 12 : 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(assistant.response.isEmpty ? 0.72 : 0.55))
                    .cornerRadius(assistant.response.isEmpty ? 12 : 10)
            }

            if !assistant.response.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView {
                        Text(assistant.response)
                            .accessibilityIdentifier("response")
                            .font(.callout)
                            .foregroundColor(.black.opacity(0.85))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id("responseEnd")
                    }
                    .accessibilityIdentifier("replyScroll")
                    .padding(10)
                    .frame(maxHeight: maxHeight, alignment: .top)
                    .fixedSize(horizontal: false, vertical: true)
                    .background(Color.white.opacity(0.72))
                    .cornerRadius(12)
                    .onChange(of: assistant.response) { _, _ in
                        withAnimation(.easeOut(duration: 0.15)) {
                            proxy.scrollTo("responseEnd", anchor: .bottom)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var faceView: some View {
        if expressionManager.isTransitioning,
           let url = expressionManager.getCurrentVideoURL() {
            AnimationPlayer(videoURL: url, looping: false)
        } else {
            let resting = !assistant.isSessionActive && (assistant.state == .idle || assistant.state == .wakeListening)
            let thinking = expressionManager.currentState == .questioning
            let progress = expressionProgress(thinking: thinking)
            ExpressiveFace(mouth: assistant.speechSynthesizer.mouth, progress: progress, idleAmount: resting && progress == 0 ? 1 : 0)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.5), value: thinking)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.5), value: resting)
        }
    }

    private func expressionProgress(thinking: Bool) -> CGFloat {
        #if DEBUG
        if ProcessInfo.processInfo.environment["HEYMAC_UI_TEST"] == "midpoint" { return 0.5 }
        #endif
        return thinking ? 1 : 0
    }

    private func faceControl(diameter: CGFloat, height: CGFloat) -> some View {
        ZStack { faceView }
        .blendMode(.screen)
        .overlay {
            if assistant.isMuted { Headphones() }
        }
        .frame(width: diameter, height: diameter)
        .frame(height: height, alignment: .top)
        .contentShape(Rectangle())
        .onTapGesture { Task { await assistant.handleTap(onFace: true) } }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Hey Mac face")
        .accessibilityIdentifier("face")
        .accessibilityValue(assistant.isMuted ? "Muted" : assistant.state.displayText)
        .accessibilityHint(assistant.isMuted ? "Use the button below to unmute" :
            (assistant.isAwaitingCommand ? "Tap to cancel the chat." :
                "Tap to listen. Hold anywhere for two seconds to mute."))
        .accessibilityAction { Task { await assistant.handleTap(onFace: true) } }
        .accessibilityActions {
            if !assistant.isMuted {
                Button("Mute") { Task { await assistant.toggleMute() } }
            }
        }
    }
}

private struct Headphones: View {
    var body: some View {
        GeometryReader { geometry in
            let d = geometry.size.width
            // Eyes are centered at 244/600 of the artwork height.
            let cupY = 0.44 * d
            let band = Path { path in
                // Lift the shoulders above the brows without moving the cups.
                path.move(to: CGPoint(x: 0.09 * d, y: cupY))
                path.addCurve(to: CGPoint(x: 0.50 * d, y: 0.02 * d),
                              control1: CGPoint(x: 0.09 * d, y: 0.14 * d),
                              control2: CGPoint(x: 0.23 * d, y: 0.02 * d))
                path.addCurve(to: CGPoint(x: 0.91 * d, y: cupY),
                              control1: CGPoint(x: 0.77 * d, y: 0.02 * d),
                              control2: CGPoint(x: 0.91 * d, y: 0.14 * d))
            }
            band.stroke(.white, lineWidth: 0.038 * d)
            ForEach([0.09, 0.91], id: \.self) { x in
                Capsule()
                    .fill(.white)
                    .frame(width: d * 0.13, height: d * 0.27)
                    .overlay {
                        Capsule().fill(.blue.opacity(0.35))
                            .frame(width: d * 0.024, height: d * 0.14)
                    }
                    .position(x: x * d, y: cupY)
            }
        }
        .allowsHitTesting(false)
    }
}

#Preview {
    ContentView()
}

private struct CountdownStrip: View {
    let deadlines: [String: Date]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let active = deadlines.sorted { $0.value < $1.value }
            HStack(spacing: 14) {
                ForEach(active.prefix(3), id: \.key) { name, date in
                    let seconds = max(0, Int(ceil(date.timeIntervalSince(context.date))))
                    let clock = String(format: "%02d:%02d", seconds / 60, seconds % 60)
                    Text("\(name.capitalized)  \(clock)")
                        .accessibilityIdentifier("countdown-" + name)
                }
                if active.count > 3 { Text("+\(active.count - 3)") }
            }
            .font(.headline.monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            .background(.black.opacity(0.42), in: Capsule())
        }
    }
}
