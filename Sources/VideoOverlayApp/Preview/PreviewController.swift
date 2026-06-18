import AVFoundation
import Foundation
import Observation

/// Phase 3: Treibt die Live-Vorschau. Hält den `AVPlayer`, bietet Transport
/// (Play/Pause/Scrub) und meldet die laufende Wiedergabezeit über einen
/// Periodic Time Observer nach außen (→ `ProjectViewModel.previewTime`).
///
/// Bewusst getrennt vom `ProjectViewModel`: Der Player-Lebenszyklus hängt am
/// geladenen Video und wird beim Videowechsel neu aufgesetzt; das zentrale
/// Modell bleibt frei von AVFoundation-Zustand.
@Observable
@MainActor
final class PreviewController {
    let player = AVPlayer()

    /// Läuft die Wiedergabe gerade?
    private(set) var isPlaying = false
    /// Aktuelle Wiedergabezeit relativ zum Videostart (s).
    private(set) var currentTime: TimeInterval = 0
    /// Spieldauer des aktuellen Videos (s); aus den Video-Metadaten übernommen.
    private(set) var duration: TimeInterval = 0

    /// Wird bei jedem Time-Observer-Tick und bei jedem Seek aufgerufen.
    var onTimeChange: ((TimeInterval) -> Void)?

    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    /// URL des aktuell geladenen Videos (verhindert doppeltes Laden).
    @ObservationIgnored private var loadedURL: URL?

    // MARK: - Laden

    /// Lädt ein Video in den Player. `duration` kommt aus den bereits gelesenen
    /// Video-Metadaten, damit der Scrub-Bereich sofort ohne Async bereitsteht.
    func load(url: URL, duration: TimeInterval) {
        guard url != loadedURL else { return }
        teardownObservers()

        loadedURL = url
        self.duration = duration
        currentTime = 0
        isPlaying = false

        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        player.actionAtItemEnd = .pause

        addPeriodicObserver()
        addEndObserver(for: item)
        onTimeChange?(0)
    }

    // MARK: - Transport

    func play() {
        guard player.currentItem != nil else { return }
        // Am Ende angekommen → vor dem Abspielen an den Anfang springen.
        if currentTime >= duration - 0.05 { seek(to: 0) }
        player.play()
        isPlaying = true
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func togglePlayPause() {
        isPlaying ? pause() : play()
    }

    /// Springt frame-genau an `time` (für den Scrub-Slider). Aktualisiert
    /// `currentTime` sofort, damit das Overlay ohne Verzögerung mitläuft.
    func seek(to time: TimeInterval) {
        let clamped = max(0, min(time, duration))
        currentTime = clamped
        onTimeChange?(clamped)
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    // MARK: - Observer

    private func addPeriodicObserver() {
        // ~30 Hz: flüssig genug für die Overlay-Aktualisierung.
        let interval = CMTime(seconds: 1.0 / 30.0, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: interval, queue: .main
        ) { [weak self] time in
            guard let self else { return }
            MainActor.assumeIsolated {
                let seconds = CMTimeGetSeconds(time)
                guard seconds.isFinite else { return }
                self.currentTime = seconds
                self.onTimeChange?(seconds)
            }
        }
    }

    private func addEndObserver(for item: AVPlayerItem) {
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.isPlaying = false }
        }
    }

    private func teardownObservers() {
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
    }

    deinit {
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
    }
}
