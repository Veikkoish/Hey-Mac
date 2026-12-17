import Foundation
import Combine

/// Manages expression state and animation playback
@MainActor
class ExpressionManager: ObservableObject {
    @Published var currentState: ExpressionState = .smiley
    @Published var targetState: ExpressionState?
    @Published var currentAnimation: Animation?
    @Published var isTransitioning: Bool = false
    
    private var manifest: AnimationsManifest?
    private var animationsByName: [String: Animation] = [:]
    private var idleAnimations: [String: Animation] = [:]
    private var transitions: [(from: String, to: String, animation: Animation)] = []
    private var transitionTask: Task<Void, Never>?
    
    init() {
        loadManifest()
    }
    
    /// Load the animations manifest
    func loadManifest() {
        guard let url = Bundle.main.url(forResource: "animations_manifest", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let manifest = try? JSONDecoder().decode(AnimationsManifest.self, from: data) else {
            print("Failed to load animations manifest")
            return
        }
        
        self.manifest = manifest
        
        // Index animations
        for animation in manifest.animations {
            animationsByName[animation.name] = animation
            
            if animation.type == .idleLoop, let state = animation.state {
                idleAnimations[state] = animation
            } else if animation.type == .transition,
                      let from = animation.fromState,
                      let to = animation.toState {
                transitions.append((from: from, to: to, animation: animation))
            }
        }
        
        // Start with the default idle animation
        playIdleAnimation(for: currentState)
    }
    
    /// Request an expression change
    func requestExpression(_ newState: ExpressionState) {
        if isTransitioning {
            guard targetState != newState else { return }
        } else {
            guard newState != currentState else { return }
        }

        transitionTo(newState)
    }
    
    /// Transition to a new expression state
    private func transitionTo(_ newState: ExpressionState) {
        transitionTask?.cancel()

        // SwiftUI interpolates this pair in either direction, including mid-turn reversals.
        if currentState != .neutral && newState != .neutral {
            completeTransition(to: newState)
            return
        }

        // Find transition from the visual start state (current, or mid-flight origin).
        let fromState = currentState
        if let transitionAnim = findTransition(from: fromState.rawValue, to: newState.rawValue) {
            isTransitioning = true
            targetState = newState
            currentAnimation = transitionAnim

            let duration = transitionAnim.duration
            transitionTask = Task { @MainActor [weak self] in
                let nanos = UInt64(duration * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanos)
                guard !Task.isCancelled else { return }
                self?.completeTransition(to: newState)
            }
        } else {
            // No transition animation, jump directly
            completeTransition(to: newState)
        }
    }
    
    /// Complete a transition
    private func completeTransition(to newState: ExpressionState) {
        currentState = newState
        isTransitioning = false
        targetState = nil
        
        // Start idle animation for new state
        playIdleAnimation(for: newState)
    }
    
    /// Play idle animation for a state
    private func playIdleAnimation(for state: ExpressionState) {
        if let idleAnim = idleAnimations[state.rawValue] {
            currentAnimation = idleAnim
        } else {
            currentAnimation = nil
        }
    }
    
    /// Find a transition animation
    private func findTransition(from: String, to: String) -> Animation? {
        return transitions.first { $0.from == from && $0.to == to }?.animation
    }
    
    /// Get the video URL for current animation
    func getCurrentVideoURL() -> URL? {
        guard let animation = currentAnimation else { return nil }

        // videoPath is manifest-relative, e.g. "videos/transition_smiley_to_questioning.mp4".
        // The videos folder is bundled as a folder reference, so its structure is preserved.
        let path = animation.videoPath as NSString
        let directory = path.deletingLastPathComponent
        let file = path.lastPathComponent as NSString
        let name = file.deletingPathExtension
        let ext = file.pathExtension

        if let url = Bundle.main.url(forResource: name,
                                     withExtension: ext,
                                     subdirectory: directory.isEmpty ? nil : directory) {
            return url
        }

        // Fallback: folder reference sometimes lands at bundle root.
        return Bundle.main.url(forResource: name, withExtension: ext)
    }
}
