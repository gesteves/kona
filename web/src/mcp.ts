import { McpServer } from '@modelcontextprotocol/server';
import { createMcpHandler } from 'agents/mcp/server';
import { z } from 'zod';
import { withSecurityHeaders } from './headers';
import { securedResponse } from './responses';
import { MCP_PATH } from './routes';

/**
 * The most bytes of a request. The one tool takes a URL, thus a larger body is not from a true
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

/**
 * Makes the MCP server and its one tool. The tool reads the Markdown copy from the asset layer, and
 * it does not send a request through the zone.
 * @param env The bindings of the Worker.
 * @param origin The origin of the request, which makes the URL of the asset request.
 * @returns A new server for one request.
 */
function makeServer(env: Env, origin: string): McpServer {
  const server = new McpServer({ name: 'kona', version: '1.0.0' });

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
        return {
          isError: true,
          content: [{ type: 'text', text: `Not a valid URL: ${url}` }],
        };
      }

      // The 404 of the asset layer is an HTML page, thus only the status tells a miss.
      const res = await env.ASSETS.fetch(
        new Request(new URL(markdownPath(pathname), origin))
      );
      if (!res.ok) {
        return {
          isError: true,
          content: [{ type: 'text', text: `No post at ${url}` }],
        };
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
  })(request, env, ctx);
  return new Response(response.body, {
    status: response.status,
    statusText: response.statusText,
    headers: withSecurityHeaders(new Headers(response.headers)),
  });
}
