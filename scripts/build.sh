#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
export PATH="$(go env GOPATH)/bin:$PATH"
mobile_version=v0.0.0-20261011034528-197770444867

if [[ "${1:-}" != "--app-only" ]]; then
  (
    cd native
    go test ./...
    go install "golang.org/x/mobile/cmd/gomobile@$mobile_version"
    go install "golang.org/x/mobile/cmd/gobind@$mobile_version"
    gomobile init
    gomobile bind -target=ios/arm64,iossimulator/arm64 -iosversion=17.0 \
      -trimpath -ldflags='-s -w' -o ../Frameworks/Mobile.xcframework ./mobile
  )
fi
python3 scripts/notices.py
swift scripts/make-icon.swift
xcodegen generate
xcodebuild -project TDLPocket.xcodeproj -scheme TDLPocket -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build/device \
  CODE_SIGNING_ALLOWED=NO build

python3 scripts/package.py
(
  cd dist
  shasum -a 256 TDLPocket-0.1.1-unsigned.ipa TDLPocket-0.1.1-project.zip > SHA256SUMS.txt
)
echo "Built: $root/dist/TDLPocket-0.1.1-unsigned.ipa"
