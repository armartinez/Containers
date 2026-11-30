#!/bin/bash
# Copies the documentation into the app, which shows it in its help window, as Xcode shows its own: from the app
# bundle, so it works offline and matches the app's version.
#
# Usage: scripts/update-help.sh <path to the try-containers.github.io repo>
#
# Builds the website there, then copies the documentation's pages and the files they load into
# Containers/Supporting Files/Help.bundle, leaving out the landing page and its images. Run it whenever the
# documentation changes, and commit the result.

set -euo pipefail

if [ $# -ne 1 ]; then
    echo "Usage: $0 <path to the try-containers.github.io repo>" >&2
    exit 1
fi

website="$(cd "$1" && pwd)"
app="$(cd "$(dirname "$0")/.." && pwd)"
destination="$app/Containers/Supporting Files/Help.bundle"

"$website/scripts/build-website.sh"

site="$website/_site"
rm -rf "$destination"
mkdir -p "$destination"

# DocC's renderer and the documentation's data, with the stylesheet and script the website adds to it.
for item in documentation data index css js img images/app.containers.Containers device-frames icons \
    styles/docs.css scripts/docs.js theme-settings.json metadata.json favicon.ico favicon.svg; do
    if [ -e "$site/$item" ]; then
        mkdir -p "$destination/$(dirname "$item")"
        cp -R "$site/$item" "$destination/$item"
    fi
done

echo "Copied the documentation into $destination ($(du -sh "$destination" | cut -f1))."
