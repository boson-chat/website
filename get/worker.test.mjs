// node --test get/worker.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import worker, { isScriptRequest, route, SCRIPT_URL, LAUNCHER_URL } from './worker.js';

const launcher = readFileSync(new URL('./boson.sh', import.meta.url), 'utf8');
const req = (ua, accept = '*/*', path = '/', method = 'GET') =>
  new Request('https://get.boson.chat' + path, { method, headers: { 'user-agent': ua, accept } });
const fakeFetch = async (url) => {
  if (url === SCRIPT_URL) return new Response('#!/bin/sh\necho stack\n');
  if (url === LAUNCHER_URL) return new Response(launcher);
  throw new Error('unexpected fetch ' + url);
};

test('command-line clients get a script', () => {
  for (const ua of ['curl/8.5.0', 'Wget/1.21.4', 'fetch libfetch/2.0', 'HTTPie/3.2', 'python-requests/2.31', 'Go-http-client/2.0', ''])
    assert.ok(isScriptRequest(req(ua)), ua);
});
test('browsers get the page', () => {
  const ua = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 Safari/605.1.15';
  assert.equal(isScriptRequest(req(ua, 'text/html,application/xhtml+xml,*/*;q=0.8')), false);
  assert.equal(isScriptRequest(req(ua, 'text/html', '/app')), false);
  for (const p of ['/install.sh', '/app.sh', '/server.sh', '/?raw']) assert.ok(isScriptRequest(req(ua, 'text/html', p)), p);
});
test('routes', () => {
  assert.equal(route('/'), 'launcher');
  assert.equal(route('/install.sh'), 'launcher');
  assert.equal(route('/app'), 'app');
  assert.equal(route('/app/'), 'app');
  assert.equal(route('/app.sh'), 'app');
  assert.equal(route('/server'), 'server');
  assert.equal(route('/server.sh'), 'server');
  assert.equal(route('/nope'), null);
});
test('the launcher, the app preset and the server script', async () => {
  const s = await worker.fetch(req('curl/8.5.0'), {}, {}, fakeFetch);
  assert.match(s.headers.get('content-type'), /shellscript/);
  const body = await s.text();
  assert.equal(body, launcher);
  assert.match(body, /^BOSON_MODE=\$\{BOSON_MODE:-\}$/m);

  const a = await (await worker.fetch(req('curl/8.5.0', '*/*', '/app'), {}, {}, fakeFetch)).text();
  assert.match(a, /^BOSON_MODE=\$\{BOSON_MODE:-app\}$/m);
  assert.doesNotMatch(a, /^BOSON_MODE=\$\{BOSON_MODE:-\}$/m);

  const v = await worker.fetch(req('curl/8.5.0', '*/*', '/server'), {}, {}, fakeFetch);
  assert.equal(await v.text(), '#!/bin/sh\necho stack\n');

  const h = await worker.fetch(req('curl/8.5.0', '*/*', '/app', 'HEAD'), {}, {}, fakeFetch);
  assert.equal(h.status, 200);
  assert.equal(await h.text(), '');
});
test('the page shows both commands', async () => {
  const p = await worker.fetch(req('Mozilla/5.0', 'text/html'), {}, {}, fakeFetch);
  assert.match(p.headers.get('content-type'), /text\/html/);
  const html = await p.text();
  assert.match(html, /curl -fsSL https:\/\/get\.boson\.chat\/app \| sh/);
  assert.match(html, /curl -fsSL https:\/\/get\.boson\.chat\/server \| sudo sh/);
});
test('errors', async () => {
  const bad = await worker.fetch(req('curl/8'), {}, {}, async () => new Response('', { status: 404 }));
  assert.equal(bad.status, 502);
  const noMode = await worker.fetch(req('curl/8', '*/*', '/app'), {}, {}, async () => new Response('#!/bin/sh\n'));
  assert.equal(noMode.status, 502);
  assert.equal((await worker.fetch(new Request('https://get.boson.chat/', { method: 'POST' }))).status, 405);
  assert.equal((await worker.fetch(req('curl/8', '*/*', '/etc/passwd'), {}, {}, fakeFetch)).status, 404);
});
