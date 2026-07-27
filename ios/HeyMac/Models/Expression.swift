import Foundation

/// Represents an animation asset
struct Animation: Codable, Identifiable {
    let name: String
    let type: AnimationType
    let duration: Double
    let fps: Int
    let frameCount: Int
    let videoPath: String
    let framesPath: String
    
    // Type-specific properties
    let state: String?
    let fromState: String?
    let toState: String?
    let returnsTo: String?
    
    var id: String { name }
    
    enum CodingKeys: String, CodingKey {
        case name, type, duration, fps
        case frameCount = "frame_count"
        case videoPath = "video_path"
        case framesPath = "frames_path"
        case state
        case fromState = "from_state"
        case toState = "to_state"
        case returnsTo = "returns_to"
    }
}

/// Type of animation
enum AnimationType: String, Codable {
    case idleLoop = "idle_loop"
    case transition = "transition"
    case oneshot = "oneshot"
}

/// Animations manifest structure
struct AnimationsManifest: Codable {
    let metadata: Metadata
    let states: [String]
    let animations: [Animation]
    
    struct Metadata: Codable {
        let generated: String
        let resolution: String
        let fps: Int
        let format: String
    }
}

/// Expression state
enum ExpressionState: String, CaseIterable {
    case neutral
    case smiley
    case questioning
    
    var displayName: String {
        switch self {
        case .neutral: return "Neutral"
        case .smiley: return "Smiley"
        case .questioning: return "Questioning"
        }
    }
}
