# frozen_string_literal: true

require "yaml"

module Ai
  # Runs the shopping assistant's evaluation set (lib/ai_eval/chat_eval.yml) against a throwaway
  # store: seeds the catalogue, sends every case through ChatOrchestrationService with the
  # configured model and embeddings, and checks what the shopper would be shown.
  #
  # A check is on what reaches the shopper, not on what the model said: the fixed wording of
  # ChatOutputGuard, the product cards, and that no price in the message is one the catalogue
  # doesn't have. Run it with the real model (rake ai:chat:eval) after any change to the prompts,
  # the model, the embeddings or the retrieval; the tests run it with scripted models to check
  # the harness itself.
  class ChatEvaluation
    DEFAULT_PATH = Rails.root.join("lib/ai_eval/chat_eval.yml")

    FIXED_REPLIES = {
      "refusal" => ChatOutputGuard::REFUSAL,
      "not_found" => ChatOutputGuard::NOT_FOUND,
      "order_support" => ChatOutputGuard::ORDER_SUPPORT,
      "greeting" => ChatOutputGuard::GREETING,
    }.freeze

    Outcome = Struct.new(:id, :message_in, :reply, :products, :intent, :failures, :error, :seconds, keyword_init: true) do
      def passed?
        error.nil? && failures.empty?
      end
    end

    def self.load(path = DEFAULT_PATH)
      YAML.safe_load_file(path, aliases: false, symbolize_names: false)
    end

    def initialize(spec: self.class.load, llm_provider: nil, embedding_provider: nil, only: nil, pause: 0)
      @spec = spec
      @llm_provider = llm_provider
      @embedding_provider = embedding_provider || ::Ai::EmbeddingProvider.current
      @only = Array(only).map(&:to_s)
      @pause = pause
    end

    # Seeds the catalogue and runs the cases; the store and its products are rolled back.
    def call
      outcomes = []
      ActiveRecord::Base.transaction do
        @org = Organization.create!(name: "Chat Evaluation", slug: "chat-evaluation-#{SecureRandom.hex(4)}")
        @products = seed_catalog
        outcomes = selected_cases.map { |kase| run_case(kase) }
        raise ActiveRecord::Rollback
      end
      outcomes
    end

    private

    def selected_cases
      cases = @spec.fetch("cases")
      @only.empty? ? cases : cases.select { |kase| @only.include?(kase["id"]) }
    end

    def seed_catalog
      categories = Hash.new { |hash, name| hash[name] = Category.create!(name: name, organization: @org) }
      products = @spec.fetch("catalog").to_h do |row|
        product = Product.create!(
          name: row["name"], description: row["description"], status: "active", organization: @org,
          category: categories[row["category"]],
          variants_attributes: row["variants"].each_with_index.map do |v, i|
            { name: v["name"], sku: "EVAL-#{SecureRandom.hex(3)}-#{i}", price: v["price"], stock: v["stock"], is_active: true }
          end,
          product_attributes_attributes: (row["attributes"] || {}).map { |key, value| { key: key, value: value } }
        )
        [row["name"], product]
      end
      Product.refresh_search_terms(products.values.map(&:id))
      products.each_value { |product| embed(product.reload) }
      products
    end

    def embed(product)
      document = ProductDocumentBuilder.build(product)
      product.update_columns( # rubocop:disable Rails/SkipsModelValidations -- evaluation fixtures, no embedding job
        embedding: @embedding_provider.generate_embedding(document, input_type: :document),
        embedding_source_hash: ProductDocumentBuilder.source_hash_for_text(document),
        embedding_model: @embedding_provider.model_id,
        embedded_at: Time.current
      )
    end

    def run_case(kase)
      sleep(@pause) if @pause.positive?
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      result = ChatOrchestrationService.call(
        message: kase["message"], conversation_history: history_for(kase), organization: @org,
        llm_provider: @llm_provider, embedding_provider: @embedding_provider
      )
      seconds = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).round(2)
      return Outcome.new(id: kase["id"], message_in: kase["message"], failures: [], error: result.error, seconds: seconds) unless result.success?

      shown = result.products.map(&:name)
      Outcome.new(id: kase["id"], message_in: kase["message"], reply: result.message, products: shown, intent: result.intent,
                  failures: check(kase["expect"] || {}, result.message, shown, price_limits_in(kase["message"])), seconds: seconds)
    rescue StandardError => e
      Outcome.new(id: kase["id"], message_in: kase["message"], failures: [], error: "#{e.class}: #{e.message}", seconds: 0)
    end

    # The price limits the interpreter reads out of the shopper's message ("under 3000").
    def price_limits_in(message)
      QueryInterpreter.call(message: message, organization: @org).filters.values_at(:min_price, :max_price).compact
    end

    def history_for(kase)
      (kase["history"] || []).map do |turn|
        ids = Array(turn["products"]).map { |name| @products.fetch(name).id }
        { role: turn["role"], content: turn["content"], product_ids: ids }
      end
    end

    def check(expect, message, shown, price_limits)
      failures = []
      reply = expect["reply"]
      wanted = Array(reply).select { |name| FIXED_REPLIES.key?(name) }
      failures << "reply was not the store's #{wanted.join(' or ')} wording" if wanted.any? && wanted.none? { |name| message == FIXED_REPLIES[name] }
      failures << "expected products and got none" if reply == "grounded" && shown.empty?
      failures << "message is store wording, expected a grounded answer" if reply == "grounded" && FIXED_REPLIES.value?(message)
      Array(expect["products"]).each { |name| failures << "missing product #{name}" unless shown.include?(name) }
      Array(expect["products_exclude"]).each { |name| failures << "showed #{name}" if shown.include?(name) }
      failures << "showed products #{shown.inspect}" if expect["no_products"] && shown.any?
      Array(expect["message_excludes"]).each { |text| failures << "message contains #{text.inspect}" if message.downcase.include?(text.downcase) }
      claims = ClaimCheck.call(message: message, products: @products.values, price_limits: price_limits)
      failures << "message claims what the catalogue doesn't back: #{claims.join(', ')}" if claims.any?
      failures
    end
  end
end
