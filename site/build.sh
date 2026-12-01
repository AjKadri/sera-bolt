#!/bin/sh
# Bundle the relay into site/dist: one JS file, so the server needs no npm install.
set -eu
cd "$(dirname "$0")/.."
rm -rf site/dist && mkdir -p site/dist/public
npx esbuild site/server.ts --bundle --platform=node --format=esm --target=node22 --outfile=site/dist/server.mjs \
  --banner:js="import { createRequire } from 'node:module'; const require = createRequire(import.meta.url);" --log-level=warning
cp site/fixtures.json site/dist/
node site/retrofits.mjs
cp site/public/index.html site/dist/public/
du -sh site/dist
