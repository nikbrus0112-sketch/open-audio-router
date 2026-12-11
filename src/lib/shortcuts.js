// Split a chrome.commands shortcut into key caps. Chrome gives "Alt+Shift+R" on
// Windows/Linux and "⌥⇧R" (or "⌥⇧Space") on macOS.
export function shortcutKeys(shortcut) {
  if (!shortcut) return [];
  if (shortcut.includes('+')) return shortcut.split('+');
  return shortcut.match(/[⌘⌥⇧⌃]|[^⌘⌥⇧⌃]+/g) || [];
}
