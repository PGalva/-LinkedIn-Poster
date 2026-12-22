# frozen_string_literal: true

require "net/http"
require "uri"

module LinkedinPoster
  module LLM
    # O ÚNICO lugar do projeto que abre conexão HTTP com uma IA.
    #
    # Os adapters recebem uma instância disto por injeção de dependência
    # (`http:` no construtor). Nos testes passamos um objeto falso com o mesmo
    # método #post_json — e testamos o adapter inteiro sem internet.
    #
    # Two ways to call an AI:
    #   post_json         -> waits for the whole answer. read_timeout = time for the ENTIRE answer.
    #   post_json_stream  -> the AI sends the answer in small pieces (one JSON per line) as it writes.
    #                        read_timeout = longest SILENCE between pieces, so a slow-but-working
    #                        model never times out; only a stuck one does.
    class HttpTransport
      RawResponse = Data.define(:status, :body)

      NETWORK_ERRORS = [
        Net::OpenTimeout, Net::ReadTimeout, SocketError,
        Errno::ECONNREFUSED, Errno::ECONNRESET, Errno::EHOSTUNREACH
      ].freeze

      attr_reader :read_timeout

      def initialize(open_timeout: 5, read_timeout: 60)
        @open_timeout = open_timeout
        @read_timeout = read_timeout
      end

      def post_json(url, headers:, body:)
        uri, http, request = build_request(url, headers, body)
        response = http.request(request)
        RawResponse.new(status: response.code.to_i, body: response.body.to_s)
      rescue Net::ReadTimeout
        # Connected fine, but the AI took too long to answer (common with local models on CPU).
        raise UnavailableError, "#{uri.host} took longer than #{@read_timeout}s to answer. " \
                                "Local models on CPU are slow: try again (the model stays loaded) " \
                                "or raise the timeout (OLLAMA_TIMEOUT)."
      rescue *NETWORK_ERRORS => e
        raise UnavailableError, "network error calling #{uri.host}: #{e.class}"
      end

      # Yields each non-empty line of a successful (2xx) streamed answer as it arrives.
      # An error answer (4xx/5xx) is not yielded: its body comes back in RawResponse, like post_json.
      def post_json_stream(url, headers:, body:)
        uri, http, request = build_request(url, headers, body)
        status = nil
        error_body = +""
        pending = +""

        http.request(request) do |response|
          status = response.code.to_i
          response.read_body do |chunk|
            next error_body << chunk unless (200..299).cover?(status)

            pending << chunk
            # A chunk can end in the middle of a line: only yield complete lines.
            while (newline = pending.index("\n"))
              line = pending.slice!(0..newline).force_encoding(Encoding::UTF_8).strip
              yield line unless line.empty?
            end
          end
        end

        last = pending.force_encoding(Encoding::UTF_8).strip
        yield last if (200..299).cover?(status) && !last.empty?
        RawResponse.new(status:, body: error_body.force_encoding(Encoding::UTF_8))
      rescue Net::ReadTimeout
        raise UnavailableError, "#{uri.host} went #{@read_timeout}s without sending any text. " \
                                "The model may still be loading or the machine is overloaded: try again " \
                                "(the model stays loaded), use a smaller model or raise OLLAMA_TIMEOUT."
      rescue *NETWORK_ERRORS => e
        raise UnavailableError, "network error calling #{uri.host}: #{e.class}"
      end

      private

      def build_request(url, headers, body)
        uri = URI(url)
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = uri.scheme == "https"
        http.open_timeout = @open_timeout
        http.read_timeout = @read_timeout

        request = Net::HTTP::Post.new(uri, { "content-type" => "application/json" }.merge(headers))
        request.body = JSON.generate(body)
        [uri, http, request]
      end
    end
  end
end
