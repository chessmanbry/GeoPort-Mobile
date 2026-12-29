#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
# The user must complete Xcode's license and first-launch setup beforehand.
xcodebuild -version
xcodebuild -project Locus.xcodeproj -scheme Locus -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO -quiet build
python3 package-sidestore.py
