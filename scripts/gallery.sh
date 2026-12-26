#!/bin/zsh
set -euo pipefail
umask 077
cd "${0:A:h}/.."
mkdir -p .build
sources=(macOS/App/*.swift)
swiftc -swift-version 6 macOS/Core/*.swift ${sources:#*/Keepsake.swift} Tests/GalleryPreview.swift -o .build/Gallery
.build/Gallery .build
