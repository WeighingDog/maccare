#!/bin/zsh
# Doppio clic nel Finder: compila MacCare in Release, propone di chiudere Xcode e avvia l'app.
# Esegue scripts/run-release.sh dalla cartella in cui si trova questo file.

cd "${0:A:h}" || exit 1

if scripts/run-release.sh "$@"; then
    echo
    echo "✓ MacCare è aperto. Puoi chiudere questa finestra."
else
    echo
    echo "✗ Qualcosa non ha funzionato: leggi i messaggi qui sopra."
    printf "Premi Invio per chiudere… "
    read -r _
    exit 1
fi
