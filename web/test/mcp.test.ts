import { describe, it, expect } from 'vitest';
import worker from '../src/index';
import { markdownPath } from '../src/mcp';
import securityHeaders from './fixtures/security_headers.json';
import { assetsRecording, makeCtx } from './helpers';

const ORIGIN = 'https://www.example.com';

type ToolResult = {
  isError?: boolean;
  content: { type: string; text: string }[];
};

/**
 * Sends one JSON-RPC request to /mcp through the Worker, and parses the SSE answer.
 * @returns The `result` of the JSON-RPC answer.
 */
async function rpc(
  assets: Env['ASSETS'],
  method: string,
  params: object = {}
): Promise<Record<string, unknown>> {
  const res = await worker.fetch(
    new Request(`${ORIGIN}/mcp`, {
      method: 'POST',
      headers: {
        'content-type': 'application/json',
        accept: 'application/json, text/event-stream',
      },
      body: JSON.stringify({ jsonrpc: '2.0', id: 1, method, params }),
    }),
    { ASSETS: assets } as unknown as Env,
    makeCtx()
  );
  expect(res.status).toBe(200);
  const data = (await res.text())
    .split('\n')
    .find((line) => line.startsWith('data: '));
  return JSON.parse(data!.slice('data: '.length)).result;
}

const callGetEntry = async (url: string, response: () => Response) => {
  const assets = assetsRecording(response);
  const result = (await rpc(assets.binding, 'tools/call', {
    name: 'get_entry',
    arguments: { url },
  })) as unknown as ToolResult;
  return { result, requests: assets.requests };
};

const markdown = () =>
  new Response('---\ntitle: A Race\n---\n\n# A Race\n', { status: 200 });

describe('markdownPath', () => {
  it.each([
    ['/2024/01/01/a-race/', '/2024/01/01/a-race/index.md'],
    ['/2024/01/01/a-race', '/2024/01/01/a-race/index.md'],
    ['/2024/01/01/a-race/index.html', '/2024/01/01/a-race/index.md'],
    ['/2024/01/01/a-race/index.md', '/2024/01/01/a-race/index.md'],
    ['/id/abc123/', '/id/abc123/index.md'],
  ])('maps %s to %s', (input, expected) => {
    expect(markdownPath(input)).toBe(expected);
  });
});

describe('the MCP endpoint (src/mcp)', () => {
  it('lists the get_entry tool', async () => {
    const assets = assetsRecording(markdown);
    const result = await rpc(assets.binding, 'tools/list');
    const tools = result.tools as { name: string }[];
    expect(tools.map((t) => t.name)).toEqual(['get_entry']);
  });

  it('gives the Markdown copy of a permalink', async () => {
    const { result, requests } = await callGetEntry(
      'https://www.example.com/2024/01/01/a-race/?utm=x#top',
      markdown
    );
    expect(result.isError).toBeFalsy();
    expect(result.content[0].text).toBe(
      '---\ntitle: A Race\n---\n\n# A Race\n'
    );
    expect(requests.map((r) => r.url)).toEqual([
      `${ORIGIN}/2024/01/01/a-race/index.md`,
    ]);
  });

  it('gives the Markdown copy of a draft preview from a bare path', async () => {
    const { result, requests } = await callGetEntry('/id/abc123/', markdown);
    expect(result.isError).toBeFalsy();
    expect(requests.map((r) => r.url)).toEqual([
      `${ORIGIN}/id/abc123/index.md`,
    ]);
  });

  it('gives a tool error when the asset layer has no copy', async () => {
    const { result } = await callGetEntry(
      '/2024/01/01/missing/',
      () => new Response('<html>404</html>', { status: 404 })
    );
    expect(result.isError).toBe(true);
    expect(result.content[0].text).toContain('/2024/01/01/missing/');
  });

  it.each(['GET', 'POST'])(
    'puts the security headers on a %s',
    async (method) => {
      const res = await worker.fetch(
        new Request(`${ORIGIN}/mcp`, { method }),
        {} as unknown as Env,
        makeCtx()
      );
      for (const [name, value] of Object.entries(securityHeaders)) {
        expect(res.headers.get(name), name).toBe(value);
      }
    }
  );

  it('refuses a large body', async () => {
    const res = await worker.fetch(
      new Request(`${ORIGIN}/mcp`, {
        method: 'POST',
        headers: { 'content-length': String(64 * 1024 + 1) },
        body: 'x',
      }),
      {} as unknown as Env,
      makeCtx()
    );
    expect(res.status).toBe(413);
  });
});
