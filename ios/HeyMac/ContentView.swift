import SwiftUI

struct ContentView: View {
    @StateObject private var expressionManager = ExpressionManager()
    @StateObject private var assistant = AssistantViewModel()

    var body: some View {
        GeometryReader { geometry in
            let safeTop = geometry.safeAreaInsets.top
            let safeBottom = max(geometry.safeAreaInsets.bottom, 12)
            let safeLeading = geometry.safeAreaInsets.leading
            let safeTrailing = geometry.safeAreaInsets.trailing
            let showTranscript = !assistant.transcript.isEmpty
                && (assistant.state == .listening || assistant.state == .processing || assistant.isSessionActive)
            // Side panel + face shift only when there's a real question or a reply —
            // not for wake-word-only (transcript stays empty while the face animates).
            let showSidePanel = showTranscript || !assistant.response.isEmpty
            let face = faceSize(for: geometry.size)

            ZStack {
                Image("G4Background")
                    .resizable()
                    .scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .clipped()

                VStack(spacing: 0) {
                    HStack(alignment: .center, spacing: 10) {
                        statusChip
                        #if DEBUG
                        Text("Claude 4.5 Haiku")
                            .font(.caption2)
                            .foregroundColor(.white.opacity(0.7))
                        Text(assistant.speechSynthesizer.voiceDescription)
                            .font(.caption2)
                            .foregroundColor(
                                assistant.speechSynthesizer.lastError == nil
                                    ? .white.opacity(0.7)
                                    : .orange.opacity(0.95)
                            )
                            .lineLimit(1)
                        #endif
                        Spacer(minLength: 0)
                        muteButton
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 12)

                    Spacer(minLength: 0)

                    ZStack {
                        faceView
                            .frame(width: face, height: face)
                            .blendMode(.screen)
                            .accessibilityLabel("Hey Mac face")
                            .offset(x: showSidePanel ? -geometry.size.width * 0.22 : 0)

                        if showSidePanel {
                            HStack(spacing: 0) {
                                Spacer(minLength: 0)
                                dialogueSidePanel(
                                    showTranscript: showTranscript,
                                    maxHeight: min(geometry.size.height * 0.42, 320)
                                )
                                    .frame(width: min(geometry.size.width * 0.6, 300))
                                    .padding(.trailing, 56)
                                    .offset(x: -geometry.size.width * 0.08)
                            }
                            .transition(.opacity.combined(with: .move(edge: .trailing)))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .animation(.easeInOut(duration: 0.35), value: showSidePanel)

                    Spacer(minLength: 0)

                    if let error = assistant.error {
                        Text(error)
                            .font(.caption)
                            .foregroundColor(.white)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.red.opacity(0.8))
                            .cornerRadius(8)
                            .padding(.horizontal, 24)
                            .padding(.bottom, 8)
                    }
                }
                .padding(.top, safeTop)
                .padding(.bottom, safeBottom)
                .padding(.leading, safeLeading)
                .padding(.trailing, safeTrailing)
            }
        }
        .ignoresSafeArea()
        .statusBar(hidden: true)
        .onAppear {
            assistant.expressionManager = expressionManager
            Task { await assistant.startContinuousListening() }
        }
    }

    private func dialogueSidePanel(showTranscript: Bool, maxHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if showTranscript {
                Text(assistant.transcript)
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
                            .font(.callout)
                            .foregroundColor(.black.opacity(0.85))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id("responseEnd")
                    }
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
            Image(faceAssetName)
                .resizable()
                .scaledToFit()
        }
    }

    private var faceAssetName: String {
        switch expressionManager.currentState {
        case .questioning:
            return "QuestioningFace"
        case .smiley, .neutral:
            return "SmileyFace"
        }
    }

    private func faceSize(for size: CGSize) -> CGFloat {
        min(size.width, size.height) * 0.7
    }

    private var statusChip: some View {
        HStack(spacing: 8) {
            Image(systemName: assistant.isMuted ? "mic.slash.fill" : assistant.state.iconName)
                .font(.system(size: 14))
            Text(assistant.isMuted ? "Muted" : assistant.state.displayText)
                .font(.caption)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.55))
        .foregroundColor(.white)
        .cornerRadius(20)
    }

    private var muteButton: some View {
        Button {
            Task { await assistant.toggleMute() }
        } label: {
            Image(systemName: assistant.isMuted ? "mic.slash.fill" : "mic.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 48, height: 48)
                .background(
                    Circle()
                        .fill(assistant.isMuted ? Color.red.opacity(0.85) : Color.black.opacity(0.55))
                )
        }
        .accessibilityLabel(assistant.isMuted ? "Unmute microphone" : "Mute microphone")
        .disabled(!assistant.hasAPIKey && assistant.isMuted)
    }
}

#Preview {
    ContentView()
}
