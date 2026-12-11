// Renders a page's pure view module from a fixture state in a plain page (no
// extension APIs). Usage from a harness page:
//   mount({ view: '../../src/popup/view.js', fixtures: './fixtures/popup-states.js' })
// ?state=<name> picks the fixture. Exposes window.__harness for screens.py:
//   { name, state, render(nextState), calls: [[handlerName, ...args]] }

// No-op chrome stub: any property is another stub, any call resolves to undefined.
const stub = new Proxy(function () {}, {
  get: (_t, k) => (k === 'then' ? undefined : stub),
  apply: () => Promise.resolve(undefined),
});

export async function mount(opts) {
  try {
    return await mountInner(opts);
  } catch (e) {
    console.error(`harness: ${e && e.stack ? e.stack : e}`);
    document.documentElement.dataset.ready = 'error'; // screens.py reports this instead of timing out
  }
}

async function mountInner({ view, fixtures, root = document.getElementById('root') }) {
  if (!globalThis.chrome || !globalThis.chrome.runtime) globalThis.chrome = stub;
  const [{ render }, { default: states }] = await Promise.all([import(view), import(fixtures)]);
  const name = new URLSearchParams(location.search).get('state') || Object.keys(states)[0];
  if (!states[name]) throw new Error(`Unknown fixture state: ${name}`);
  const calls = [];
  const handlers = new Proxy({}, { get: (_t, k) => (...args) => void calls.push([k, ...args]) });
  const h = {
    name,
    calls,
    state: structuredClone(states[name]),
    render(next) {
      h.state = next;
      render(root, next, handlers);
    },
  };
  window.__harness = h;
  h.render(h.state);
  document.documentElement.dataset.ready = '1';
  return h;
}
