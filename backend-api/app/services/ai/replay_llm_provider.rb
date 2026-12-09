# frozen_string_literal: true

require "digest"
require "json"
require "zlib"
require_relative "llm_provider"

module Ai
  # A language model for repeatable evaluation: answers come from a fixture file, keyed by a hash
  # of the whole request, and only a request the file has never seen goes to the real model (when
  # one is given) and is recorded. Comparing two retrieval settings then costs a model call only
  # for the queries whose candidate products changed; everything else replays.
  #
  # The prompt names products by database id, which differs from run to run, so each id is
  # replaced by a stable number (stable_ids: { database id => number }) before the request is
  # hashed or sent, and the numbers in the reply are turned back into this run's ids.
  class ReplayLlmProvider < LlmProvider
    class MissingRecording < StandardError; end

    PRODUCT_ID_LINE = /^(Product ID: )(\d+)$/
    RATE_LIMIT_RETRIES = 6

    attr_accessor :stable_ids

    # path: the fixture file. live: the real provider used for requests not in the file, or nil
    # to replay only. pause: seconds to wait after each live request (rate limits).
    def initialize(path:, live: nil, pause: 0)
      super()
      @path = path
      @live = live
      @pause = pause
      @stable_ids = {}
      @file = File.exist?(path) ? JSON.parse(File.read(path)) : { "model" => live&.model_id, "entries" => {} }
      @file["model"] ||= live&.model_id
    end

    def model_id
      @file["model"] || "recorded"
    end

    def recorded_count
      @file["entries"].size
    end

    attr_reader :live_calls

    def chat_completion(messages:, response_format: nil, max_tokens: nil, temperature: nil)
      stable_to_actual = @stable_ids.invert
      canonical = messages.map { |message| message.merge(content: to_stable(message[:content].to_s)) }
      key = Digest::SHA256.hexdigest(JSON.generate([canonical, response_format, temperature, max_tokens]))
      entry = @file["entries"][key] || record(key, canonical, response_format, max_tokens, temperature)
      content = from_stable(entry["content"], stable_to_actual)
      LlmProvider::Response.new(content: content, raw_content: content, model: model_id, usage: entry["usage"])
    end

    private

    def record(key, canonical, response_format, max_tokens, temperature)
      raise MissingRecording, "no recorded answer for this request (#{key[0, 12]}); record it with LIVE=1" unless @live
      raise MissingRecording, "the recordings are from #{@file['model']}, not #{@live.model_id}" if @live.model_id != @file["model"]

      response = live_completion(canonical, response_format, max_tokens, temperature)
      @live_calls = @live_calls.to_i + 1
      usage = response.usage && { "total_tokens" => response.usage[:total_tokens] || response.usage["total_tokens"] }
      @file["entries"][key] = { "question" => canonical.last[:content].to_s[/Customer question: (.*)/, 1] || canonical.last[:content].to_s.slice(0, 120),
                                "content" => response.content, "usage" => usage, }
      persist
      sleep(@pause) if @pause.positive?
      @file["entries"][key]
    end

    # A recording run is slow by design: when the provider says to wait, wait that long and try again.
    def live_completion(canonical, response_format, max_tokens, temperature)
      attempts = 0
      begin
        @live.chat_completion(messages: canonical, response_format: response_format, max_tokens: max_tokens, temperature: temperature)
      rescue RateLimitError => e
        attempts += 1
        raise if attempts > RATE_LIMIT_RETRIES

        sleep((e.retry_after || 60) + 2)
        retry
      end
    end

    def to_stable(text)
      text.gsub(PRODUCT_ID_LINE) { "#{Regexp.last_match(1)}#{@stable_ids.fetch(Regexp.last_match(2).to_i, Regexp.last_match(2))}" }
    end

    def from_stable(content, stable_to_actual)
      data = JSON.parse(content)
      return content unless data.is_a?(Hash) && data["recommended_product_ids"].is_a?(Array)

      data["recommended_product_ids"] = data["recommended_product_ids"].map { |id| stable_to_actual.fetch(id, id) }
      JSON.generate(data)
    rescue JSON::ParserError
      content
    end

    def persist
      sorted = @file.merge("entries" => @file["entries"].sort.to_h)
      File.write("#{@path}.tmp", JSON.pretty_generate(sorted) << "\n")
      File.rename("#{@path}.tmp", @path)
    end
  end
end
