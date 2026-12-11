// A few inline SVG icons (16×16, stroked with currentColor). No emoji, no icon fonts.
const PATHS = {
  gear: '<circle cx="8" cy="8" r="2.2"/><path d="M8 1.8v1.6M8 12.6v1.6M14.2 8h-1.6M3.4 8H1.8M12.4 3.6l-1.1 1.1M4.7 11.3l-1.1 1.1M12.4 12.4l-1.1-1.1M4.7 4.7 3.6 3.6"/><circle cx="8" cy="8" r="4.6"/>',
  speaker: '<path d="M2.5 6v4h2.3L8 12.8V3.2L4.8 6z"/><path d="M10.5 5.6a3.2 3.2 0 0 1 0 4.8M12.3 3.8a5.8 5.8 0 0 1 0 8.4"/>',
  headphones: '<path d="M2.5 11V8.5a5.5 5.5 0 0 1 11 0V11"/><rect x="2.5" y="9.5" width="2.8" height="4" rx="1"/><rect x="10.7" y="9.5" width="2.8" height="4" rx="1"/>',
  stop: '<rect x="4" y="4" width="8" height="8" rx="1.5"/>',
  chevron: '<path d="m6 3.5 4.5 4.5L6 12.5"/>',
  search: '<circle cx="7" cy="7" r="4.5"/><path d="m10.5 10.5 3.5 3.5"/>',
  x: '<path d="m4 4 8 8M12 4l-8 8"/>',
  warning: '<path d="M8 2.2 14.3 13H1.7z"/><path d="M8 6.5v3M8 11.2v.1"/>',
  keyboard: '<rect x="1.5" y="4" width="13" height="8" rx="1.5"/><path d="M4 6.6h.1M6.6 6.6h.1M9.3 6.6h.1M12 6.6h.1M4.5 9.4h7"/>',
  info: '<circle cx="8" cy="8" r="6"/><path d="M8 7.2v4M8 4.8v.1"/>',
  sites: '<circle cx="8" cy="8" r="6"/><path d="M2 8h12M8 2c1.8 1.8 2.6 3.8 2.6 6S9.8 12.2 8 14M8 2C6.2 3.8 5.4 5.8 5.4 8S6.2 12.2 8 14"/>',
};

export const ICON_NAMES = Object.keys(PATHS);

export function icon(name, className = 'icon') {
  const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  svg.setAttribute('viewBox', '0 0 16 16');
  svg.setAttribute('fill', 'none');
  svg.setAttribute('stroke', 'currentColor');
  svg.setAttribute('stroke-width', '1.4');
  svg.setAttribute('stroke-linecap', 'round');
  svg.setAttribute('stroke-linejoin', 'round');
  svg.setAttribute('aria-hidden', 'true');
  svg.setAttribute('class', className);
  svg.innerHTML = PATHS[name] || ''; // static, trusted markup from this file
  return svg;
}
