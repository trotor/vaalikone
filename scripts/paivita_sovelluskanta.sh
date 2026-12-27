#!/usr/bin/env bash
# Kokoa sovelluksen kanta, tarkista aineiston kattavuus ja kopioi kanta iOS-projektiin.
# Kanta kopioidaan vain, jos tarkastus menee läpi. Aja aina, kun data on päivittynyt.
set -euo pipefail
cd "$(dirname "$0")/.."
PATH="$PWD/.venv/bin:$PATH"

vaalikone export app --out vaalikone-app.db
vaalikone coverage --app vaalikone-app.db --online
cp vaalikone-app.db ios/Vaalikone/Vaalikone/vaalikone-app.db
echo "Kopioitu: ios/Vaalikone/Vaalikone/vaalikone-app.db"
