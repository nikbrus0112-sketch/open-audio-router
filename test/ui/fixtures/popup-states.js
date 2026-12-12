// Popup fixture states for the screenshot harness (rows shaped like buildRows() output).
const DEVICES = [
  { label: 'MacBook Air Speakers' },
  { label: 'AirPods Pro' },
  { label: 'Studio Display Speakers' },
  { label: 'BlackHole 2ch (Virtual)' },
];
const row = (o) => ({
  tabId: 1,
  title: 'Untitled',
  host: 'example.com',
  isActive: false,
  audible: false,
  mode: 'default',
  label: '',
  missing: false,
  percent: 100,
  status: null,
  canCapture: false,
  canBoost: false,
  ...o,
});
const active = (o) => row({ isActive: true, canCapture: true, canBoost: true, ...o });
const base = { devices: DEVICES, labelsHidden: false, levels: {}, message: null };

export default {
  empty: {
    ...base,
    rows: [active({ tabId: 1, host: 'news.example', title: 'Morning briefing — top stories of the day and what they mean for you' })],
  },
  'one-remembered': {
    ...base,
    rows: [
      active({ tabId: 1, host: 'youtube.com', title: 'Lo-fi beats to study to – YouTube', audible: true, mode: 'remembered', label: 'AirPods Pro', status: 'ok' }),
      row({ tabId: 2, host: 'open.spotify.com', title: 'Discover Weekly – playlist by Spotify', audible: true }),
    ],
  },
  'captured-boosted': {
    ...base,
    rows: [
      active({ tabId: 1, host: 'youtube.com', title: 'Live concert recording – YouTube', audible: true, mode: 'captured', label: 'AirPods Pro', percent: 250 }),
      row({ tabId: 2, host: 'soundcloud.com', title: 'Late night mix vol. 3', audible: true, mode: 'remembered', label: 'Studio Display Speakers', status: 'ok' }),
    ],
    levels: { 1: { level: 0.7, peak: 0.82 } },
  },
  'six-tabs': {
    ...base,
    rows: [
      active({ tabId: 1, host: 'docs.example', title: 'Quarterly planning notes' }),
      row({ tabId: 2, host: 'youtube.com', title: 'A very long video title that keeps going and going so it has to be truncated – YouTube', audible: true, mode: 'captured', label: 'AirPods Pro', percent: 180, canCapture: true, canBoost: true }),
      row({ tabId: 3, host: 'open.spotify.com', title: 'Focus Flow – playlist', audible: true, mode: 'remembered', label: 'Studio Display Speakers', status: 'ok' }),
      row({ tabId: 4, host: 'meet.example', title: 'Weekly sync', audible: true }),
      row({ tabId: 5, host: 'radio.example', title: 'Jazz FM – live stream', audible: true, mode: 'remembered', label: 'BlackHole 2ch (Virtual)', status: 'ok' }),
      row({ tabId: 6, host: 'podcasts.example', title: 'Episode 212: the history of the loudspeaker', audible: false }),
    ],
    levels: { 2: { level: 0.45, peak: 0.6 } },
  },
  'needs-permission': {
    ...base,
    rows: [active({ tabId: 1, host: 'music.example', title: 'Now playing', audible: true, mode: 'remembered', label: 'AirPods Pro', status: 'needs-permission' })],
  },
  'device-missing': {
    ...base,
    rows: [active({ tabId: 1, host: 'youtube.com', title: 'Podcast episode – YouTube', audible: true, mode: 'remembered', label: 'USB Audio DAC', missing: true, status: 'not-found' })],
  },
  unroutable: {
    ...base,
    rows: [active({ tabId: 1, host: null, title: 'Extensions', mode: 'unroutable', canCapture: false, canBoost: false })],
  },
  'mac-routes-all': {
    ...base,
    allRouted: true,
    rows: [active({ tabId: 1, host: 'youtube.com', title: 'Live concert – YouTube', audible: true, mode: 'remembered', label: 'AirPods Pro', status: 'ok' })],
  },
};
