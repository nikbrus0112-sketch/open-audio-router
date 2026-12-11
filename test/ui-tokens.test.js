// Design tokens: every var() used by components.css is defined, colour tokens
// exist in both themes, and the main text pairs meet WCAG AA (4.5:1).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const tokensCss = readFileSync(join(ROOT, 'src/ui/tokens.css'), 'utf8').replace(/\/\*[\s\S]*?\*\//g, '');
const componentsCss = readFileSync(join(ROOT, 'src/ui/components.css'), 'utf8').replace(/\/\*[\s\S]*?\*\//g, '');

const defs = (css) => Object.fromEntries([...css.matchAll(/(--[\w-]+)\s*:\s*([^;]+);/g)].map((m) => [m[1], m[2].trim()]));
const darkStart = tokensCss.indexOf('@media (prefers-color-scheme: dark)');
const light = defs(tokensCss.slice(0, darkStart));
const darkEnd = tokensCss.indexOf('@media', darkStart + 10);
const dark = { ...light, ...defs(tokensCss.slice(darkStart, darkEnd === -1 ? undefined : darkEnd)) };
const darkOnly = defs(tokensCss.slice(darkStart, darkEnd === -1 ? undefined : darkEnd));
const isColour = (v) => /#[0-9a-f]{3,8}\b|rgba?\(/i.test(v);

function luminance(hex) {
  const h = hex.replace('#', '');
  const n = h.length === 3 ? h.split('').map((c) => c + c).join('') : h;
  const [r, g, b] = [0, 2, 4].map((i) => parseInt(n.slice(i, i + 2), 16) / 255).map((c) => (c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4));
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}
function contrast(a, b) {
  const [x, y] = [luminance(a), luminance(b)].sort((p, q) => q - p);
  return (x + 0.05) / (y + 0.05);
}

test('contrast helper matches known values', () => {
  assert.equal(Math.round(contrast('#000000', '#ffffff')), 21);
  assert.equal(contrast('#777777', '#777777'), 1);
});

test('every var() used in components.css is defined in tokens.css (or locally)', () => {
  const local = new Set(Object.keys(defs(componentsCss)));
  const used = new Set([...componentsCss.matchAll(/var\((--[\w-]+)/g)].map((m) => m[1]));
  const missing = [...used].filter((v) => !(v in light) && !local.has(v));
  assert.deepEqual(missing, []);
});

test('every colour token has a dark-theme value', () => {
  const colourTokens = Object.keys(light).filter((k) => isColour(light[k]));
  assert.ok(colourTokens.length >= 15);
  const missing = colourTokens.filter((k) => !(k in darkOnly));
  assert.deepEqual(missing, []);
});

test('text and secondary text reach 4.5:1 on surface and window in both themes', () => {
  for (const [name, theme] of [['light', light], ['dark', dark]]) {
    for (const fg of ['--text', '--secondary', '--warning-text', '--ok']) {
      for (const bg of ['--surface', '--window']) {
        const c = contrast(theme[fg], theme[bg]);
        assert.ok(c >= 4.5, `${name}: ${fg} ${theme[fg]} on ${bg} ${theme[bg]} = ${c.toFixed(2)}`);
      }
    }
  }
});

test('components.css has no hard-coded colours', () => {
  assert.deepEqual(componentsCss.match(/#[0-9a-f]{3,6}\b/gi) || [], []);
  assert.deepEqual(componentsCss.match(/rgba?\(/gi) || [], []);
});

test('motion tokens collapse to 0 under prefers-reduced-motion', () => {
  const block = tokensCss.slice(tokensCss.indexOf('prefers-reduced-motion'));
  for (const k of ['--dur-fast', '--dur', '--dur-slow']) assert.match(block, new RegExp(`${k}:\\s*0s`));
});
