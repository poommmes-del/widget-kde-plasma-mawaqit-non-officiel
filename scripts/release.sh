#!/bin/sh
# scripts/release.sh — construit l'archive blanche de distribution.
#
# Liste blanche (F-28) : metadata.json, contents/, notifyrc, README.md,
# LICENSE. Tout le reste est exclu (VCS, .codegraph, .headroom, .serena,
# tests/, review.md, plan-fix-review.md, node_modules, .superpowers/,
# .github/, scripts/).
#
# Étapes : staging copié sur liste blanche → validation d'installabilité via
# kpackagetool6 (root isolé, sans toucher au système) → tar.gz → auto-test
# du contenu (tar tf | grep exclusions → échec si fuite).
#
# Note : le brief prescrivait `kpackagetool6 --package <dir>`, option
# inexistante dans kpackagetool6 6.x ; l'équivalent strict est
# `--install` avec `--packageroot` isolé (même validation du paquet).
#
# Usage : ./scripts/release.sh [--outdir dist]
# Sortie : <outdir>/mawaqit-native-<version>.tar.gz (version = metadata.json).

set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
OUTDIR="$ROOT/dist"
VERSION=""

for arg in "$@"; do
    case "$arg" in
        --outdir=*) OUTDIR="${arg#--outdir=}" ;;
        --outdir)
            echo "release.sh: --outdir attend une valeur (--outdir=dist)" >&2
            exit 2
            ;;
        -h|--help)
            echo "usage: scripts/release.sh [--outdir=dist]" >&2
            exit 0
            ;;
        *)
            echo "release.sh: argument inconnu '$arg'" >&2
            exit 2
            ;;
    esac
done

# --- Préconditions -----------------------------------------------------------
for f in metadata.json README.md LICENSE org.kde.plasma.mawaqit.native.notifyrc; do
    if [ ! -f "$ROOT/$f" ]; then
        echo "release.sh: manque $f à la racine" >&2
        exit 1
    fi
done
if [ ! -d "$ROOT/contents" ]; then
    echo "release.sh: manque contents/ à la racine" >&2
    exit 1
fi
if ! command -v kpackagetool6 >/dev/null 2>&1; then
    echo "release.sh: kpackagetool6 introuvable (paquet Plasma requis)" >&2
    exit 127
fi

VERSION="$(python3 -c "import json; print(json.load(open('$ROOT/metadata.json'))['KPlugin']['Version'])")"
ARCHIVE="$OUTDIR/mawaqit-native-$VERSION.tar.gz"

# --- Staging sur liste blanche ----------------------------------------------
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/mawaqit-release-XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT INT TERM

cp "$ROOT/metadata.json" "$ROOT/README.md" "$ROOT/LICENSE" \
   "$ROOT/org.kde.plasma.mawaqit.native.notifyrc" "$STAGE/"
cp -r "$ROOT/contents" "$STAGE/contents"

# --- Validation kpackagetool6 (root isolé, sans effet système) ---------------
INSTALLROOT="$(mktemp -d "${TMPDIR:-/tmp}/mawaqit-packageroot-XXXXXX")"
trap 'rm -rf "$STAGE" "$INSTALLROOT"' EXIT INT TERM
if ! kpackagetool6 --type Plasma/Applet --packageroot "$INSTALLROOT" \
        --install "$STAGE" >/tmp/mawaqit-kpackage.log 2>&1; then
    echo "release.sh: kpackagetool6 refuse le staging :" >&2
    cat /tmp/mawaqit-kpackage.log >&2
    exit 1
fi
if ! kpackagetool6 --type Plasma/Applet --packageroot "$INSTALLROOT" \
        --show org.kde.plasma.mawaqit.native >/dev/null 2>&1; then
    echo "release.sh: paquet introuvable après install isolée" >&2
    exit 1
fi

# --- Archive -----------------------------------------------------------------
mkdir -p "$OUTDIR"
tar -czf "$ARCHIVE" -C "$STAGE" metadata.json contents org.kde.plasma.mawaqit.native.notifyrc README.md LICENSE

# --- Auto-test du contenu ----------------------------------------------------
ENTRIES="$(tar tzf "$ARCHIVE")"
fail=0

leak() {
    if printf '%s\n' "$ENTRIES" | grep -Eq "$1"; then
        echo "release.sh: FUITE détectée dans l'archive : $2" >&2
        fail=1
    fi
}

leak '(^|/)\.git(/|$)' ".git (VCS)"
leak '(^|/)tests?(/|$)' "tests/"
leak '(^|/)node_modules(/|$)' "node_modules/"
leak '(^|/)\.codegraph(/|$)' ".codegraph/"
leak '(^|/)\.headroom(/|$)' ".headroom/"
leak '(^|/)\.serena(/|$)' ".serena/"
leak '(^|/)\.superpowers(/|$)' ".superpowers/"
leak '(^|/)\.github(/|$)' ".github/"
leak '(^|/)review\.md$' "review.md"
leak '(^|/)plan-fix-review\.md$' "plan-fix-review.md"
leak '(^|/)dist(/|$)' "dist/"

required() {
    if ! printf '%s\n' "$ENTRIES" | grep -Eq "$1"; then
        echo "release.sh: MANQUANT dans l'archive : $2" >&2
        fail=1
    fi
}

required '(^|/)metadata\.json$' "metadata.json"
required '(^|/)contents/' "contents/"
required 'org\.kde\.plasma\.mawaqit\.native\.notifyrc$' "notifyrc"
required '(^|/)README\.md$' "README.md"
required '(^|/)LICENSE$' "LICENSE"

if [ "$fail" -ne 0 ]; then
    rm -f "$ARCHIVE"
    echo "release.sh: archive REJETÉE (fuite ou contenu manquant)" >&2
    exit 1
fi

echo "release.sh: OK $ARCHIVE ($(wc -c < "$ARCHIVE") octets)"
