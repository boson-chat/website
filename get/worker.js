// get.boson.chat — the Boson installer.
//
//   curl -fsSL https://get.boson.chat | sh               asks: the app, or a server
//   curl -fsSL https://get.boson.chat/app | sh           the Boson app (Linux)
//   curl -fsSL https://get.boson.chat/server | sudo sh   a self-hosted server
//
// "/" is get/boson.sh from this repo: a launcher that installs the app itself
// and hands a server install to boson-chat/stack's install.sh. Without a
// terminal and without --app it installs a server, so the old one-liner
// (`curl -fsSL https://get.boson.chat | sudo sh -s -- --yes`) still does.
// "/app" is the same script with the app chosen; "/server" is the stack's
// install.sh as it is.
//
// Command-line clients (curl, wget, fetch, …) get the script as text;
// browsers get a page with the commands. A browser can still see a script
// at /install.sh, /app.sh and /server.sh (or with ?raw).

export const LAUNCHER_URL = 'https://raw.githubusercontent.com/boson-chat/website/main/get/boson.sh';
export const SCRIPT_URL = 'https://raw.githubusercontent.com/boson-chat/stack/main/install.sh';
const DOCS_URL = 'https://boson.chat/self-host';
const DOWNLOAD_URL = 'https://boson.chat/download';
const APP_CMD = 'curl -fsSL https://get.boson.chat/app | sh';
const SERVER_CMD = 'curl -fsSL https://get.boson.chat/server | sudo sh';
// The launcher's mode line; /app presets it.
const MODE_LINE = 'BOSON_MODE=${BOSON_MODE:-}';

const CLI_UA = /^(curl|wget|fetch|libfetch|httpie|aria2|powershell|python-|go-http-client|okhttp|axios|node|undici|xh)\b/i;

// route: which script a path serves ('launcher' | 'app' | 'server'), or null.
export function route(pathname) {
  switch (pathname.replace(/\/+$/, '') || '/') {
    case '/': case '/install.sh': return 'launcher';
    case '/app': case '/app.sh': return 'app';
    case '/server': case '/server.sh': return 'server';
    default: return null;
  }
}

// isScriptRequest: true unless this looks like a browser asking for a page.
export function isScriptRequest(req) {
  const url = new URL(req.url);
  if (url.pathname.endsWith('.sh') || url.searchParams.has('raw')) return true;
  const ua = req.headers.get('user-agent') || '';
  if (CLI_UA.test(ua)) return true;
  const accept = req.headers.get('accept') || '';
  return !accept.includes('text/html');
}

const shell = (body, status = 200, cache = 'public, max-age=300') => new Response(body, {
  status,
  headers: { 'content-type': 'text/x-shellscript; charset=utf-8', 'cache-control': cache, 'x-content-type-options': 'nosniff' },
});

async function script(req, kind, fetchFn) {
  const src = kind === 'server' ? SCRIPT_URL : LAUNCHER_URL;
  const res = await fetchFn(src, { cf: { cacheTtl: 300, cacheEverything: true } });
  if (!res.ok) {
    return shell(`echo "get.boson.chat: couldn't fetch the installer (${res.status}); see ${DOWNLOAD_URL} or ${DOCS_URL}" >&2; exit 1\n`, 502, 'no-store');
  }
  if (req.method === 'HEAD') return shell(null);
  if (kind !== 'app') return shell(res.body);
  const text = await res.text();
  if (!text.includes(MODE_LINE)) {
    return shell(`echo "get.boson.chat: the app installer isn't available right now; see ${DOWNLOAD_URL}" >&2; exit 1\n`, 502, 'no-store');
  }
  return shell(text.replace(MODE_LINE, 'BOSON_MODE=${BOSON_MODE:-app}'));
}

function page() {
  const html = `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Install Boson</title>
<meta name="description" content="Install the Boson app on Linux, or a self-hosted Boson server, with one command.">
<style>
:root{color-scheme:dark;--bg:#070709;--fg:#e8e8ec;--muted:#9a9aa6;--box:#15151b;--border:#2a2a33;--accent:#f08a24}
*{box-sizing:border-box}body{margin:0;min-height:100vh;display:grid;place-items:center;background:var(--bg);color:var(--fg);font:16px/1.55 Inter,system-ui,sans-serif;padding:24px 16px}
main{max-width:660px;width:100%;display:grid;gap:28px}h1{font:600 28px/1.2 "JetBrains Mono",ui-monospace,monospace;margin:0}
h2{font:600 17px/1.3 Inter,system-ui,sans-serif;margin:0 0 6px}
section{display:grid;gap:10px}
p{color:var(--muted);margin:0}a{color:var(--accent)}
.cmd{display:flex;gap:8px;align-items:center;background:var(--box);border:1px solid var(--border);border-radius:8px;padding:12px 12px 12px 16px;overflow-x:auto}
code{font:14px/1.4 "JetBrains Mono",ui-monospace,monospace;white-space:nowrap;flex:1}
button{font:500 13px Inter,system-ui,sans-serif;background:var(--accent);color:#000;border:0;border-radius:6px;padding:8px 12px;cursor:pointer;flex:none}
button:focus-visible{outline:2px solid var(--fg);outline-offset:2px}
ol{color:var(--muted);padding-left:20px;margin:0}li{margin:4px 0}
.foot{font-size:14px}
</style></head><body><main>
<div><h1>Install Boson</h1></div>
<section>
<div><h2>The app, on Linux</h2>
<p>Chat, voice and video from your desktop. Installs the few system packages it needs (after asking), checks the download, and adds Boson to your app menu. It keeps itself up to date.</p></div>
<div class="cmd"><code>${APP_CMD}</code><button type="button">Copy</button></div>
<p>Ubuntu 22.04+, Debian 12+, Fedora, Arch, openSUSE Tumbleweed, RHEL/Alma/Rocky 10 (x86_64). For Mac, Windows and phones, see <a href="${DOWNLOAD_URL}">downloads</a>.</p>
</section>
<section>
<div><h2>A self-hosted server</h2>
<p>Chat, voice and video for your own community: a new server, or Boson added to the IRC server you already run. On a Linux server, run:</p></div>
<div class="cmd"><code>${SERVER_CMD}</code><button type="button">Copy</button></div>
<ol>
<li>It checks the server, installs Docker if needed, and starts the setup wizard.</li>
<li>Open the address it prints and enter the one-time code.</li>
<li>The wizard sets up your domain, certificates, admin account and features.</li>
</ol>
</section>
<p class="foot">Not sure? <code style="font-size:13px">curl -fsSL https://get.boson.chat | sh</code> asks which one. · <a href="/install.sh">View the script</a> · <a href="${DOCS_URL}">Setup guide</a> · <a href="https://boson.chat">boson.chat</a></p>
</main><script>
for(const b of document.querySelectorAll('.cmd button'))b.onclick=async()=>{try{await navigator.clipboard.writeText(b.previousElementSibling.textContent);b.textContent='Copied';setTimeout(()=>b.textContent='Copy',1500)}catch{}};
</script></body></html>`;
  return new Response(html, {
    headers: { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'public, max-age=300', vary: 'User-Agent, Accept' },
  });
}

export default {
  async fetch(req, _env, _ctx, fetchFn = fetch) {
    if (req.method !== 'GET' && req.method !== 'HEAD') return new Response('method not allowed\n', { status: 405 });
    const kind = route(new URL(req.url).pathname);
    if (!kind) return new Response('not found\n', { status: 404 });
    if (isScriptRequest(req)) return script(req, kind, fetchFn);
    return page();
  },
};
