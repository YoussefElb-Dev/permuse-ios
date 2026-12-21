#!/bin/bash
set -euo pipefail
version=2.44.1
sha=a2e905fb68446e9bb4008cdfe2e13e3f176d0cbcca828b71770f8e53fca91b73
mkdir -p .build/tools
curl --fail --location --silent --show-error "https://github.com/yonaskolb/XcodeGen/releases/download/$version/xcodegen.zip" --output .build/tools/xcodegen.zip
(cd .build/tools && printf '%s  xcodegen.zip\n' "$sha" | shasum -a 256 -c - && unzip -qo xcodegen.zip)
.build/tools/xcodegen/bin/xcodegen generate --spec project.yml
