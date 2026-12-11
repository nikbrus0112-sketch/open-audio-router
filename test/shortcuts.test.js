import { test } from 'node:test';
import assert from 'node:assert/strict';
import { shortcutKeys } from '../src/lib/shortcuts.js';

test('shortcutKeys: Windows/Linux, macOS symbols, named keys, unset', () => {
  assert.deepEqual(shortcutKeys('Alt+Shift+R'), ['Alt', 'Shift', 'R']);
  assert.deepEqual(shortcutKeys('⌥⇧R'), ['⌥', '⇧', 'R']);
  assert.deepEqual(shortcutKeys('⌥⇧Space'), ['⌥', '⇧', 'Space']);
  assert.deepEqual(shortcutKeys('⌃⌘PageUp'), ['⌃', '⌘', 'PageUp']);
  assert.deepEqual(shortcutKeys(''), []);
  assert.deepEqual(shortcutKeys(undefined), []);
});
