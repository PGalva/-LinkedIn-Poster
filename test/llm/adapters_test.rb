# frozen_string_literal: true

require_relative "../test_helper"
require "socket"

# TESTE DE CONTRATO: todo adapter novo precisa passar por aqui.
# É isto que garante que "trocar de IA não quebra o sistema".
module LLMContract
  def test_contract_complete_returns_response_with_text
    response = adapter(http: TestSupport::FakeHttp.new(body: success_body)).complete(sample_prompt)

    assert_kind_of LinkedinPoster::LLM::Response, response
    assert_equal "olá", response.text
    assert_equal adapter(http: TestSupport::FakeHttp.new).provider_name, response.provider
  end

  def test_contract_429_becomes_rate_limited_error
    assert_raises(LinkedinPoster::LLM::RateLimitedError) do
      adapter(http: TestSupport::FakeHttp.new(status: 429)).complete(sample_prompt)
    end
  end

  def test_contract_5xx_becomes_unavailable_error
    assert_raises(LinkedinPoster::LLM::UnavailableError) do
      adapter(http: TestSupport::FakeHttp.new(status: 503)).complete(sample_prompt)
    end
  end

  def test_contract_4xx_becomes_request_error
    assert_raises(LinkedinPoster::LLM::RequestError) do
      adapter(http: TestSupport::FakeHttp.new(status: 400, body: { error: "bad" })).complete(sample_prompt)
    end
  end

  def test_contract_garbage_body_becomes_invalid_response_error
    assert_raises(LinkedinPoster::LLM::InvalidResponseError) do
      adapter(http: TestSupport::FakeHttp.new(body: "<html>oops</html>")).complete(sample_prompt)
    end
  end

  def sample_prompt
    LinkedinPoster::Domain::Prompt.new(system: "seja breve", user: "diga olá", max_tokens: 50)
  end
end

class AnthropicAdapterTest < Minitest::Test
  include TestSupport
  include LLMContract

  def adapter(http:) = LLM::Adapters::Anthropic.new(api_key: "sk-test", model: "claude-test", http:)
  def success_body = { content: [{ type: "text", text: "olá" }], usage: { input_tokens: 3 } }

  def test_sends_system_outside_messages_and_auth_headers
    http = FakeHttp.new(body: success_body)
    adapter(http:).complete(sample_prompt)

    assert_equal "https://api.anthropic.com/v1/messages", http.last[:url]
    assert_equal "sk-test", http.last[:headers]["x-api-key"]
    assert_equal "seja breve", http.last[:body][:system]
    assert_equal [{ role: "user", content: "diga olá" }], http.last[:body][:messages]
    assert_equal 50, http.last[:body][:max_tokens]
  end

  def test_missing_api_key_fails_fast
    assert_raises(LLM::ConfigurationError) { LLM::Adapters::Anthropic.new(api_key: "", http: TestSupport::FakeHttp.new) }
  end
end

class OpenAIAdapterTest < Minitest::Test
  include TestSupport
  include LLMContract

  def adapter(http:) = LLM::Adapters::OpenAI.new(api_key: "sk-test", model: "gpt-test", base_url: "https://api.openai.com/v1", http:)
  def success_body = { choices: [{ message: { content: "olá" } }] }

  def test_sends_system_as_first_message
    http = FakeHttp.new(body: success_body)
    adapter(http:).complete(sample_prompt)

    assert_equal "https://api.openai.com/v1/chat/completions", http.last[:url]
    assert_equal "Bearer sk-test", http.last[:headers]["authorization"]
    assert_equal "system", http.last[:body][:messages].first[:role]
  end

  def test_base_url_allows_openai_compatible_providers
    http = FakeHttp.new(body: success_body)
    LLM::Adapters::OpenAI.new(api_key: "k", model: "m", base_url: "https://api.groq.com/openai/v1/", http:)
                         .complete(sample_prompt)

    assert_equal "https://api.groq.com/openai/v1/chat/completions", http.last[:url]
  end
end

class OllamaAdapterTest < Minitest::Test
  include TestSupport
  include LLMContract

  # Explicit values: the test must not depend on the OLLAMA_* variables in .env.
  def adapter(http:)
    LLM::Adapters::Ollama.new(model: "llama-test", base_url: "http://localhost:11434", http:,
                              stream: true, num_thread: nil, num_ctx: nil)
  end
  def success_body = { message: { role: "assistant", content: "olá" } }

  # Plays back an Ollama stream: one JSON per line, as the real /api/chat sends with stream: true.
  class FakeStreamHttp
    attr_reader :last

    def initialize(lines, status: 200, body: "")
      @lines = lines
      @status = status
      @body = body
    end

    def post_json_stream(url, headers:, body:)
      @last = { url:, headers:, body: }
      @lines.each { |line| yield JSON.generate(line) } if (200..299).cover?(@status)
      LinkedinPoster::LLM::HttpTransport::RawResponse.new(status: @status, body: @body)
    end
  end

  def stream_lines
    [
      { message: { content: "{\"comment\": " }, done: false },
      { message: { content: "\"olá\"}" }, done: false },
      { message: { content: "" }, done: true, prompt_eval_count: 812, eval_count: 40, eval_duration: 8_000_000_000 }
    ]
  end

  def test_without_a_streaming_transport_asks_for_one_json_answer
    http = FakeHttp.new(body: success_body)
    adapter(http:).complete(sample_prompt)

    assert_equal false, http.last[:body][:stream]
    assert_equal "http://localhost:11434/api/chat", http.last[:url]
  end

  def test_asks_for_json_output
    http = FakeHttp.new(body: success_body)
    adapter(http:).complete(sample_prompt)

    assert_equal "json", http.last[:body][:format]
  end

  def test_streams_and_joins_the_pieces
    http = FakeStreamHttp.new(stream_lines)
    response = adapter(http:).complete(sample_prompt)

    assert_equal true, http.last[:body][:stream]
    assert_equal "{\"comment\": \"olá\"}", response.text
    assert_equal({ "input_tokens" => 812, "output_tokens" => 40, "tokens_per_second" => 5.0 }, response.usage)
  end

  def test_streaming_can_be_turned_off
    http = FakeStreamHttp.new(stream_lines)
    def http.post_json(url, headers:, body:) # rubocop:disable Lint/UnusedMethodArgument
      @last = { url:, body: }
      LinkedinPoster::LLM::HttpTransport::RawResponse.new(status: 200, body: JSON.generate(message: { content: "oi" }))
    end

    response = LLM::Adapters::Ollama.new(model: "m", base_url: "http://x:1", http:, stream: false).complete(sample_prompt)

    assert_equal "oi", response.text
    assert_equal false, http.last[:body][:stream]
  end

  def test_error_in_the_middle_of_the_stream
    http = FakeStreamHttp.new([{ message: { content: "Hel" }, done: false }, { error: "out of memory" }])

    error = assert_raises(LLM::UnavailableError) { adapter(http:).complete(sample_prompt) }
    assert_match(/out of memory/, error.message)
  end

  def test_model_not_downloaded_says_how_to_fix_it
    http = FakeStreamHttp.new([], status: 404, body: '{"error":"model \"llama-test\" not found, try pulling it first"}')

    error = assert_raises(LLM::ConfigurationError) { adapter(http:).complete(sample_prompt) }
    assert_match(/ollama pull llama-test/, error.message)
  end

  def test_cpu_and_memory_options_only_when_set
    http = FakeHttp.new(body: success_body)
    adapter(http:).complete(sample_prompt)
    refute http.last[:body][:options].key?(:num_thread)
    refute http.last[:body][:options].key?(:num_ctx)

    LLM::Adapters::Ollama.new(model: "m", base_url: "http://x:1", http:, num_thread: "3", num_ctx: "4096")
                         .complete(sample_prompt)
    assert_equal 3, http.last[:body][:options][:num_thread]
    assert_equal 4096, http.last[:body][:options][:num_ctx]
  end

  def test_invalid_thread_count_is_a_configuration_error
    assert_raises(LLM::ConfigurationError) do
      LLM::Adapters::Ollama.new(model: "m", base_url: "http://x:1", http: FakeHttp.new, num_thread: "three")
    end
  end
end

# Real sockets, no internet: a tiny local server sends an answer in uneven chunks
# to prove the transport only yields whole lines.
class HttpTransportStreamTest < Minitest::Test
  include TestSupport

  def serve(*chunks, status: "200 OK")
    server = TCPServer.new("127.0.0.1", 0)
    thread = Thread.new do
      client = server.accept
      headers = client.gets("\r\n\r\n")                    # request line + headers
      client.read(headers[/content-length: (\d+)/i, 1].to_i)  # read (and ignore) the body
      client.write("HTTP/1.1 #{status}\r\nContent-Type: application/x-ndjson\r\nConnection: close\r\n\r\n")
      chunks.each { |c| client.write(c); client.flush; sleep 0.01 }
      client.close
    end
    yield "http://127.0.0.1:#{server.addr[1]}/api/chat"
  ensure
    thread&.join(2)
    server&.close
  end

  def test_yields_complete_lines_across_chunks
    lines = []
    serve(%({"a":1}\n{"b"), %(:2}\n), %({"c":"é"})) do |url|
      raw = LLM::HttpTransport.new(read_timeout: 2).post_json_stream(url, headers: {}, body: {}) { |l| lines << l }
      assert_equal 200, raw.status
    end

    assert_equal [%({"a":1}), %({"b":2}), %({"c":"é"})], lines
  end

  def test_error_status_returns_body_without_yielding
    lines = []
    raw = nil
    serve(%({"error":"model not found"}), status: "404 Not Found") do |url|
      raw = LLM::HttpTransport.new(read_timeout: 2).post_json_stream(url, headers: {}, body: {}) { |l| lines << l }
    end

    assert_empty lines
    assert_equal 404, raw.status
    assert_match(/not found/, raw.body)
  end
end

class RegistryTest < Minitest::Test
  include TestSupport

  def test_builds_adapter_by_name
    assert_instance_of LLM::Adapters::Fake, LLM.build("fake")
    assert_instance_of LLM::Adapters::Ollama, LLM.build("OLLAMA", http: TestSupport::FakeHttp.new)
  end

  def test_unknown_provider_lists_options
    error = assert_raises(LLM::ConfigurationError) { LLM.build("gemini") }
    assert_match(/anthropic, openai, ollama, fake/, error.message)
  end
end

class HttpTransportTimeoutTest < Minitest::Test
  include TestSupport

  # A slow AI must become a clear UnavailableError (-> HTTP 502 with a useful message).
  def test_read_timeout_explains_what_to_do
    transport = LLM::HttpTransport.new(read_timeout: 7)
    Net::HTTP.stub_any_instance_request_raise = Net::ReadTimeout

    error = assert_raises(LLM::UnavailableError) do
      transport.post_json("http://ollama:11434/api/chat", headers: {}, body: {})
    end
    assert_match(/longer than 7s/, error.message)
    assert_match(/OLLAMA_TIMEOUT/, error.message)
  ensure
    Net::HTTP.stub_any_instance_request_raise = nil
  end

  # When streaming, the timeout is about silence, and the message says so.
  def test_stream_timeout_means_no_new_text
    transport = LLM::HttpTransport.new(read_timeout: 9)
    Net::HTTP.stub_any_instance_request_raise = Net::ReadTimeout

    error = assert_raises(LLM::UnavailableError) do
      transport.post_json_stream("http://ollama:11434/api/chat", headers: {}, body: {}) { nil }
    end
    assert_match(/9s without sending any text/, error.message)
    assert_match(/OLLAMA_TIMEOUT/, error.message)
  ensure
    Net::HTTP.stub_any_instance_request_raise = nil
  end
end

# Tiny test seam: make Net::HTTP#request raise without opening a socket.
class Net::HTTP
  class << self
    attr_accessor :stub_any_instance_request_raise
  end

  alias_method :__original_request, :request
  def request(*args, &block)
    raise self.class.stub_any_instance_request_raise if self.class.stub_any_instance_request_raise

    __original_request(*args, &block)
  end
end
