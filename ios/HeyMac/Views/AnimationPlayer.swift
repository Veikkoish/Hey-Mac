import SwiftUI
import AVFoundation

/// Video player view for displaying facial animations
struct AnimationPlayer: View {
    let videoURL: URL?
    let looping: Bool
    
    init(videoURL: URL?, looping: Bool = true) {
        self.videoURL = videoURL
        self.looping = looping
    }
    
    var body: some View {
        PlayerContainer(videoURL: videoURL, looping: looping)
    }
}

private struct PlayerContainer: UIViewRepresentable {
    let videoURL: URL?
    let looping: Bool
    
    func makeUIView(context: Context) -> PlayerContainerView {
        PlayerContainerView()
    }
    
    func updateUIView(_ uiView: PlayerContainerView, context: Context) {
        uiView.configure(url: videoURL, looping: looping)
    }
    
    static func dismantleUIView(_ uiView: PlayerContainerView, coordinator: ()) {
        uiView.tearDown()
    }
}

final class PlayerContainerView: UIView {
    private var player: AVPlayer?
    private var playerLayer: AVPlayerLayer?
    private var endObserver: NSObjectProtocol?
    private var currentURL: URL?
    private var looping = true
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func layoutSubviews() {
        super.layoutSubviews()
        playerLayer?.frame = bounds
    }
    
    func configure(url: URL?, looping: Bool) {
        self.looping = looping
        guard currentURL != url else { return }
        currentURL = url
        tearDown(keepURL: true)
        
        guard let url else { return }
        
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspectFill
        layer.frame = bounds
        self.layer.addSublayer(layer)
        
        self.player = player
        self.playerLayer = layer
        
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            if self.looping {
                self.player?.seek(to: .zero)
                self.player?.play()
            }
        }
        
        player.play()
    }
    
    func tearDown(keepURL: Bool = false) {
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        player?.pause()
        playerLayer?.removeFromSuperlayer()
        player = nil
        playerLayer = nil
        if !keepURL {
            currentURL = nil
        }
    }
    
    deinit {
        tearDown()
    }
}

#Preview {
    AnimationPlayer(videoURL: nil)
        .frame(width: 400, height: 300)
}
