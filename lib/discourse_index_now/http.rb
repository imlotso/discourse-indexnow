# frozen_string_literal: true

require "net/http"
require "openssl"
require "socket"
require "timeout"
require "uri"

module DiscourseIndexNow
  # Minimal JSON-capable HTTP client on core's FinalDestination::HTTP (a
  # Net::HTTP that refuses internal addresses at connect time). Core stopped
  # bundling the excon gem in late 2026.12, so the plugin must not depend on it.
  module Http
    TIMEOUT = 10

    class Error < StandardError
    end

    # Raised when the server answers with a status the caller did not expect.
    class StatusError < Error
      attr_reader :response

      def initialize(response)
        @response = response
        super("Unexpected HTTP status #{response.status}")
      end
    end

    # Status, headers (case-insensitive lookup) and body of one response.
    Response =
      Struct.new(:status, :headers, :body) do
        def header(name)
          headers[name.to_s.downcase]
        end
      end

    NETWORK_ERRORS = [
      Timeout::Error,
      SocketError,
      SystemCallError,
      IOError,
      EOFError,
      OpenSSL::SSL::SSLError,
      Net::HTTPBadResponse,
      Net::ProtocolError,
      URI::InvalidURIError,
    ].freeze

    def self.get(url, expects:)
      request(FinalDestination::HTTP::Get, url, expects: expects)
    end

    def self.post(url, body:, headers: {}, expects:)
      request(FinalDestination::HTTP::Post, url, body: body, headers: headers, expects: expects)
    end

    def self.request(klass, url, expects:, body: nil, headers: {})
      uri = URI.parse(url)
      req = klass.new(uri)
      headers.each { |name, value| req[name] = value }
      req.body = body if body

      raw =
        FinalDestination::HTTP.start(
          uri.hostname,
          uri.port,
          use_ssl: uri.scheme == "https",
          open_timeout: TIMEOUT,
          read_timeout: TIMEOUT,
          write_timeout: TIMEOUT,
        ) { |http| http.request(req) }

      response =
        Response.new(raw.code.to_i, raw.each_header.to_h { |k, v| [k.downcase, v] }, raw.body)
      raise StatusError.new(response) if Array(expects).exclude?(response.status)
      response
    rescue *NETWORK_ERRORS => e
      raise Error, e.message
    end
  end
end
