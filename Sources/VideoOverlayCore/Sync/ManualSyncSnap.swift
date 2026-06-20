import Foundation

/// Geführter Manuell-Abgleich — der **Snap-Kern** (Phase 9.7b,
/// `docs/AUTOSYNC.md`/`docs/PLAN.md`).
///
/// Für kurze, eventarme Clips liefert keine automatische Methode einen
/// verlässlichen Lock (`SyncVoteFusion` → `.manual`). Der Industriestandard
/// (RaceRender/DashWare/Telemetry Overlay) ist dann **kein Versagen, sondern
/// bewusste Eskalation**: Der Nutzer zieht ein sichtbares **Video-Event**
/// (Stopp/Anfahren) auf das passende **Telemetrie-Event** — die GPS-Pause —, und
/// das System **rastet** auf deren Mitte ein.
///
/// Dieses Modul ist der reine, deterministische Kern dieser Geste (voll
/// unit-testbar): gegeben die Video-Zeit unter dem Abspielkopf, der aktuell
/// wirkende Offset und die `.pause`-Intervalle (in **Telemetrie-Zeit**), liefert
/// es den Offset, der die dem Abspielkopf **nächste** Pause exakt darunter legt.
/// Konvention durchweg `telemetrieZeit = videoTime + offset`.
public enum ManualSyncSnap {

    /// Berechnet den Snap-Offset, der die dem Abspielkopf nächstgelegene GPS-Pause
    /// mittig unter den Abspielkopf legt.
    ///
    /// - Parameters:
    ///   - playheadVideoTime: Video-Zeit (s) unter dem Abspielkopf — das sichtbare
    ///     Event, auf das ausgerichtet wird.
    ///   - currentOffset: aktuell wirkender Gesamt-Offset (während des Ziehens).
    ///     Bestimmt, **welche** Pause am Abspielkopf die nächste ist.
    ///   - pauses: `.pause`-Intervalle in **Telemetrie-Zeit**.
    ///   - maxDistance: Snap nur, wenn die nächste Pausenmitte in Telemetrie-Zeit
    ///     höchstens so weit (s) vom Abspielkopf entfernt ist. Default: ohne Grenze.
    /// - Returns: der einrastende Offset, oder `nil`, wenn keine Pause vorliegt
    ///   bzw. die nächste außerhalb von `maxDistance` liegt (→ der freie Drag-Offset
    ///   bleibt bestehen).
    public static func snappedOffset(
        playheadVideoTime: TimeInterval,
        currentOffset: TimeInterval,
        pauses: [ClosedRange<TimeInterval>],
        maxDistance: TimeInterval = .greatestFiniteMagnitude
    ) -> TimeInterval? {
        guard !pauses.isEmpty else { return nil }
        // Telemetrie-Zeit, die beim aktuellen Offset unter dem Abspielkopf liegt.
        let playheadTelemetry = playheadVideoTime + currentOffset
        // Pause mit der dem Abspielkopf nächsten Mitte (Telemetrie-Zeit).
        guard let nearest = pauses.min(by: {
            abs(center($0) - playheadTelemetry) < abs(center($1) - playheadTelemetry)
        }) else { return nil }
        let c = center(nearest)
        guard abs(c - playheadTelemetry) <= maxDistance else { return nil }
        // Offset so wählen, dass die Pausenmitte genau auf den Abspielkopf fällt:
        // telemetrieZeit(c) = playheadVideoTime + offset ⇒ offset = c − playheadVideoTime.
        return c - playheadVideoTime
    }

    /// Mitte eines Pausen-Intervalls (Telemetrie-Zeit).
    private static func center(_ range: ClosedRange<TimeInterval>) -> TimeInterval {
        (range.lowerBound + range.upperBound) / 2
    }
}
