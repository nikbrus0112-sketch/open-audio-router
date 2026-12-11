import { listChoices, labelsHidden } from '../lib/devices.js';

const result = document.getElementById('result');
const list = document.getElementById('devices');

async function show() {
  const outs = (await navigator.mediaDevices.enumerateDevices()).filter((d) => d.kind === 'audiooutput');
  const choices = listChoices(outs);
  list.replaceChildren();
  for (const d of choices) {
    const li = document.createElement('li');
    li.className = 'row';
    li.textContent = d.label;
    list.append(li);
  }
  if (choices.length) {
    await chrome.storage.local.set({ devices: choices, devicesUpdatedAt: Date.now() });
    result.textContent = `Done. Found ${choices.length} output device${choices.length === 1 ? '' : 's'}. You can close this tab.`;
  } else if (labelsHidden(outs)) {
    result.textContent = 'Device names are still hidden. Click the button and choose Allow.';
  } else {
    result.textContent = 'No output devices found. Plug one in and click the button again.';
  }
  return choices.length;
}

document.getElementById('grant').addEventListener('click', async () => {
  try {
    const stream = await navigator.mediaDevices.getUserMedia({ audio: true });
    stream.getTracks().forEach((t) => t.stop());
  } catch (e) {
    if (await show().catch(() => 0)) return; // labels may already be visible
    result.textContent = `Chrome didn’t allow it (${e.name}). Check chrome://settings/content/microphone and, on a Mac, System Settings → Privacy & Security → Microphone, then try again. Capture mode still works with the default device.`;
    return;
  }
  await show().catch((e) => (result.textContent = String(e)));
});

show().catch(() => {});
