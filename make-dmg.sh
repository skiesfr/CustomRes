#!/bin/bash
set -e
cd "$(dirname "$0")"
bash build.sh
rm -rf dmg CustomRes.dmg
mkdir dmg
cp -R CustomRes.app dmg/
ln -s /Applications dmg/Applications
hdiutil create -volname CustomRes -srcfolder dmg -ov -format UDZO CustomRes.dmg
rm -rf dmg
echo "Built CustomRes.dmg"
