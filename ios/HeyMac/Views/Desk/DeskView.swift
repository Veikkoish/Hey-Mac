import SwiftUI

struct DeskView: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.openURL) private var openURL
    /// Mute and Settings, after a tap beside the face.
    @State private var showsControls = false
    @State private var hideControls: Task<Void, Never>?
    @AppStorage("conversations") private var conversations = 0
    /// A countdown the user tapped.
    @State private var chosenTimer: String?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var care = ScreenCare()
    @Environment(\.dynamicTypeSize) private var textSize
    @StateObject private var assistant: AssistantViewModel

    init(app: AppModel) {
        _assistant = StateObject(wrappedValue: AssistantViewModel(settings: app.settings, link: app.link, abilities: app.abilities))
    }

    var body: some View {
        GeometryReader { geometry in
            let showTranscript = !assistant.transcript.isEmpty
                && (assistant.state == .listening
                    || assistant.state == .processing
                    || assistant.state == .searching
                    || assistant.isSessionActive)
            // Side panel + face shift only when there's a real question or a reply —
            // not for wake-word-only (transcript stays empty while the face animates).
            let timer = chosenTimer.flatMap { name in assistant.countdowns[name].map { (name, $0) } }
            let showSidePanel = assistant.finished.first != nil || assistant.approval != nil || timer != nil
                || showTranscript || !assistant.response.isEmpty || assistant.error != nil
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
                            .offset(care.drift)
                            .animation(reduceMotion ? nil : .easeInOut(duration: 6), value: care.drift)
                            .simultaneousGesture(muteHold)
                            .offset(x: showSidePanel ? -(panelWidth + 16) / 2 : 0)
                        if let alarm = assistant.finished.first {
                            AlarmPanel(alarm: alarm, assistant: assistant).deskShade().frame(width: panelWidth).offset(x: (diameter + 16) / 2)
                        } else if let request = assistant.approval {
                            ApprovalPanel(request: request, deadline: assistant.approvalDeadline, decide: assistant.decide).deskShade()
                                .frame(width: panelWidth).offset(x: (diameter + 16) / 2)
                        } else if let timer {
                            TimerPanel(name: timer.0, deadline: timer.1) { cancel in
                                chosenTimer = nil
                                if cancel { Task { await assistant.cancelTimer(timer.0) } }
                            }
                            .deskShade()
                            .frame(width: panelWidth).offset(x: (diameter + 16) / 2)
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
                    CountdownStrip(deadlines: assistant.countdowns) { chosenTimer = chosenTimer == $0 ? nil : $0 }
                }
                if assistant.isMuted {
                    HStack(spacing: 12) {
                        Button("Muted · Tap to unmute") { Task { if assistant.isMuted { await assistant.toggleMute() } } }
                            .accessibilityIdentifier("unmute")
                        if settings.layout == .shell {
                            Button("Settings") { assistant.open(.settings) }.accessibilityIdentifier("settingsButton")
                        }
                    }
                    .buttonStyle(DeskPill())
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
                        .padding(.trailing, settings.layout == .stand ? 130 : 0)
                        .tint(Launch.has("store") ? .clear : nil)
                }
                #endif
            }
            .overlay(alignment: .trailing) {
                if settings.layout == .stand || (showsControls && !showSidePanel && !assistant.isMuted) { controls }
            }
            .overlay(alignment: .bottom) {
                if let activity = assistant.activity, teaches || settings.layout == .stand, assistant.countdowns.isEmpty {
                    caption(activity).accessibilityIdentifier("activity")
                } else if teaches && !showSidePanel && !assistant.isMuted && !assistant.isSessionActive && assistant.countdowns.isEmpty {
                    caption("Say “Hey Mac” or tap the face" + (settings.layout == .shell ? ". Tap beside it for settings." : ".")).accessibilityIdentifier("hint")
                }
            }
            .padding(DeskStage<EmptyView>.inset(geometry.size, settings.layout))
            .overlay { if assistant.sheet != nil { sheet(geometry.size) } }
        }
        .background {
            // Keep the full-screen hold target separate from the face's tap
            // target, even when the face is the only accessible control.
            Color.clear
                .contentShape(Rectangle())
                .gesture(muteHold)
                .simultaneousGesture(cancelTap)
                .simultaneousGesture(TapGesture().onEnded { if !assistant.isAwaitingCommand { reveal() } })
                .accessibilityHidden(true)
        }
        .ignoresSafeArea()
        #if DEBUG
        .opacity(Launch.scenario == "background" ? 0 : 1)
        #endif
        .persistentSystemOverlays(.hidden)
        .background {
            Image(decorative: "G4Background")
                .resizable()
                .scaledToFill()
                .ignoresSafeArea()
        }
        .overlay { Color.black.opacity(care.isDim ? 0.45 : 0).ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
            .animation(.easeInOut(duration: care.isDim ? 2 : 0.3), value: care.isDim) }
        .statusBar(hidden: true)
        .onChange(of: scenePhase) { _, phase in
            assistant.visibility(phase)
        }
        .onChange(of: careState, initial: true) { _, state in care.update(resting: state.resting, visible: state.visible, hours: state.hours) }
        .onDisappear { care.update(resting: false, visible: false, hours: nil) }
        .onAppear {
            Task { await assistant.startContinuousListening() }
        }
        .onDisappear { assistant.shutDown() }
        .onChange(of: assistant.isSessionActive) { _, active in if !active && conversations < 3 { conversations += 1 } }
        // System alerts take their button color from here.
        .preferredColorScheme(assistant.sheet == nil ? .dark : .light)
    }

    private struct CareState: Equatable { let resting, visible: Bool; let hours: NightHours? }
    private var careState: CareState {
        let isCalm = assistant.expression == .smile && !assistant.isSessionActive
            && (assistant.state == .idle || assistant.state == .wakeListening)
        let isClear = assistant.sheet == nil && assistant.finished.isEmpty && assistant.approval == nil && (assistant.error == nil || assistant.error == assistant.missedAlarm) && !showsControls && chosenTimer == nil
        return CareState(resting: isCalm && isClear, visible: scenePhase == .active, hours: settings.nightHours)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.headline).foregroundStyle(.white).padding(.horizontal, 16).padding(.vertical, 8)
            .background(.black.opacity(0.42), in: Capsule())
    }

    /// The first three conversations come with a reminder of how to start one and
    /// what each face means. After that the shell shows only the face.
    private var teaches: Bool {
        #if DEBUG
        if Launch.scenario != nil { return false }
        #endif
        return conversations < 3
    }

    private func reveal() {
        guard !assistant.isMuted else { return }
        showsControls.toggle()
        hideControls?.cancel()
        guard showsControls else { return }
        hideControls = Task {
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { showsControls = false }
        }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            Button("Settings") { showsControls = false; assistant.open(.settings) }.accessibilityIdentifier("settingsButton")
            if settings.layout == .stand { Spacer() }
            if !assistant.isMuted {
                Button("Mute") { showsControls = false; Task { if !assistant.isMuted { await assistant.toggleMute() } } }.accessibilityIdentifier("muteButton")
            }
        }
        .buttonStyle(DeskPill())
        .padding(.bottom, settings.layout == .shell ? 40 : 0)
    }

    /// Covers the face. In the shell it stays inside the opening.
    private func sheet(_ size: CGSize) -> some View {
        let shell = settings.layout == .shell
        return ZStack {
            Image(decorative: "G4Background").resizable().scaledToFill().frame(width: size.width, height: size.height).clipped().overlay(.black.opacity(0.3))
            Group {
                if assistant.sheet == .pairing {
                    DeskPairing(cancel: close, done: close).foregroundStyle(.white)
                } else {
                    DeskSettings(start: assistant.sheet == .claude ? .claude : nil, assistant: assistant, close: close)
                        .clipShape(.rect(cornerRadius: shell ? 18 : 24)).environment(\.colorScheme, .light)
                }
            }
            .padding(DeskStage<EmptyView>.inset(size, settings.layout))
            if let alarm = assistant.finished.first {
                Color.black.opacity(0.6)
                AlarmPanel(alarm: alarm, assistant: assistant).frame(width: 340)
            }
        }
        .frame(width: size.width, height: size.height)
        .accessibilityAddTraits(.isModal)
    }

    private func close() { Task { await assistant.closeSheet() } }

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
            // At the largest sizes the answer needs all the room.
            if showTranscript, !textSize.isAccessibilitySize || (assistant.response.isEmpty && assistant.error == nil) {
                Text(assistant.transcript)
                    .accessibilityIdentifier("transcript")
                    .lineLimit(3)
                    .font(assistant.response.isEmpty ? .title3 : .body)
                    .foregroundColor(.black.opacity(0.9))
                    .padding(assistant.response.isEmpty ? 12 : 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.85))
                    .cornerRadius(assistant.response.isEmpty ? 12 : 10)
            }

            if let error = assistant.error {
                Text(error).font(.title3).foregroundStyle(.black.opacity(0.9))
                    .accessibilityIdentifier("error")
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white.opacity(0.9), in: .rect(cornerRadius: 12))
                    .onAppear { AccessibilityNotification.Announcement(error).post() }
            }
            if !assistant.response.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView {
                        Text(assistant.response)
                            .accessibilityIdentifier("response")
                            .font(.title3)
                            .foregroundColor(.black.opacity(0.9))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id("responseEnd")
                    }
                    .accessibilityIdentifier("replyScroll")
                    .padding(10)
                    .frame(maxHeight: maxHeight, alignment: .top)
                    .fixedSize(horizontal: false, vertical: true)
                    .background(Color.white.opacity(0.85))
                    .cornerRadius(12)
                    .onChange(of: assistant.response) { _, _ in
                        withAnimation(.easeOut(duration: 0.15)) {
                            proxy.scrollTo("responseEnd", anchor: .bottom)
                        }
                    }
                }
            }
            if let action = assistant.action, !assistant.response.isEmpty || assistant.error != nil {
                Button(action.title) {
                    switch action {
                    case .systemSettings: openURL(URL(string: UIApplication.openSettingsURLString)!)
                    case .addCredit: openURL(URL(string: "https://platform.claude.com/settings/billing")!)
                    default: Task { await assistant.perform(action) }
                    }
                }
                .buttonStyle(DeskButton(main: true)).accessibilityIdentifier("action")
            }
        }
    }

    private var faceView: some View {
        let resting = !assistant.isSessionActive && (assistant.state == .idle || assistant.state == .wakeListening)
        return ExpressiveFace(mouth: assistant.speechSynthesizer.mouth, pose: pose, idleAmount: resting && assistant.expression == .smile && !care.isHot ? 1 : 0)
            .animation(reduceMotion ? nil : .easeInOut(duration: assistant.expression == .wink ? 0.18 : 0.5), value: assistant.expression)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.5), value: resting)
    }

    private var pose: FacePose {
        #if DEBUG
        if Launch.scenario == "midpoint" { return FacePose.smile.blended(with: .questioning, 0.5) }
        if Launch.scenario == "thinking" { return .questioning }
        #endif
        return assistant.expression.pose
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
            Button("Settings") { assistant.open(.settings) }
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

extension AssistantViewModel.Action {
    var title: String {
        switch self {
        case .retry: "Try again"
        case .setUpClaude: "Set up Claude"
        case .updateKey: "Update key"
        case .addCredit: "Add credit"
        case .systemSettings: "Open iPhone Settings"
        case .askMicrophone: "Turn on"
        case .pair: "Pair iPhone"
        case .useArea: "Use my area"
        }
    }
}

/// Small capsule on the desktop, still 44 points tall.
struct DeskPill: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(.white)
            .padding(.horizontal, 18).frame(minWidth: 92, minHeight: 44)
            .background(.black.opacity(configuration.isPressed ? 0.6 : 0.42), in: Capsule())
    }
}

private struct AlarmPanel: View {
    let alarm: NamedTimers.Finished
    let assistant: AssistantViewModel
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(alarm.title).font(.title2.weight(.semibold)).foregroundStyle(.white).lineLimit(2)
                .accessibilityIdentifier("finished")
            HStack(spacing: 12) {
                Button("Stop") { Task { await assistant.answerTimer(repeatTimer: false) } }
                    .buttonStyle(DeskButton(main: true)).accessibilityIdentifier("dismissTimer")
                Button(alarm.isAlarm ? "Snooze" : "Repeat") { Task { await assistant.answerTimer(repeatTimer: true) } }
                    .buttonStyle(DeskButton()).accessibilityIdentifier("repeatTimer")
            }
            if !assistant.isMuted, !textSize.isAccessibilitySize { Text(alarm.isAlarm ? "Or say “I'm up” or “snooze”." : "Or say “stop” or “repeat”.").font(.body).foregroundStyle(.white) }
        }
    }
}

private struct ApprovalPanel: View {
    let request: BrainApproval
    let deadline: Date
    let decide: (Bool) -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Large text scrolls, so that both answers stay in view.
            ViewThatFits(in: .vertical) {
                question
                ScrollView { question }
            }
            .background(.white.opacity(0.9), in: .rect(cornerRadius: 12))
            HStack(spacing: 12) {
                Button(request.no) { decide(false) }.buttonStyle(DeskButton()).accessibilityIdentifier("decline")
                Button(request.yes) { decide(true) }.buttonStyle(DeskButton(main: true)).accessibilityIdentifier("allow-once")
            }
            if !textSize.isAccessibilitySize {
                Text("Tap to allow, or say “no”. Declines automatically in \(Text(timerInterval: Date()...max(Date(), deadline), countsDown: true)).")
                    .font(.callout.monospacedDigit()).foregroundStyle(.white)
            }
        }
    }

    private var question: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(request.title).font(.title3.weight(.semibold)).accessibilityIdentifier("approval")
            if !request.detail.isEmpty { Text(request.detail).font(.body) }
        }
        .foregroundStyle(.black.opacity(0.9)).padding(12).frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct TimerPanel: View {
    let name: String
    let deadline: Date
    let close: (_ cancel: Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(name.capitalized), \(Text(timerInterval: Date()...max(Date(), deadline), countsDown: true)) left")
                .font(.title2.weight(.semibold).monospacedDigit()).foregroundStyle(.white)
            HStack(spacing: 12) {
                Button("Cancel timer") { close(true) }.buttonStyle(DeskButton()).accessibilityIdentifier("cancelTimer")
                Button("Keep") { close(false) }.buttonStyle(DeskButton(main: true)).accessibilityIdentifier("keepTimer")
            }
        }
    }
}

private struct CountdownStrip: View {
    let deadlines: [String: Date]
    let choose: (String) -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let active = deadlines.sorted { $0.value < $1.value }
            HStack(spacing: 14) {
                ForEach(active.prefix(3), id: \.key) { name, date in
                    let seconds = max(0, Int(ceil(date.timeIntervalSince(context.date))))
                    let clock = String(format: "%02d:%02d", seconds / 60, seconds % 60)
                    Button("\(name.capitalized)  \(clock)") { choose(name) }
                        .buttonStyle(.plain).frame(minHeight: 44).contentShape(.rect)
                        .accessibilityHint("Shows how to cancel it")
                        .accessibilityIdentifier("countdown-" + name)
                }
                if active.count > 3 { Text("+\(active.count - 3)") }
            }
            .font((active.count == 1 ? Font.title : .title3).weight(.semibold).monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .background(.black.opacity(0.42), in: Capsule())
        }
    }
}
