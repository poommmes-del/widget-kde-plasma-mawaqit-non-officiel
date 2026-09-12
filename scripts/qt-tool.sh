#!/bin/sh
# scripts/qt-tool.sh — résout les binaires Qt6 QML sans chemin codé en dur.
#
# Ordre de résolution (documenté, voir rapport Task 9 / F-25) :
#   1. variable d'environnement dédiée ($QML_TESTRUNNER / $QMLLINT) ;
#   2. répertoires Qt6 connus (/usr/lib/qt6/bin, ...) ;
#   3. recherche PATH (command -v).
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

resolved=""

# 1. Override explicite.
if [ -n "$env_override" ]; then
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
    for dir in /usr/lib/qt6/bin /usr/lib64/qt6/bin /usr/lib/x86_64-linux-gnu/qt6/bin; do
        if [ -x "$dir/$tool" ]; then
            resolved="$dir/$tool"
            dbg "via répertoire Qt6 connu: $resolved"
            break
        fi
    done
fi

# 3. PATH.
if [ -z "$resolved" ]; then
    found="$(command -v "$tool" 2>/dev/null || true)"
    if [ -n "$found" ]; then
        resolved="$found"
        dbg "via PATH: $resolved"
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
