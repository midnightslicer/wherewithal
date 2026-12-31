# /mcp: the MCP server (Streamable HTTP), for clients that speak MCP
# (the Gemini app, Claude, Cursor…). Same `ww_…` keys as the REST API,
# one budget per key. Stateless: each request carries its own key, so no
# session to keep, and the app stays single-instance as usual.
class McpController < ActionController::API
  def show
    transport = MCP::Server::Transports::StreamableHTTPTransport.new(
      Mcp.build(request),
      stateless: true,
      enable_json_response: true,
      allowed_hosts: [ request.host, request.host_with_port ],
      allowed_origins: :any, # every request carries a bearer key
      token_verifier: Mcp::KeyVerifier.new
    )
    status, headers, body = transport.handle_request(Rack::Request.new(request.env))
    headers.each { |name, value| response.headers[name] = value }
    # Explicit render: assigning response.body alone leaves performed?
    # unset, so Rails would do an implicit render and drop the body.
    render body: body.to_a.join, status: status
  end
end
