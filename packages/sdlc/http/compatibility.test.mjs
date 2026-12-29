import assert from 'node:assert/strict';
import { once } from 'node:events';
import { createServer } from 'node:http';
import test from 'node:test';

async function startProvider(t, version) {
  const catalogs = new Map([
    ['en', { text: 'Morning', revision: 1 }],
    ['de', { text: 'Guten Morgen', revision: 1 }],
  ]);
  const requests = [];
  const endpoint = createServer((request, response) => {
    const url = new URL(request.url, 'http://localhost');
    const language = url.searchParams.get('language');
    const catalog = catalogs.get(language);
    if (request.method !== 'GET' || url.pathname !== '/catalog' || !catalog) {
      response.writeHead(404).end();
      return;
    }

    const headers = { 'Cache-Control': 'no-cache' };
    const validator = request.headers['if-none-match'];
    if (version === 'v2') {
      headers.ETag = `"${language}-${catalog.revision}"`;
    }
    const status = headers.ETag && validator === headers.ETag ? 304 : 200;
    requests.push({ language, validator, status });

    if (status === 304) {
      response.writeHead(status, headers).end();
      return;
    }
    response.writeHead(status, { ...headers, 'Content-Type': 'application/json' });
    response.end(JSON.stringify({ text: catalog.text }));
  });

  endpoint.listen(0, '127.0.0.1');
  await once(endpoint, 'listening');
  t.after(() => new Promise((resolve, reject) => {
    endpoint.close(error => error ? reject(error) : resolve());
  }));

  return {
    requests,
    switchVersion(next) {
      version = next;
    },
    edit(language, text) {
      const { revision } = catalogs.get(language);
      catalogs.set(language, { text, revision: revision + 1 });
    },
    url(language) {
      return `http://127.0.0.1:${endpoint.address().port}/catalog?language=${language}`;
    },
  };
}

function createConsumer(provider, version) {
  const view = new Map();
  const storedResponses = new Map();

  return {
    async read(language, { refresh = false } = {}) {
      const url = provider.url(language);
      if (refresh && version === 'v2') {
        view.delete(url);
      }
      if (view.has(url)) {
        return view.get(url);
      }

      // Model the HTTP cache branch for a previously stored response.
      const stored = storedResponses.get(url);
      const headers = stored ? { 'If-None-Match': stored.tag } : {};
      const response = await fetch(url, { headers });
      let text;
      if (response.status === 304) {
        assert.ok(stored, '304 requires a stored response in this replay');
        text = stored.text;
      } else {
        assert.equal(response.status, 200);
        ({ text } = await response.json());
        const tag = response.headers.get('etag');
        if (tag) {
          storedResponses.set(url, { tag, text });
        } else {
          storedResponses.delete(url);
        }
      }
      view.set(url, text);
      return text;
    },
  };
}

test('provider v2 satisfies the conditional GET contract on the wire', async t => {
  const provider = await startProvider(t, 'v2');
  const url = provider.url('en');
  const first = await fetch(url);
  assert.equal(first.status, 200);
  assert.equal(first.headers.get('cache-control'), 'no-cache');
  const tag = first.headers.get('etag');
  assert.ok(tag);
  const original = await first.json();

  const headers = { 'If-None-Match': tag };
  const unchanged = await fetch(url, { headers });
  assert.equal(unchanged.status, 304);
  assert.equal(unchanged.headers.get('etag'), tag);
  assert.equal((await unchanged.arrayBuffer()).byteLength, 0);

  const revised = `${original.text}, everyone`;
  provider.edit('en', revised);
  const changed = await fetch(url, { headers });
  assert.equal(changed.status, 200);
  const newTag = changed.headers.get('etag');
  assert.ok(newTag);
  assert.notEqual(newTag, tag);
  assert.deepEqual(await changed.json(), { text: revised });
});

for (const providerVersion of ['v2', 'v1']) {
  test(`consumer v2 refreshes with provider ${providerVersion}`, async t => {
    const provider = await startProvider(t, providerVersion);
    const consumer = createConsumer(provider, 'v2');
    const original = await consumer.read('en');
    assert.equal(await consumer.read('en', { refresh: true }), original);
    assert.deepEqual(provider.requests.map(({ status }) => status),
      providerVersion === 'v2' ? [200, 304] : [200, 200]);

    const revised = `${original}, everyone`;
    provider.edit('en', revised);
    assert.equal(await consumer.read('en', { refresh: true }), revised);
    assert.equal(provider.requests.at(-1).status, 200);

    assert.equal(await consumer.read('de'), 'Guten Morgen');
    assert.deepEqual(provider.requests.at(-1), {
      language: 'de', validator: undefined, status: 200,
    });
    const requestCount = provider.requests.length;
    assert.equal(await consumer.read('en'), revised);
    assert.equal(provider.requests.length, requestCount);
  });
}

for (const providerVersion of ['v1', 'v2']) {
  test(`the previous consumer skips refresh with provider ${providerVersion}`, async t => {
    const provider = await startProvider(t, providerVersion);
    const consumer = createConsumer(provider, 'v1');
    const original = await consumer.read('en');
    const revised = `${original}, everyone`;
    provider.edit('en', revised);

    assert.equal(await consumer.read('en', { refresh: true }), original);
    assert.equal(provider.requests.length, 1, 'application reuse bypassed HTTP');

    const direct = await fetch(provider.url('en'));
    assert.equal(direct.status, 200);
    assert.deepEqual(await direct.json(), { text: revised });
  });
}

test('an open page survives a provider rollback and a second upgrade', async t => {
  const provider = await startProvider(t, 'v2');
  const consumer = createConsumer(provider, 'v2');
  const refresh = () => consumer.read('en', { refresh: true });
  const first = await consumer.read('en');
  assert.equal(await refresh(), first);
  const oldTag = provider.requests.at(-1).validator;
  assert.ok(oldTag);

  provider.switchVersion('v1');
  provider.edit('en', 'Edited on the old provider');
  assert.equal(await refresh(), 'Edited on the old provider');
  assert.deepEqual(provider.requests.at(-1), { language: 'en', validator: oldTag, status: 200 });

  // The untagged response replaced the previous representation.
  provider.switchVersion('v2');
  provider.edit('en', 'Edited after upgrading again');
  assert.equal(await refresh(), 'Edited after upgrading again');
  assert.deepEqual(provider.requests.at(-1), { language: 'en', validator: undefined, status: 200 });
  assert.equal(await refresh(), 'Edited after upgrading again');
  assert.equal(provider.requests.at(-1).status, 304);
  assert.notEqual(provider.requests.at(-1).validator, oldTag);
});
