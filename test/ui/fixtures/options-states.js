// Settings fixture states, one per pane, for the screenshot harness.
const base = {
  devices: [{ label: 'MacBook Air Speakers' }, { label: 'AirPods Pro' }, { label: 'Studio Display Speakers' }, { label: 'BlackHole 2ch (Virtual)' }],
  labelsHidden: false,
  testing: null,
  rules: [
    { host: 'music.example', label: 'AirPods Pro' },
    { host: 'open.spotify.com', label: 'Studio Display Speakers' },
    { host: 'podcasts.example', label: 'USB Audio DAC' },
    { host: 'a-very-long-subdomain-name.streaming-service.example', label: 'BlackHole 2ch (Virtual)' },
    { host: 'youtube.com', label: 'MacBook Air Speakers' },
  ],
  query: '',
  toast: null,
  shortcuts: [
    { name: 'force-route', description: 'Capture this tab and play it on its saved device (press again to stop)', keys: ['⌥', '⇧', 'R'] },
    { name: 'cycle-device', description: 'Send this tab to the next output device', keys: ['⌥', '⇧', 'D'] },
  ],
  version: '0.2.0',
  repoUrl: 'https://github.com/nikbrus0112-sketch/open-audio-router',
};
export default {
  devices: { ...base, pane: 'devices', testing: 'AirPods Pro' },
  sites: { ...base, pane: 'sites', toast: { text: 'Forgot b.example', undo: true } },
  shortcuts: { ...base, pane: 'shortcuts', shortcuts: [base.shortcuts[0], { ...base.shortcuts[1], keys: [] }] },
  about: { ...base, pane: 'about' },
};
