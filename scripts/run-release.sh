#!/bin/zsh
# Compila MacCare in Release fuori da ~/Library/Developer/Xcode/DerivedData,
# chiude Xcode (che bloccherebbe le pulizie di DerivedData, simboli e cache Xcode/SwiftPM)
# e avvia l'app.
#
# Uso: scripts/run-release.sh [--keep-xcode]
#   --keep-xcode  non chiude Xcode (le categorie legate a Xcode verranno saltate)

set -euo pipefail

ROOT="${0:A:h:h}"
BUILD_DIR="$ROOT/build"
APP="$BUILD_DIR/Build/Products/Release/MacCare.app"
KEEP_XCODE=false
[[ "${1:-}" == "--keep-xcode" ]] && KEEP_XCODE=true

cd "$ROOT"

# 1. Chiude un'eventuale istanza di MacCare già aperta (verrebbe sostituita dalla build).
if pgrep -xq MacCare; then
    echo "→ Chiudo MacCare già in esecuzione…"
    osascript -e 'tell application id "com.weighingdog.MacCare" to quit' 2>/dev/null || pkill -x MacCare || true
    sleep 1
fi

# 2. Build Release.
echo "→ Compilo MacCare (Release)…"
if ! xcodebuild -project MacCare.xcodeproj -scheme MacCare -configuration Release \
        -destination 'platform=macOS' -derivedDataPath "$BUILD_DIR" build -quiet; then
    echo "✗ Build non riuscita." >&2
    exit 1
fi
[[ -d "$APP" ]] || { echo "✗ App non trovata in $APP" >&2; exit 1; }
echo "✓ Build pronta: $APP"

# 3. Chiude Xcode (chiede di salvare eventuali modifiche, come ⌘Q).
if ! $KEEP_XCODE && pgrep -xq Xcode; then
    answer=n
    if [[ -t 0 ]]; then
        printf "→ Xcode è aperto e bloccherebbe parte della pulizia. Lo chiudo? [S/n] "
        read -r answer || answer=n
    fi
    if [[ -z "$answer" || "$answer" == [sSyY]* ]]; then
        osascript -e 'tell application "Xcode" to quit'
        for _ in {1..30}; do
            pgrep -xq Xcode || break
            sleep 1
        done
        if pgrep -xq Xcode; then
            echo "! Xcode è ancora aperto (forse in attesa di un salvataggio): le categorie legate a Xcode verranno saltate."
        else
            echo "✓ Xcode chiuso."
        fi
    else
        echo "! Xcode resta aperto: DerivedData, simboli dei dispositivi e cache Xcode/SwiftPM verranno saltati."
    fi
fi

# 4. Avvio.
echo "→ Avvio MacCare…"
open "$APP"
