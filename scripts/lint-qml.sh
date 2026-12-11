#!/bin/sh
# scripts/lint-qml.sh — qmllint en mode fatal (TST-11).
#
# qmllint sort en code 0 malgré les warnings : sans ce wrapper, un
# warning nouveau passe en CI sans faire rougir le build. Ici : code de
# sortie non nul OU toute sortie (warnings/info) = échec nommé.
# Les tolérances légitimes sont des disables inline ciblés
# (`// qmllint disable <catégorie>`) au site même, pas un fichier ini
# global (format/découverte qmllint.ini non effectifs vérifiés en 6.12).
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
LOG="$(mktemp "${TMPDIR:-/tmp}/qmllint-XXXXXX")"
trap 'rm -f "$LOG"' EXIT INT TERM

if ! "$ROOT/scripts/qt-tool.sh" qmllint "$ROOT"/contents/ui/*.qml "$ROOT"/contents/config/*.qml >"$LOG" 2>&1; then
    cat "$LOG" >&2
    echo "lint-qml.sh: qmllint a échoué" >&2
    exit 1
fi

if [ -s "$LOG" ]; then
    cat "$LOG" >&2
    echo "lint-qml.sh: warnings qmllint ci-dessus non tolérés" >&2
    echo "  corriger le code, ou disable inline ciblé au site" >&2
    echo "  (// qmllint disable <catégorie>) si le warning est un faux positif documenté" >&2
    exit 1
fi
