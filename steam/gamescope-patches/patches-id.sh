#!/bin/bash
# Identifica o conjunto de patches atual (nome + sha256 de cada um, em ordem).
# O build.sh grava isto em ~/.local/opt/gamescope-patched/PATCHES; o
# atualizar-gamescope.sh compara para saber se precisa recompilar.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
cd "$here/patches"
find . -type f -name '*.patch' | LC_ALL=C sort | while read -r p; do
    sha256sum "$p"
done
