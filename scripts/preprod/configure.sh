#!/bin/bash
# Transforme la copie de travail en « Banque Préprod » : app distincte, installée à côté de la vraie,
# avec ses propres données. À lancer en CI uniquement (modifie Info.plist et l'icône).
# L'identifiant (com.perso.BanquePerso.preprod) est passé à xcodebuild.
set -euo pipefail
cd "$(dirname "$0")/../.."
PLIST=BanquePerso/Info.plist
PB=/usr/libexec/PlistBuddy
"$PB" -c "Set :CFBundleDisplayName Banque Préprod" "$PLIST"
"$PB" -c "Set :CFBundleURLTypes:0:CFBundleURLName com.perso.BanquePerso.preprod" "$PLIST"
"$PB" -c "Set :CFBundleURLTypes:0:CFBundleURLSchemes:0 banqueperso-preprod" "$PLIST"
# Numéro tiré de la date (261227.1405) : toujours croissant, que l'envoi parte de GitHub ou de Codemagic.
"$PB" -c "Set :CFBundleVersion $(date -u +%y%m%d.%-H%M)" "$PLIST"
rm -rf BanquePerso/AppIcon.icon
cp -R scripts/preprod/AppIcon.icon BanquePerso/AppIcon.icon
