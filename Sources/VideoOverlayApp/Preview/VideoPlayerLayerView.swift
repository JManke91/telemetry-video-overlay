import AVFoundation
import SwiftUI

/// Hostet einen `AVPlayerLayer` in SwiftUI. Bewusst kein `VideoPlayer`:
/// Der Layer liefert reines Bild ohne eigene Transport-Steuerung, sodass das
/// Telemetrie-Overlay sauber darüber liegen kann.
struct VideoPlayerLayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> PlayerLayerNSView {
        let view = PlayerLayerNSView()
        view.playerLayer.player = player
        return view
    }

    func updateNSView(_ nsView: PlayerLayerNSView, context: Context) {
        nsView.playerLayer.player = player
    }
}

/// `NSView`, dessen Backing-Layer ein `AVPlayerLayer` ist.
final class PlayerLayerNSView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) wird nicht verwendet") }

    override func makeBackingLayer() -> CALayer {
        let layer = AVPlayerLayer()
        layer.videoGravity = .resizeAspect
        return layer
    }

    var playerLayer: AVPlayerLayer {
        // Sicher: Der Backing-Layer ist immer der oben erzeugte AVPlayerLayer.
        layer as! AVPlayerLayer
    }
}
