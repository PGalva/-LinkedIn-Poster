# frozen_string_literal: true

module LinkedinPoster
  module LLM
    module Adapters
      # Local model via Ollama (free, no key). Great for development without
      # spending credits — and proof that the port works with any AI.
      #
      # OLLAMA_URL depends on where Ollama runs:
      #   - Compose service (--profile ollama): http://ollama:11434
      #   - Installed on your machine, API in Docker: http://host.docker.internal:11434
      #   - Both on your machine, no Docker: http://localhost:11434
      #
      # Tuning for slow machines (all optional, see .env.example):
      #   OLLAMA_STREAM      true (default): receive the answer token by token. OLLAMA_TIMEOUT then
      #                      means "longest silence", not "whole answer", so slow CPUs stop timing out.
      #   OLLAMA_TIMEOUT     seconds (default 300). Streaming: max wait for the first/next piece of text.
      #   OLLAMA_KEEP_ALIVE  how long the model stays in memory (default 30m); loading it is the slow part.
      #   OLLAMA_NUM_THREAD  CPU threads the model may use. Leave 1 free so the computer stays usable.
      #   OLLAMA_NUM_CTX     context window in tokens. Smaller = less RAM and faster; too small cuts the prompt.
      class Ollama < Base
        def initialize(model: ENV.fetch("OLLAMA_MODEL", "llama3.2"),
                       base_url: ENV.fetch("OLLAMA_URL", "http://localhost:11434"),
                       http: HttpTransport.new(read_timeout: Integer(ENV.fetch("OLLAMA_TIMEOUT", "300"))),
                       keep_alive: ENV.fetch("OLLAMA_KEEP_ALIVE", "30m"),
                       stream: ENV.fetch("OLLAMA_STREAM", "true") != "false",
                       num_thread: ENV["OLLAMA_NUM_THREAD"],
                       num_ctx: ENV["OLLAMA_NUM_CTX"])
          @keep_alive = keep_alive
          @base_url = base_url.chomp("/")
          @stream = stream
          @num_thread = positive_integer(num_thread, "OLLAMA_NUM_THREAD")
          @num_ctx = positive_integer(num_ctx, "OLLAMA_NUM_CTX")
          super(model:, http:)
        end

        def provider_name = "ollama"

        # Streaming path. Falls back to the regular one-shot request (Base#complete) when streaming
        # is off or the transport can't stream (e.g. the FakeHttp used in tests).
        def complete(prompt)
          return super unless @stream && @http.respond_to?(:post_json_stream)

          text = +""
          final = nil
          raw = @http.post_json_stream(endpoint, headers:, body: build_body(prompt, stream: true)) do |line|
            piece = JSON.parse(line)
            # Ollama reports problems that happen mid-answer (e.g. out of memory) as {"error": "..."}.
            raise UnavailableError, "ollama stopped while writing: #{piece['error']}" if piece["error"]

            text << piece.dig("message", "content").to_s
            final = piece if piece["done"]
          end
          raise_for_status!(raw)
          raise InvalidResponseError, "ollama returned empty text" if text.strip.empty?

          Response.new(text:, provider: provider_name, model: @model, usage: extract_usage(final || {}))
        rescue JSON::ParserError => e
          raise InvalidResponseError, "ollama returned invalid JSON: #{e.message}"
        end

        private

        def endpoint = "#{@base_url}/api/chat"

        def build_body(prompt, stream: false)
          {
            model: @model,
            stream:,
            # Small local models often wrap JSON in prose; this forces valid JSON.
            format: "json",
            # Keep the model in memory between requests: loading it is the slowest part on CPU.
            keep_alive: @keep_alive,
            options: options_for(prompt),
            messages: [
              { role: "system", content: prompt.system },
              { role: "user", content: prompt.user }
            ]
          }
        end

        def options_for(prompt)
          { temperature: prompt.temperature, num_predict: prompt.max_tokens,
            num_thread: @num_thread, num_ctx: @num_ctx }.compact
        end

        def extract_text(json) = json.dig("message", "content")

        # Token counts and speed from Ollama's last message. eval_duration is in nanoseconds.
        def extract_usage(json)
          return nil unless json["eval_count"]

          seconds = json["eval_duration"].to_f / 1_000_000_000
          {
            "input_tokens" => json["prompt_eval_count"],
            "output_tokens" => json["eval_count"],
            "tokens_per_second" => seconds.positive? ? (json["eval_count"] / seconds).round(1) : nil
          }.compact
        end

        # A model that was never downloaded is the most common Ollama mistake: say how to fix it.
        def raise_for_status!(raw)
          if raw.status == 404 && raw.body.to_s.include?("not found")
            raise ConfigurationError, "ollama has no model '#{@model}'. Download it with: " \
                                      "docker compose exec ollama ollama pull #{@model}"
          end

          super
        end

        def positive_integer(value, name)
          return nil if value.nil? || value.to_s.strip.empty?

          number = Integer(value, exception: false)
          raise ConfigurationError, "#{name} must be a positive whole number (got #{value.inspect})" unless number&.positive?

          number
        end
      end
    end
  end
end
