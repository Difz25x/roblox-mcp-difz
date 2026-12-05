const { getMcpSdk } = require('./sdk-scanner');
const { McpHandler } = require('./mcp-handler');

const {
    Server,
    StdioServerTransport,
    ListToolsRequestSchema,
    CallToolRequestSchema,
    ListResourcesRequestSchema,
    ReadResourceRequestSchema,
    ListPromptsRequestSchema,
    GetPromptRequestSchema,
} = getMcpSdk();

function unwrapMcpResult(res: { result?: any; error?: { code: number; message: string } }): any {
    if (res && res.error) {
        throw new Error(res.error.message || `MCP error ${res.error.code}`);
    }
    return res ? res.result : undefined;
}

/**
 * Initialize an MCP SDK Server backed by either an existing McpHandler / HTTP forwarder
 * or the legacy (queue, tools, sessions, proc) positional arguments.
 */
function initMcpServer(handlerOrQueue: any, tools?: any, sessions?: any, proc?: any) {
    const handler = (handlerOrQueue && typeof handlerOrQueue.handleMessage === 'function')
        ? handlerOrQueue
        : new McpHandler(handlerOrQueue, tools, sessions, proc);

    const server = new Server(
        { name: 'roblox-difz', version: '1.0.0' },
        { capabilities: { tools: {}, resources: {}, prompts: {} } },
    );

    server.setRequestHandler(ListToolsRequestSchema, async () =>
        unwrapMcpResult(await handler.handleMessage({ method: 'tools/list' }))
    );

    server.setRequestHandler(CallToolRequestSchema, async (request: any) =>
        unwrapMcpResult(await handler.handleMessage({ method: 'tools/call', params: request.params }))
    );

    server.setRequestHandler(ListResourcesRequestSchema, async () =>
        unwrapMcpResult(await handler.handleMessage({ method: 'resources/list' }))
    );

    server.setRequestHandler(ReadResourceRequestSchema, async (request: any) =>
        unwrapMcpResult(await handler.handleMessage({ method: 'resources/read', params: request.params }))
    );

    server.setRequestHandler(ListPromptsRequestSchema, async () =>
        unwrapMcpResult(await handler.handleMessage({ method: 'prompts/list' }))
    );

    server.setRequestHandler(GetPromptRequestSchema, async (request: any) =>
        unwrapMcpResult(await handler.handleMessage({ method: 'prompts/get', params: request.params }))
    );

    return server;
}

module.exports = { initMcpServer, Server, StdioServerTransport };
