#!/bin/sh
# Bundle the relay into site/dist: one JS file, so the server needs no npm install.
set -eu
cd "$(dirname "$0")/.."
rm -rf site/dist && mkdir -p site/dist/public
npx esbuild site/server.ts --bundle --platform=node --format=esm --target=node22 --outfile=site/dist/server.mjs \
  --banner:js="import { createRequire } from 'node:module'; const require = createRequire(import.meta.url);" --log-level=warning
cp site/fixtures.json site/dist/
node site/retrofits.mjs
cp site/public/index.html site/public/demo.html site/public/style.css site/dist/public/
mkdir -p site/dist/public/icons && cp site/public/icons/* site/dist/public/icons/
node site/story.mjs
# Bricolage Grotesque (SIL Open Font License), served from our own origin.
cp node_modules/@fontsource/bricolage-grotesque/files/bricolage-grotesque-latin-800-normal.woff2 site/dist/public/display.woff2
cp node_modules/@fontsource/bricolage-grotesque/LICENSE site/dist/public/display.LICENSE
du -sh site/dist
