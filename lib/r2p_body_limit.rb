require "stringio"

# Rails parses parameters before controller callbacks, including log filters.
# Bound the request before that parser sees it, even without Content-Length.
class R2pBodyLimit
  MAX_BYTES = 4 * 1024 * 1024

  def initialize(app)
    @app = app
  end

  def call(env)
    path = env["PATH_INFO"]
    method = env["REQUEST_METHOD"]
    if ENV["R2P_EVALUATIONS_ONLY"] == "true"
      allowed = method == "POST" && path == "/evaluations"
      allowed ||= method == "GET" && path.match?(/\A\/evaluations\/(?:capabilities|health|[0-9a-f]{64})\z/)
      return [404, {"Content-Length" => "0"}, []] unless allowed
    end
    return @app.call(env) unless method == "POST" && path.match?(/\A\/evaluations(?:\.json)?\/?\z/)
    return [404, {"Content-Length" => "0"}, []] unless ENV["R2P_ENABLED"] == "true"
    return too_large if env["CONTENT_LENGTH"].to_i > MAX_BYTES
    body = env.fetch("rack.input").read(MAX_BYTES + 1).to_s
    return too_large if body.bytesize > MAX_BYTES
    env["rack.input"] = StringIO.new(body)
    @app.call(env)
  end

  private

  def too_large
    [413, {"Content-Type" => "application/json"}, ['{"error":"payload_too_large"}']]
  end
end
