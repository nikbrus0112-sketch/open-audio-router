// Static checks: manifest is valid MV3 and every file it (and every HTML
// page) references exists.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, existsSync, readdirSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const manifest = JSON.parse(readFileSync(join(ROOT, 'manifest.json'), 'utf8'));

test('manifest is MV3 with the permissions the engine needs', () => {
  assert.equal(manifest.manifest_version, 3);
  assert.match(manifest.version, /^\d+\.\d+\.\d+$/);
  for (const p of ['tabCapture', 'offscreen', 'storage', 'tabs', 'scripting', 'activeTab']) {
    assert.ok(manifest.permissions.includes(p), `missing permission ${p}`);
  }
  assert.ok(Number(manifest.minimum_chrome_version) >= 116);
  assert.equal(manifest.background.type, 'module');
  assert.ok(Object.keys(manifest.commands).length <= 4, 'Chrome allows at most 4 suggested shortcuts');
  // README, CHANGELOG and HUMAN_CHECKS promise these keys.
  assert.equal(manifest.commands['force-route'].suggested_key.default, 'Alt+Shift+R');
  assert.equal(manifest.commands['cycle-device'].suggested_key.default, 'Alt+Shift+D');
});

test('every file referenced by the manifest exists', () => {
  const files = [
    manifest.background.service_worker,
    manifest.action.default_popup,
    manifest.options_page,
    ...Object.values(manifest.icons),
    ...Object.values(manifest.action.default_icon),
    ...manifest.content_scripts.flatMap((c) => c.js),
  ];
  for (const f of files) assert.ok(existsSync(join(ROOT, f)), `missing ${f}`);
});

test('content scripts: hook in MAIN world before bridge, both at document_start in all frames', () => {
  const [hook, bridge] = manifest.content_scripts;
  assert.equal(hook.world, 'MAIN');
  assert.ok(hook.js[0].endsWith('page-hook.js'));
  assert.ok(bridge.js[0].endsWith('bridge.js'));
  for (const c of manifest.content_scripts) {
    assert.equal(c.run_at, 'document_start');
    assert.equal(c.all_frames, true);
  }
});

test('every HTML page references scripts/styles that exist and has no inline script', () => {
  const pages = [];
  const walk = (d) => {
    for (const e of readdirSync(d, { withFileTypes: true })) {
      const p = join(d, e.name);
      if (e.isDirectory()) walk(p);
      else if (p.endsWith('.html')) pages.push(p);
    }
  };
  walk(join(ROOT, 'src'));
  assert.ok(pages.length >= 4);
  for (const page of pages) {
    const html = readFileSync(page, 'utf8');
    const refs = [...html.matchAll(/(?:src|href)="([^"]+\.(?:js|css))"/g)].map((m) => m[1]);
    for (const r of refs) assert.ok(existsSync(join(dirname(page), r)), `${page} → missing ${r}`);
    assert.ok(!/<script(?![^>]*\bsrc=)[^>]*>/.test(html), `${page} has an inline script (blocked by MV3 CSP)`);
  }
});

test('offscreen engine only uses chrome.runtime (the only extension API offscreen documents get)', () => {
  const src = readFileSync(join(ROOT, 'src/offscreen/offscreen.js'), 'utf8');
  const apis = new Set([...src.matchAll(/\bchrome\.([a-zA-Z]+)/g)].map((m) => m[1]));
  assert.deepEqual([...apis], ['runtime'], `offscreen.js uses chrome.${[...apis].filter((a) => a !== 'runtime').join(', chrome.')}`);
});

test('only the smoke harness can create the test-only offscreen engine (?selftest=1)', () => {
  for (const f of ['src/background.js', 'src/popup/popup.js', 'src/options/options.js', 'src/content/bridge.js', 'src/content/page-hook.js']) {
    if (!existsSync(join(ROOT, f))) continue;
    assert.doesNotMatch(readFileSync(join(ROOT, f), 'utf8'), /selftest/i, `${f} mentions selftest`);
  }
});

test('extension and Mac app versions match (manifest.json, package.json, Info.plist)', () => {
  const pkg = JSON.parse(readFileSync(join(ROOT, 'package.json'), 'utf8'));
  const plist = readFileSync(join(ROOT, 'mac', 'Resources', 'Info.plist'), 'utf8');
  const short = plist.match(/<key>CFBundleShortVersionString<\/key>\s*<string>([^<]+)<\/string>/)[1];
  assert.equal(pkg.version, manifest.version);
  assert.equal(short, manifest.version);
});
