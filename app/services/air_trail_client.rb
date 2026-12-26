require "net/http"

# Minimal client for AirTrail's REST API (/api/v1, Bearer API key).
class AirTrailClient
  class Error < StandardError
    attr_reader :status, :code

    def initialize(message, status: nil, code: nil)
      super(message)
      @status = status
      @code = code
    end
  end
  class NetworkError < Error; end     # retryable: timeouts, connection refused, 5xx
  class AuthError < Error; end        # 401/403: bad key or missing scope
  class SignInRequired < AuthError; end # a proxy in front of AirTrail wants a sign-in for that address
  class NotFound < Error; end
  class ValidationError < Error; end  # 400/422

  # An address the server won't send to (see #address). Like a bad key, the
  # user has to fix the connection, so it's recorded there and not retried.
  class BlockedAddress < AuthError; end

  # allow_private: may reach addresses on the private network (admins; and
  # hosts listed in AIRTRAIL_ALLOWED_HOSTS for everyone). The server itself
  # and link-local addresses (cloud metadata) are never reached.
  def initialize(base_url:, api_key:, timeout: 20, allow_private: false)
    @base = URI.parse(base_url.to_s.chomp("/"))
    @api_key = api_key
    @timeout = timeout
    @allow_private = allow_private || self.class.allowed_hosts.include?(@base.host.to_s.downcase)
  end

  def self.allowed_hosts = ENV.fetch("AIRTRAIL_ALLOWED_HOSTS", "").split(",").map { _1.strip.downcase }.compact_blank

  # Whether tracks can be sent: a proxy may let through only some addresses.
  def check_track_access
    request(:get, "/api/v1/flights/1/track")
  rescue NotFound, ValidationError, AuthError => e # AirTrail's own answer (the key can't read tracks)
    raise if e.is_a?(SignInRequired)
  end

  def me = request(:get, "/api/v1/me").fetch("data")

  def search_airports(query) = request(:get, "/api/v1/airports", query: { query: query }).fetch("data")
  def search_aircraft(query) = request(:get, "/api/v1/aircraft", query: { query: query }).fetch("data")

  # Yields every flight the key's user owns (follows cursor pagination).
  def each_flight
    cursor = nil
    loop do
      q = { scope: "mine", limit: 100 }
      q[:cursor] = cursor if cursor
      page = request(:get, "/api/v1/flights", query: q)
      page.fetch("data").each { yield _1 }
      cursor = page.dig("page", "nextCursor")
      break unless cursor
    end
  end

  def create_flight(body) = request(:post, "/api/v1/flights", body: body).dig("data", "id")
  def update_flight(id, body) = request(:put, "/api/v1/flights/#{Integer(id)}", body: body)

  # The flight, with a summary of its track (or nil): pointCount, sourceFormat, sourceName.
  def flight(id) = request(:get, "/api/v1/flights/#{Integer(id)}").fetch("data")
  def set_track(id, track) = request(:put, "/api/v1/flights/#{Integer(id)}/track", body: track)
  def delete_track(id) = request(:delete, "/api/v1/flights/#{Integer(id)}/track")

  def delete_flight(id)
    request(:delete, "/api/v1/flights/#{Integer(id)}")
  rescue NotFound
    nil # already gone
  end

  private

  def request(method, path, query: nil, body: nil)
    uri = @base.dup
    uri.path = "#{@base.path}#{path}"
    uri.query = URI.encode_www_form(query) if query
    req = Net::HTTP.const_get(method.to_s.capitalize).new(uri)
    req["Authorization"] = "Bearer #{@api_key}"
    req["Accept"] = "application/json"
    if body
      req["Content-Type"] = "application/json"
      req.body = JSON.generate(body)
    end

    http = Net::HTTP.new(uri.host, uri.port)
    http.ipaddr = address(uri.host) # connect to the address that was checked (the name can't be re-pointed in between)
    http.use_ssl = uri.scheme == "https"
    http.open_timeout = http.read_timeout = @timeout
    response = http.start { _1.request(req) }
    raise SignInRequired, I18n.t("services.air_trail.sign_in_required", path: path.gsub(/\d+/, "…").sub("v…", "v1")) if response.is_a?(Net::HTTPRedirection)
    handle(response)
  rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError, EOFError, IOError => e
    raise NetworkError, I18n.t("services.air_trail.can_t_reach_airtrail_at", host: @base.host, message: e.message)
  end

  # The address to connect to (see OutboundAddress).
  def address(host)
    OutboundAddress.resolve!(host, allow_private: @allow_private)
  rescue OutboundAddress::Blocked => e
    raise BlockedAddress, I18n.t("services.air_trail.blocked_#{e.reason}", host: host)
  end

  def handle(response)
    status = response.code.to_i
    json = begin
      response.body.to_s.empty? ? {} : JSON.parse(response.body)
    rescue JSON::ParserError
      {}
    end
    return json if status.between?(200, 299)

    error = json["error"].is_a?(Hash) ? json["error"] : {}
    message = [ error["message"] || "HTTP #{status}", details(error["details"]) ].compact.join(": ")
    # Asked about a flight that's gone, or isn't the user's, AirTrail says the
    # key needs flight.….any. The key is fine: .own covers the user's flights.
    status = 404 if status == 403 && error["message"].to_s.match?(/\bflight\.\w+\.any\b/)
    klass = case status
    when 401, 403 then AuthError
    when 404 then NotFound
    when 400, 409, 422 then ValidationError
    else NetworkError
    end
    raise klass.new("AirTrail: #{message}", status: status, code: error["code"])
  end

  def details(list)
    return nil unless list.is_a?(Array) && list.any?
    list.first(3).map { |d| [ Array(d["path"]).join("."), d["message"] ].compact_blank.join(" ") }.join("; ")
  end
end
