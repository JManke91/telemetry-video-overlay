# Release-Anleitung — VideoOverlay (Developer ID + Notarisierung)

Ziel: aus der App ein **signiertes, notarisiertes `.app`-Bundle** machen, das auf
fremden Macs per Doppelklick ohne Gatekeeper-Warnung startet. Vertriebskanal:
**Developer ID + Notarisierung** (Direktvertrieb), **nicht** der Mac App Store —
daher **kein App-Sandbox** und keine Provisioning-Profile nötig.

Das meiste ist automatisiert (`scripts/build-release.sh`). Diese Datei beschreibt
die **einmaligen Voraussetzungen** (Zertifikat + Notar-Zugangsdaten) und die
**laufende Nutzung**.

> Voraussetzung: kostenpflichtige Mitgliedschaft im **Apple Developer Program**
> (99 €/Jahr). Developer-ID-Zertifikate gibt es nur dort.

---

## 1. Developer-ID-Application-Zertifikat erstellen (einmalig)

Es gibt zwei Wege. **Weg A (Xcode)** ist am einfachsten.

### Weg A — über Xcode (empfohlen)
1. Xcode → **Settings… → Accounts**.
2. Mit deiner Apple-ID anmelden (falls noch nicht geschehen) → links dein Team
   auswählen.
3. Button **Manage Certificates…**.
4. Unten links **+** → **Developer ID Application** wählen.
5. Xcode erzeugt das Zertifikat samt privatem Schlüssel und legt beides in den
   Schlüsselbund. Fertig.

> Hinweis: Developer-ID-Zertifikate darf nur der **Account Holder** des Teams
> erstellen. Bei einem Einzelaccount (Individual) bist du das automatisch.

### Weg B — über das Developer-Portal (falls Weg A nicht geht)
1. **Keychain Access** → Menü *Certificate Assistant* →
   *Request a Certificate From a Certificate Authority…*
   - eigene E-Mail eintragen, **„Saved to disk"** wählen → `CertificateSigningRequest.certSigningRequest` speichern.
2. <https://developer.apple.com/account/resources/certificates/list> → **+**.
3. Unter *Software* **„Developer ID Application"** wählen → *Continue*.
4. Die eben erzeugte CSR-Datei hochladen → Zertifikat erzeugen → **Download**.
5. Die heruntergeladene `.cer` doppelklicken → landet im Schlüsselbund (zusammen
   mit dem privaten Schlüssel aus Schritt 1).

### Prüfen
```bash
security find-identity -v -p codesigning | grep "Developer ID Application"
```
Erwartete Zeile (Beispiel):
```
1) ABC123…  "Developer ID Application: Julian Manke (XXXXXXXXXX)"
```
Der 10-stellige Code in Klammern ist deine **Team-ID** — das Release-Skript liest
sie automatisch aus dieser Zeile.

---

## 2. Notar-Zugangsdaten speichern (einmalig)

Der Apple Notary Service braucht Login-Daten. Empfohlen: **App-spezifisches
Passwort** (am einfachsten).

1. App-spezifisches Passwort erzeugen: <https://appleid.apple.com> → Anmelden →
   *App-Specific Passwords* → **+** → Name z. B. „notarytool" → Passwort kopieren
   (Format `abcd-efgh-ijkl-mnop`).
2. Als wiederverwendbares Schlüsselbund-Profil ablegen:
   ```bash
   xcrun notarytool store-credentials "VideoOverlay-Notary" \
     --apple-id "deine-apple-id@example.com" \
     --team-id "XXXXXXXXXX" \
     --password "abcd-efgh-ijkl-mnop"
   ```
   `XXXXXXXXXX` = Team-ID aus Schritt 1. Der Profilname `VideoOverlay-Notary` ist
   der Default des Skripts (sonst `NOTARY_PROFILE=…` setzen).

> Alternative: App-Store-Connect-**API-Key** (`--key`, `--key-id`, `--issuer`) —
> für CI sinnvoll, hier aber unnötig.

Prüfen:
```bash
xcrun notarytool history --keychain-profile "VideoOverlay-Notary"
```

---

## 3. Release bauen, notarisieren, stapeln

Alles in einem Schritt:
```bash
./scripts/build-release.sh
```
Das Skript:
1. erzeugt `VideoOverlay.xcodeproj` aus `project.yml` (XcodeGen),
2. archiviert **Release** mit Developer-ID-Signatur + Hardened Runtime + sicherem
   Timestamp,
3. exportiert `dist/export/VideoOverlay.app`,
4. prüft die Signatur (`codesign --verify --deep --strict`),
5. zippt und reicht bei der Notary ein (`notarytool submit --wait`, dauert i. d. R.
   1–5 min),
6. heftet das Ticket an (`stapler staple`) und prüft Gatekeeper (`spctl`),
7. legt das verteilbare **`dist/VideoOverlay.zip`** an.

Nur signieren ohne Notarisierung (schneller lokaler Test):
```bash
SKIP_NOTARIZE=1 ./scripts/build-release.sh
```

> Wichtig: An ein **`.zip` kann man kein Ticket stapeln** — deshalb stapelt das
> Skript an die `.app` und zippt erst danach neu für den Versand. (Bei späterem
> DMG-Vertrieb stattdessen das DMG stapeln.)

### Wenn die Notarisierung fehlschlägt
Protokoll der letzten Einreichung holen:
```bash
xcrun notarytool log <submission-id> --keychain-profile "VideoOverlay-Notary"
```
Häufige Ursachen: Hardened Runtime nicht aktiv, fehlender `--timestamp`,
unsignierte mitgelieferte Binaries. (Unsere SPM-Abhängigkeiten werden **statisch**
in die Binary gelinkt → keine separaten Frameworks zu signieren.)

---

## 4. Verifizieren auf einem zweiten Mac (Abnahme Phase 7)

1. `dist/VideoOverlay.zip` auf einen **anderen Mac** kopieren (der die App nie
   gebaut hat), entpacken.
2. `VideoOverlay.app` per Doppelklick öffnen → **darf keine Gatekeeper-Warnung**
   zeigen („… kann nicht geöffnet werden, da der Entwickler nicht verifiziert
   werden kann" wäre ein Fehler).
3. Gegenprüfen im Terminal:
   ```bash
   spctl -a -vvv -t install /Pfad/zu/VideoOverlay.app   # → "accepted, source=Notarized Developer ID"
   stapler validate /Pfad/zu/VideoOverlay.app           # → "The validate action worked!"
   ```
4. **Doppelklick auf eine `.voproj`-Datei** öffnet das Projekt in der App
   (`AppDelegate.application(_:open:)`).
5. **Dock-Icon** korrekt (Asset-Katalog `AppIcon`), **Über-Fenster** zeigt
   Name/Version/Tagline.

Erst wenn das auf dem Zweit-Mac sauber durchläuft, gilt Phase 7 als abgenommen.

---

## Anhang — Architektur des Build-Setups

- `Package.swift` bleibt die Quelle für **VideoOverlayCore** + Tests
  (`swift test`, CI/CLI).
- `project.yml` (XcodeGen) baut **nur das App-Bundle**; das generierte
  `VideoOverlay.xcodeproj` ist **git-ignored** (jederzeit per
  `./scripts/gen-project.sh` reproduzierbar).
- Kein App-Sandbox → der `ProjectFile`-Bookmark-Code (normale Bookmarks) bleibt
  gültig.

## Quellen
- [Customizing the notarization workflow — Apple Developer](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)
- [Notarize with notarytool — scriptingosx.com](https://scriptingosx.com/2021/07/notarize-a-command-line-tool-with-notarytool/)
- [Complete Guide to Notarizing macOS Apps with notarytool](https://tonygo.tech/blog/2023/notarization-for-macos-app-with-notarytool)
