#!/usr/bin/env node
// The Microsoft Store screenshots: 1920×1080 PNGs composed from Glint's own renders (the
// "Store screenshots" workflow's artifact: the flyout and on-screen indicator drawn with made-up
// displays), with a headline from headlines.json.
//   node windows/store/compose.mjs <downloaded-artifact-dir> [out-dir]
// Uses the Playwright that Monkr installs (MONKR_DIR).
import { createRequire } from 'node:module';
import { mkdir, readFile } from 'node:fs/promises';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const [source, out = fileURLToPath(new URL('shots', import.meta.url))] = process.argv.slice(2);
if (!source) throw new Error('use: compose.mjs <store-screens dir> [out-dir]');
const monkr = process.env.MONKR_DIR || join(homedir(), 'Documents/scripts/monkr');
const { chromium } = createRequire(join(monkr, 'package.json'))('playwright');
const headlines = JSON.parse(await readFile(new URL('headlines.json', import.meta.url), 'utf8'));
// Listing language → the app's language code, as the renderer names its folders.
const APP = { 'en-us': 'en', 'de-de': 'de', 'es-es': 'es', 'fr-fr': 'fr', 'it-it': 'it', 'ja-jp': 'ja', 'ko-kr': 'ko', 'pt-br': 'pt-BR', 'zh-hans': 'zh-Hans' };
// Each scene: the renders it shows, and how they sit on the desktop panel.
const SCENES = {
  '01-overview': { images: ['flyout-two'], zoom: 1.25 },
  '02-displays': { images: ['flyout-three'], zoom: 1.2 },
  '03-indicator': { images: ['osd-brightness', 'osd-volume', 'osd-muted'], zoom: 1.7, stack: true },
  '04-keys': { images: ['flyout-one', 'osd-volume'], zoom: 1.3, stack: true },
};
const escape = (s) => s.replace(/[&<>]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;' })[c]);

const browser = await chromium.launch();
try {
  const page = await browser.newPage({ viewport: { width: 1920, height: 1080 }, deviceScaleFactor: 1 });
  for (const [language, scenes] of Object.entries(headlines)) {
    await mkdir(join(out, language), { recursive: true });
    for (const [scene, spec] of Object.entries(SCENES)) {
      const images = [];
      for (const name of spec.images) images.push((await readFile(join(source, APP[language], `${name}.png`))).toString('base64'));
      const tiles = images.map((data, i) => {
        const osd = spec.images[i].startsWith('osd');
        return `<img class="${osd ? 'osd' : 'flyout'}" src="data:image/png;base64,${data}" style="zoom:${spec.zoom}">`;
      });
      await page.setContent(`<!doctype html><html lang="${language}"><meta charset="utf-8"><style>
        body{margin:0;width:1920px;height:1080px;overflow:hidden;color:#fff;display:flex;flex-direction:row;align-items:center;
          background:linear-gradient(135deg,#120a2b 0%,#2a1a63 55%,#5b3fd1 100%);font-family:Inter,-apple-system,"Helvetica Neue",sans-serif}
        h1{font-size:60px;line-height:1.2;margin:0 0 0 100px;width:540px;flex:none;letter-spacing:-.5px;overflow-wrap:anywhere}
        .desk{flex:1;height:860px;margin-right:90px;border-radius:26px;display:flex;align-items:center;justify-content:center;
          gap:${spec.stack ? 44 : 0}px;flex-direction:${spec.stack ? 'column' : 'row'};
          background:radial-gradient(120% 90% at 30% 20%,#7d62ff 0%,#3b2a97 45%,#1a1147 100%);
          box-shadow:0 30px 70px rgba(0,0,0,.45),0 0 0 1px rgba(255,255,255,.14)}
        .flyout{box-shadow:0 18px 50px rgba(0,0,0,.45),0 0 0 1px rgba(0,0,0,.25);border-radius:8px}
        .osd{filter:drop-shadow(0 10px 24px rgba(0,0,0,.4))}
      </style><h1>${escape(scenes[scene])}</h1><div class="desk">${tiles.join('')}</div></html>`);
      await page.waitForFunction(() => [...document.images].every((i) => i.complete));
      await page.screenshot({ path: join(out, language, `${scene}.png`) });
    }
    console.log('composed', language);
  }
} finally {
  await browser.close();
}
