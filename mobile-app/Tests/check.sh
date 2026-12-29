#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -f "$work/checks" "$work/distribution"; rmdir "$work"' EXIT
xcrun swiftc -D ROUTES_ONLY -swift-version 5 \
  Locus/Support/SavedPlace.swift Locus/Engine/RouteBuilder.swift \
  Locus/Engine/SpoofSession.swift Locus/Engine/DeviceTunnel.swift \
  Tests/RouteChecks.swift -o "$work/checks"
"$work/checks"
xcrun swiftc -swift-version 5 Locus/Support/Distribution.swift Tests/DistributionChecks.swift -o "$work/distribution"
"$work/distribution" "$@"
