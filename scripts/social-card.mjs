// node scripts/social-card.mjs renders the actual site dial with Chrome and ImageMagick. — GPT-6.3 Astra
import { execFileSync as run } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { createHash } from 'node:crypto';

process.chdir(fileURLToPath(new URL('..', import.meta.url)));
const chrome = process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const work = mkdtempSync(join(tmpdir(), 'social-'));
const site = join(work, 'site');
const read = file => readFileSync(file, 'utf8');

function render(html, filename) {
  const page = join(site, 'card.html');
  const png = join(work, 'card.png');
  writeFileSync(page, '<!doctype html><meta charset="utf-8"><link rel="stylesheet" href="styles.css">' + html);
  run(chrome, ['--headless', '--disable-background-networking', '--no-first-run', '--hide-scrollbars',
    '--user-data-dir=' + join(work, 'profile'), '--window-size=1200,630', '--force-device-scale-factor=1',
    '--virtual-time-budget=1500', '--screenshot=' + png, pathToFileURL(page).href]);
  const image = run('magick', [png, '-strip', '-sampling-factor', '4:4:4', '-quality', '92', 'jpg:-']);
  writeFileSync('docs/' + filename, image);
  return filename + '?v=' + createHash('sha256').update(image).digest('hex').slice(0, 12);
}

try {
  run('python3', ['scripts/build-site.py', site]);
  const home = read(join(site, 'index.html'));
  const piece = re => home.match(re)[0];
  const art = render(`
    <style>
      body { margin:0; width:1200px; height:630px; display:flex; align-items:center;
        justify-content:space-between; padding:0 50px 0 76px; background:var(--paper); }
      .brand { font-size:34px; gap:16px; color:var(--tile); }
      .brand img { height:58px; width:58px; }
      h1 { margin:44px 0 0; width:568px; font:750 76px/1.03 var(--body);
        letter-spacing:-.045em; text-wrap:balance; }
      .dial { width:488px; flex:none; --turn:22deg; }
      .ring-level { stroke-dasharray:74 100; }
    </style>
    ${piece(/<svg class="sprite"[\s\S]*?<\/svg>/)}
    <div>${piece(/<a class="brand".*?<\/a>/)}${piece(/<h1 .*?<\/h1>/)}</div>
    ${piece(/<div class="dial" data-dial>[\s\S]*?<\/div>/)}
  `, 'social.jpg');
  const url = new URL(art, piece(/<link rel="canonical" href="[^"]+"/).split('"')[3]);
  const index = read('docs/index.html');
  const tags = /(<meta (?:property="og:image"|name="twitter:image") content=")[^"]+/g;
  if (index.match(tags)?.length !== 2) throw Error('Expected both preview tags');
  writeFileSync('docs/index.html', index.replace(tags, '$1' + url.href));
} finally {
  rmSync(work, { recursive:true, force:true });
}
