# frozen_string_literal: true

module Ai
  # Catalog-agnostic Query Interpreter.
  #
  # Responsibilities:
  # 1. Extracts structured constraints (numeric price boundaries, stock availability).
  # 2. Resolves conversational references (pronouns, ordinal references, comparisons) using dialogue history.
  # 3. Detects non-search conversational queries (e.g. "what was my first question?", greetings).
  # 4. Cleans and normalizes query text for hybrid lexical and vector retrieval.
  class QueryInterpreter
    Result = Struct.new(
      :raw_query,
      :search_text,
      :intent,
      :filters,
      :referenced_product_ids,
      :is_conversational_only,
      :referenced_products,
      keyword_init: true
    )

    CONVERSATIONAL_ONLY_PATTERNS = [
      /\A\s*(?:what\s+was\s+my\s+(?:first|previous|last)\s+question\??)/i,
      /\A\s*(?:repeat\s+what\s+(?:i|you)\s+said)/i,
      /\A\s*(?:who\s+are\s+you|what\s+is\s+your\s+name|what\s+can\s+you\s+do)\??/i,
      /\A\s*(?:hi|hello|hey|good\s+(?:morning|afternoon|evening)|howdy)\b[!.?]?\s*\z/i,
      /\A\s*(?:thank\s+you|thanks|bye|goodbye|see\s+ya)\b[!.?]?\s*\z/i,
      /\A\s*(?:yes|no|yep|nope|ok|okay|sure)\b[!.?]?\s*\z/i
    ].freeze

    PRONOUN_FOLLOWUP_PATTERNS = [
      /\b(?:it|them|this|that|these|those)\b/i,
      /\b(?:the\s+first(?:\s+one)?|the\s+second(?:\s+one)?|the\s+third(?:\s+one)?)\b/i,
      /\b(?:the\s+cheaper(?:\s+one)?|the\s+more\s+expensive(?:\s+one)?)\b/i,
      /\b(?:tell\s+me\s+more|more\s+details|does\s+it\s+come\s+in|is\s+it\s+available)\b/i,
      /\b(?:compare(?:\s+them)?|which\s+(?:one\s+is|is)\s+better)\b/i
    ].freeze

    def self.call(message:, conversation_history: [], organization: nil)
      new(message: message, conversation_history: conversation_history, organization: organization).call
    end

    attr_reader :message, :history, :organization

    def initialize(message:, conversation_history: [], organization: nil)
      @message = message.to_s.strip
      @history = conversation_history || []
      @organization = organization
    end

    def call
      raw = @message

      # 1. Detect conversational-only queries that do not require fresh product search
      if conversational_only?(raw)
        return Result.new(
          raw_query: raw,
          search_text: raw,
          intent: :conversational,
          filters: {},
          referenced_product_ids: [],
          is_conversational_only: true,
          referenced_products: []
        )
      end

      # 2. Extract structured constraints from query text
      extracted_filters = {}
      cleaned_text = extract_and_strip_constraints(raw, extracted_filters)

      # 3. Resolve conversational references from prior turns
      referenced_ids = extract_referenced_product_ids
      referenced_prods = fetch_referenced_products(referenced_ids)

      # 4. Contextual query rewriting if follow-up reference detected
      final_search_text = resolve_contextual_query(cleaned_text, referenced_prods)

      # Determine intent
      intent = if is_comparison?(raw)
                 :compare
               elsif referenced_ids.any? && is_followup?(raw)
                 :followup_detail
               elsif extracted_filters.any?
                 :constrained_search
               else
                 :discovery
               end

      Result.new(
        raw_query: raw,
        search_text: final_search_text,
        intent: intent,
        filters: extracted_filters,
        referenced_product_ids: referenced_ids,
        is_conversational_only: false,
        referenced_products: referenced_prods
      )
    end

    private

    def conversational_only?(text)
      CONVERSATIONAL_ONLY_PATTERNS.any? { |pat| text.match?(pat) }
    end

    def is_followup?(text)
      PRONOUN_FOLLOWUP_PATTERNS.any? { |pat| text.match?(pat) }
    end

    def is_comparison?(text)
      text.match?(/\b(?:compare|versus|vs\.?|difference\s+between)\b/i)
    end

    def extract_and_strip_constraints(text, filters)
      working = text.dup

      # Price: between X and Y
      if working.match?(/\bbetween\s+[$₹€£]?\s*(\d+(?:\.\d+)?)\s*(?:and|to|-)\s*[$₹€£]?\s*(\d+(?:\.\d+)?)\b/i)
        working.gsub!(/\bbetween\s+[$₹€£]?\s*(\d+(?:\.\d+)?)\s*(?:and|to|-)\s*[$₹€£]?\s*(\d+(?:\.\d+)?)\b/i) do
          p1 = Regexp.last_match(1).to_f
          p2 = Regexp.last_match(2).to_f
          filters[:min_price] = [p1, p2].min
          filters[:max_price] = [p1, p2].max
          ""
        end
      end

      # Price: under / below / less than / cheaper than / max / up to X
      if working.match?(/\b(?:under|below|less\s+than|cheaper\s+than|max|up\s+to)\s+[$₹€£]?\s*(\d+(?:\.\d+)?)\b/i)
        working.gsub!(/\b(?:under|below|less\s+than|cheaper\s+than|max|up\s+to)\s+[$₹€£]?\s*(\d+(?:\.\d+)?)\b/i) do
          filters[:max_price] = Regexp.last_match(1).to_f
          ""
        end
      end

      # Price: over / above / more than / min / at least X
      if working.match?(/\b(?:over|above|more\s+than|min|at\s+least)\s+[$₹€£]?\s*(\d+(?:\.\d+)?)\b/i)
        working.gsub!(/\b(?:over|above|more\s+than|min|at\s+least)\s+[$₹€£]?\s*(\d+(?:\.\d+)?)\b/i) do
          filters[:min_price] = Regexp.last_match(1).to_f
          ""
        end
      end

      # Inventory: in stock / available now / ready to ship
      if working.match?(/\b(?:in\s+stock|available\s+now|ready\s+to\s+ship|available)\b/i)
        working.gsub!(/\b(?:in\s+stock|available\s+now|ready\s+to\s+ship|available)\b/i, "")
        filters[:in_stock] = true
      end

      # Strip conversational fluff / search command prefixes ("show me all the items in ...")
      cleaned = working.gsub(/\b(?:show(?:\s+me)?(?:\s+(?:all|some|any|your))?(?:\s+the)?|find(?:\s+me)?|search\s+for|do\s+you\s+have|i\s+need|i\s+want|looking\s+for|can\s+you\s+show|tell\s+me\s+about)\b/i, "")
      cleaned = cleaned.gsub(/\A\s*(?:items|products)\s+(?:in|from)\b/i, "")
      cleaned = cleaned.gsub(/\s+/, " ").strip

      cleaned.presence || text.strip
    end

    def extract_referenced_product_ids
      ids = []
      return ids if @history.blank?

      # Scan backwards through recent turns
      @history.reverse_each do |turn|
        # 1. Structured product_ids from client metadata / assistant payload
        turn_ids = turn[:product_ids] || turn["product_ids"] || turn[:referenced_product_ids] || turn["referenced_product_ids"]
        if turn_ids.is_a?(Array) && turn_ids.any?
          ids.concat(turn_ids.map(&:to_i).reject(&:zero?))
        end

        # 2. Check for products array if serialized
        prods = turn[:products] || turn["products"]
        if prods.is_a?(Array) && prods.any?
          prods.each do |p|
            p_id = p.is_a?(Hash) ? (p[:id] || p["id"]) : nil
            ids << p_id.to_i if p_id.to_i.positive?
          end
        end

        # 3. Check assistant text for active product names from the current organization
        content = (turn[:content] || turn["content"]).to_s
        if @organization && content.present?
          lowered = content.downcase
          active_product_names.each do |p_id, p_name|
            ids << p_id if lowered.include?(p_name)
          end
        end

        # 4. Fallback pattern "(ID 12345)" for legacy or test strings
        content.scan(/(?:\(|\[|\b)ID\s*[:\s]?\s*(\d+)(?:\)|\]|\b)/i) do |match|
          ids << match[0].to_i
        end

        break if ids.length >= 4 # Cap at most recent 4 referenced products
      end

      # Strictly validate all extracted IDs against current organization
      if @organization && ids.any?
        valid_ids = Product.where(org_id: @organization.id, status: "active", id: ids).pluck(:id)
        ids = ids.select { |id| valid_ids.include?(id) }
      end

      ids.uniq
    end

    # [id, lowercased name] for the store's active products, loaded once per interpretation.
    def active_product_names
      @active_product_names ||= Product.where(org_id: @organization.id, status: "active")
                                       .pluck(:id, :name)
                                       .map { |id, name| [id, name.downcase] }
    end

    def fetch_referenced_products(ids)
      return [] if ids.empty? || @organization.nil?

      Product.where(org_id: @organization.id, status: "active", id: ids)
             .includes(:category, :variants, :product_attributes)
             .to_a
    end

    def resolve_contextual_query(cleaned_text, referenced_prods)
      return cleaned_text if referenced_prods.empty?

      if is_comparison?(cleaned_text)
        # e.g., "compare them" -> "compare Classic Leather Jacket and Running Shoes"
        names = referenced_prods.map(&:name).join(" and ")
        "#{cleaned_text} #{names}".strip
      elsif is_followup?(cleaned_text) || cleaned_text.length <= 15
        primary_prod = referenced_prods.first
        if primary_prod
          # e.g., "tell me more about it" -> "Classic Leather Jacket tell me more about it"
          "#{primary_prod.name} #{cleaned_text}".strip
        else
          cleaned_text
        end
      else
        cleaned_text
      end
    end
  end
end
