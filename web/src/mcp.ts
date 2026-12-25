import { McpServer } from '@modelcontextprotocol/server';
import { createMcpHandler } from 'agents/mcp/server';
import { z } from 'zod';
import { findEntries, formatResults, tagIds } from './entry-search';
import type { IndexedEntry } from './entry-search';
import { withSecurityHeaders } from './headers';
import { securedResponse } from './responses';
import { MCP_PATH } from './routes';

/**
 * The most bytes of a request. The tools take short values, thus a larger body is not from a true
 * client, and the MCP library reads the full body into memory.
 */
const MAX_MCP_BYTES = 64 * 1024;

/**
 * Gives the asset path of the Markdown copy of a post from the path of its page.
 * @param pathname The path of a permalink, a draft preview, or a Markdown copy.
 * @returns The path of `index.md` in the directory of that page.
 */
export function markdownPath(pathname: string): string {
  if (pathname.endsWith('/index.md')) return pathname;
  const dir = pathname.replace(/index\.html$/, '');
  return dir.endsWith('/') ? `${dir}index.md` : `${dir}/index.md`;
}

/** The path of the index of the published posts. source/entries.json.erb makes it. */
const INDEX_PATH = '/entries.json';

/** The text that a client gives to its model at the start of a session. */
const INSTRUCTIONS =
  'The posts of a personal blog about triathlon, in the first person: the author is the athlete. ' +
  'Its race reports are the history of the past races of the athlete: preparation, pacing, ' +
  'nutrition, conditions, and lessons. Find a post with find_entries, then read the full post with ' +
  'get_entry before you use it. An excerpt is only for the selection of a post.';

/** A date parameter of find_entries. */
const dateInput = z.iso.date().optional();

/**
 * Makes a tool error.
 * @param text The message for the model.
 * @returns The tool result.
 */
const toolError = (text: string) => ({
  isError: true,
  content: [{ type: 'text' as const, text }],
});

/**
 * Gets a file from the asset layer for a tool.
 *
 * ⚠️ The library changes an error of a tool into a result for the model, and `onerror` never gets
 * it. Thus this function writes the log.
 * @param env The bindings of the Worker.
 * @param url The URL of the file.
 * @returns The response, which can be a miss.
 */
async function readAsset(env: Env, url: URL): Promise<Response> {
  try {
    return await env.ASSETS.fetch(new Request(url));
  } catch (error) {
    console.error(`mcp: ${url.pathname} failed:`, error);
    throw error;
  }
}

/**
 * Makes the MCP server and its tools. The tools read the asset layer, and they do not send a
 * request through the zone.
 * @param env The bindings of the Worker.
 * @param origin The origin of the request, which makes the URL of the asset request.
 * @returns A new server for one request.
 */
function makeServer(env: Env, origin: string): McpServer {
  const server = new McpServer(
    { name: 'kona', version: '1.1.0' },
    { instructions: INSTRUCTIONS }
  );

  server.registerTool(
    'find_entries',
    {
      title: 'Find blog posts',
      description:
        'Finds published blog posts by words, tag, and publish date. Combine the parameters, or ' +
        'give none to list the newest posts. Each result has the publish date, the title, the ' +
        'path for get_entry, and the summary. A race report has the tag race-reports, and each ' +
        'race has a tag of its own. The publish date of a race report is some days or weeks ' +
        'after the race.',
      inputSchema: z.object({
        query: z
          .string()
          .max(200)
          .optional()
          .describe(
            'Words that must all be in the post. Each one matches the start of a word, thus use ' +
              'the short form: "cramp" also finds "cramps" and "cramping".'
          ),
        tag: z
          .string()
          .max(200)
          .optional()
          .describe(
            'The id or the name of a tag, for example race-reports. It includes the child tags. ' +
              'An unknown tag gives the list of the tags.'
          ),
        from: dateInput.describe('The first publish date, as YYYY-MM-DD.'),
        to: dateInput.describe('The last publish date, as YYYY-MM-DD.'),
        limit: z.number().int().min(1).max(50).default(10),
        offset: z.number().int().min(0).default(0),
      }),
      annotations: { readOnlyHint: true, openWorldHint: false },
    },
    async ({ limit, offset, ...filters }) => {
      const res = await readAsset(env, new URL(INDEX_PATH, origin));
      if (!res.ok) {
        console.error(`mcp: ${INDEX_PATH} gave a ${res.status}`);
        return toolError('The index of the posts is not available.');
      }
      const entries = (await res.json()) as IndexedEntry[];

      const results = findEntries(entries, filters);
      if (results === 'unknown-tag') {
        return toolError(
          `No tag "${filters.tag}". The tags are: ${tagIds(entries).join(', ')}`
        );
      }
      return {
        content: [
          { type: 'text', text: formatResults(results, limit, offset) },
        ],
      };
    }
  );

  server.registerTool(
    'get_entry',
    {
      title: 'Get a blog post as Markdown',
      description:
        'Gets the Markdown source of a blog post or a draft preview from its URL. ' +
        'The result is the exact text of the post, with YAML front matter.',
      inputSchema: z.object({
        url: z
          .string()
          .min(1)
          .describe(
            'The URL or the path of the post, for example /2026/01/01/slug/ or /id/<entry id>/.'
          ),
      }),
      annotations: { readOnlyHint: true, openWorldHint: false },
    },
    async ({ url }) => {
      let pathname: string;
      try {
        pathname = new URL(url, origin).pathname;
      } catch {
        return toolError(`Not a valid URL: ${url}`);
      }

      // The 404 of the asset layer is an HTML page, thus only the status tells a miss.
      const res = await readAsset(env, new URL(markdownPath(pathname), origin));
      if (!res.ok) {
        return toolError(`No post at ${url}`);
      }
      return { content: [{ type: 'text', text: await res.text() }] };
    }
  );

  return server;
}

/**
 * Serves the stateless MCP endpoint.
 * @param request The request to the MCP path.
 * @param env The bindings of the Worker.
 * @param ctx The execution context of the request.
 * @returns The MCP response with the security headers, or a 413.
 */
export async function handleMcp(
  request: Request,
  env: Env,
  ctx: ExecutionContext
): Promise<Response> {
  if (Number(request.headers.get('content-length') ?? 0) > MAX_MCP_BYTES) {
    return securedResponse('', { status: 413 });
  }

  const { origin } = new URL(request.url);
  const response = await createMcpHandler(() => makeServer(env, origin), {
    route: MCP_PATH,
    corsOptions: false,
    // The library answers a failure with a JSON-RPC error and writes no log by itself.
    onerror: (error) => console.error('mcp:', error),
  })(request, env, ctx);
  return new Response(response.body, {
    status: response.status,
    statusText: response.statusText,
    headers: withSecurityHeaders(new Headers(response.headers)),
  });
}
