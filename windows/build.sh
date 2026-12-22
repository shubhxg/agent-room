#!/usr/bin/env bash
# Builds build/Agent-Room-Setup.exe. Runs on Linux or macOS. Needs Go 1.24+, NSIS (makensis) and ImageMagick (convert).
set -euo pipefail
cd "$(dirname "$0")"
VERSION=1.0.0
rm -rf build assets; mkdir -p build assets
cp ../public/index.html assets/
cp -R ../extension assets/extension

# The Mac icon has a wide empty margin that Windows icons don't use, so trim it.
convert ../mac/AppIcon.png -trim +repage -define icon:auto-resize=256,128,64,48,40,32,24,20,16 build/icon.ico
convert -size 164x314 xc:'#1b1830' \( ../mac/AppIcon.png -trim +repage -resize 116x116 \) -gravity center -composite -type truecolor BMP3:build/side.bmp
go run github.com/tc-hib/go-winres@v0.3.3 make --in winres/winres.json --arch amd64 --product-version "$VERSION" --file-version "$VERSION"

go test ./...
GOOS=windows GOARCH=amd64 go vet .
GOOS=windows GOARCH=amd64 CGO_ENABLED=0 go build -trimpath -ldflags "-s -w -H windowsgui" -o build/AgentRoom.exe .
makensis -V2 -DVERSION="$VERSION" -DSIZE_KB="$(($(wc -c < build/AgentRoom.exe) / 1024))" installer.nsi
echo "Done: $(pwd)/build/Agent-Room-Setup.exe"
