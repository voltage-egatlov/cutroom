import AVKit
import SwiftUI

/// AVPlayerView in SwiftUI. `controls: false` hides the built-in controls (the cut player draws its own).
struct PlayerLayerView: NSViewRepresentable {
    let player: AVPlayer
    var controls = false

    func makeNSView(context: Context) -> AVPlayerView {
        let v = AVPlayerView()
        v.player = player
        v.controlsStyle = controls ? .inline : .none
        v.videoGravity = .resizeAspect
        v.showsFullScreenToggleButton = controls
        return v
    }

    func updateNSView(_ v: AVPlayerView, context: Context) {
        if v.player !== player { v.player = player }
    }
}
