# A stand-in for Mercury's API (Mercury::Client.transport): answers each
# path from a hash of canned JSON bodies and records what was asked.
class FakeMercury
  attr_reader :requests

  # routes: { "/accounts" => { "accounts" => [...] }, ... } or a status Integer.
  def initialize(routes = {})
    @routes = routes
    @requests = []
  end

  def call(request, uri)
    @requests << [ request, uri ]
    path = uri.path.delete_prefix("/api/v1")
    answer = @routes.fetch(path) { { path.delete_prefix("/") => [] } }
    return [ answer, {}, "{}" ] if answer.is_a?(Integer)

    [ 200, {}, answer.to_json ]
  end

  def install
    Mercury::Client.transport = self
    yield self
  ensure
    Mercury::Client.transport = nil
  end
end
