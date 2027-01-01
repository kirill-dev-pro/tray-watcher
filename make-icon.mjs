// icon.svg → AppIcon.icns and the page's icon. Needs sharp: NODE_PATH or run beside a project that has it.
import { createRequire } from 'node:module'
import { execFileSync } from 'node:child_process'
import { mkdirSync, rmSync, readFileSync } from 'node:fs'
const sharp = createRequire(process.argv[2] + '/')('sharp')
const svg = readFileSync('icon.svg'), set = 'build/AppIcon.iconset'
mkdirSync(set, { recursive: true })
for (const s of [16, 32, 128, 256, 512]) for (const k of [1, 2])
  await sharp(svg, { density: 144 }).resize(s * k).png().toFile(`${set}/icon_${s}x${s}${k === 2 ? '@2x' : ''}.png`)
execFileSync('iconutil', ['-c', 'icns', set, '-o', 'AppIcon.icns'])
await sharp(svg, { density: 144 }).resize(256).png().toFile('docs/img/icon.png')
rmSync(set, { recursive: true })
