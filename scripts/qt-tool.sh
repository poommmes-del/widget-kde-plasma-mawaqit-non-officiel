#!/bin/sh
# scripts/qt-tool.sh — résout les binaires Qt6 QML sans chemin codé en dur.
#
# Ordre de résolution (documenté, voir rapport Task 9 / F-25) :
#   1. variable d'environnement dédiée ($QML_TESTRUNNER / $QMLLINT),
#      chemin ou nom nu résolu via command -v ;
#   2. répertoires Qt6 connus (/usr/lib/qt6/bin, aarch64, Homebrew,
#      $HOME/Qt/*/gcc_64/bin) ;
#   2b. qmake6 -query QT_INSTALL_BINS (installation Qt custom) ;
#   3. recherche PATH (command -v), version Qt6 vérifiée.
# L'étape 2 précède PATH car un qmltestrunner Qt5 peut ombrager PATH
# (vérifié : /usr/bin/qmltestrunner = Qt 5.15, incompatible avec les imports
# sans version Qt6) — PATH d'abord casserait `npm run test:qml` sur ces
# machines, contrairement à la contrainte globale (suites vertes).
#
# Usage : scripts/qt-tool.sh <qmltestrunner|qmllint> [args...]
# Le script remplace le processus (exec) — le code de retour est celui de
# l'outil. Mettre QT_TOOL_DEBUG=1 pour tracer la résolution sur stderr.

set -u

if [ "${1:-}" = "" ] || [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
    echo "usage: scripts/qt-tool.sh <qmltestrunner|qmllint> [args...]" >&2
    exit 2
fi

tool="$1"
shift

case "$tool" in
    qmltestrunner) env_override="${QML_TESTRUNNER:-}" ;;
    qmllint) env_override="${QMLLINT:-}" ;;
    *)
        echo "qt-tool.sh: outil inconnu '$tool' (attendu: qmltestrunner, qmllint)" >&2
        exit 2
        ;;
esac

dbg() {
    if [ "${QT_TOOL_DEBUG:-}" = "1" ]; then
        echo "qt-tool.sh: $*" >&2
    fi
}

# REL-07 : un binaire PATH peut être Qt5 (ombrage documenté en tête).
# Vérification de la première ligne de --version : Qt6 affiche « 6.x »
# (ex. « QmlTestRunner 6.4.2 », « qmllint 6.x »), Qt5 « 5.15 ».
is_qt6() {
    ver="$("$1" --version 2>&1 | head -n 1)"
    case "$ver" in
        *"Qt 6"*|*" 6."*) return 0 ;;
        *) return 1 ;;
    esac
}

resolved=""

# 1. Override explicite. REL-07 : un nom nu (sans barre) est résolu via
# PATH plutôt que rejeté — `QML_TESTRUNNER=qmltestrunner` doit marcher.
if [ -n "$env_override" ]; then
    case "$env_override" in
        */*) ;;
        *)
            found="$(command -v "$env_override" 2>/dev/null || true)"
            [ -n "$found" ] && env_override="$found"
            ;;
    esac
    if [ -x "$env_override" ]; then
        resolved="$env_override"
        dbg "via override: $resolved"
    else
        echo "qt-tool.sh: '$env_override' (QML override) inexécutable" >&2
        exit 127
    fi
fi

# 2. Répertoires Qt6 connus.
if [ -z "$resolved" ]; then
    # shellcheck disable=SC2086 # le glob $HOME/Qt/* doit se développer
    for dir in /usr/lib/qt6/bin /usr/lib64/qt6/bin /usr/lib/x86_64-linux-gnu/qt6/bin \
               /usr/lib/aarch64-linux-gnu/qt6/bin \
               /opt/homebrew/opt/qt/bin /usr/local/opt/qt/bin \
               ${HOME:+$HOME/Qt/*/gcc_64/bin}; do
        if [ -x "$dir/$tool" ]; then
            resolved="$dir/$tool"
            dbg "via répertoire Qt6 connu: $resolved"
            break
        fi
    done
fi

# 2b. qmake6 -query (installation Qt custom : ~/Qt, Homebrew, /opt…).
if [ -z "$resolved" ] && command -v qmake6 >/dev/null 2>&1; then
    bins="$(qmake6 -query QT_INSTALL_BINS 2>/dev/null || true)"
    if [ -n "$bins" ] && [ -x "$bins/$tool" ]; then
        resolved="$bins/$tool"
        dbg "via qmake6 -query: $resolved"
    fi
fi

# 3. PATH — avec vérification Qt6 (un qmltestrunner Qt5 en PATH ne doit
# pas être pris pour le bon outil, cf. ombrage en tête de script).
if [ -z "$resolved" ]; then
    found="$(command -v "$tool" 2>/dev/null || true)"
    if [ -n "$found" ] && is_qt6 "$found"; then
        resolved="$found"
        dbg "via PATH: $resolved"
    elif [ -n "$found" ]; then
        dbg "via PATH écarté (pas Qt6): $found"
    fi
fi

if [ -z "$resolved" ]; then
    echo "qt-tool.sh: '$tool' introuvable." >&2
    echo "  Installez Qt6 QML (ex: qt6-declarative-dev-tools) ou exportez" >&2
    if [ "$tool" = "qmltestrunner" ]; then
        echo "  QML_TESTRUNNER=/chemin/vers/qmltestrunner" >&2
    else
        echo "  QMLLINT=/chemin/vers/qmllint" >&2
    fi
    exit 127
fi

exec "$resolved" "$@"
