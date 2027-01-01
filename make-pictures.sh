#!/bin/sh
# The page's pictures of the panel, with invented data. DEMO_CHROME: a Google Chrome.app, when it isn't installed. $1: a project with sharp.
set -e
cd "$(dirname "$0")"
app="build/Tray Watcher.app/Contents/MacOS/Tray Watcher"
"$app" --render build/panel.png demo open light --language en -AppleLanguages '(en)' 2>/dev/null
"$app" --render build/panel-ru.png demo open light --language ru -AppleLanguages '(ru)' 2>/dev/null
node -e '
const sharp = require(process.argv[1] + "/node_modules/sharp");
(async () => {
  for (const n of ["panel", "panel-ru"]) await sharp(`build/${n}.png`).webp({ quality: 92 }).toFile(`docs/img/${n}.webp`);
  const { width, height } = await sharp("build/panel.png").metadata();
  await sharp("build/panel.png").extract({ left: 0, top: height - 516, width, height: 456 }).webp({ quality: 92 }).toFile("docs/img/tabs.webp");
  console.log(width, height);
})()' "$1"
