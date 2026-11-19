# frozen_string_literal: true

module Ai
  # "Did you mean": corrects misspelled words in a shopper's query against the store's own
  # catalogue vocabulary, the way the PostgreSQL pg_trgm documentation suggests building a
  # spelling suggester:
  #
  # - the vocabulary is every word in the store's active products' names, categories,
  #   attributes and variant names (ts_stat over to_tsvector('simple', ...)), so it follows the
  #   catalogue with no code or word lists to maintain;
  # - a query word that isn't in the vocabulary gets candidates by trigram similarity, and the
  #   closest by edit distance (fuzzystrmatch's levenshtein) wins, with ties going to the more
  #   similar and then the more common word;
  # - which words are checked and how far a suggestion may be follow Elasticsearch's term
  #   suggester defaults: words of at least 4 letters, the first letter taken as typed, and at
  #   most one edit for words under six letters, two for longer ones ("AUTO" fuzziness).
  #
  # English stop words ("for", "with") and words containing digits ("750w") are left alone.
  class CatalogSpellCorrector
    MIN_SIMILARITY = 0.3 # pg_trgm's default similarity_threshold
    MIN_WORD_LENGTH = 4
    PREFIX_LENGTH = 1

    Result = Struct.new(:text, :corrections, keyword_init: true)

    def self.call(org_id:, text:)
      new(org_id, text).call
    end

    # Elasticsearch fuzziness "AUTO": one edit under six letters, two from six.
    def self.max_edits(word)
      word.length < 6 ? 1 : 2
    end

    def initialize(org_id, text)
      @org_id = org_id
      @text = text.to_s
    end

    def call
      words = @text.downcase.scan(/(?<![[:alnum:]])[[:alpha:]]+(?![[:alnum:]])/).uniq
                   .select { |word| word.length >= MIN_WORD_LENGTH }
      return Result.new(text: @text, corrections: {}) if words.empty? || @org_id.blank?

      corrections = closest_vocabulary_words(words).reject { |word, match| match == word }
      corrected = corrections.reduce(@text) do |text, (word, match)|
        text.gsub(/(?<![[:alnum:]])#{Regexp.escape(word)}(?![[:alnum:]])/i, match)
      end
      Result.new(text: corrected, corrections: corrections)
    end

    private

    # { query word => closest vocabulary word (the word itself when it is in the vocabulary) },
    # leaving out words with nothing close enough.
    def closest_vocabulary_words(words)
      documents = Product.where(org_id: @org_id, status: "active")
                         .select(Arel.sql("to_tsvector('simple', lower(products.name || ' ' || coalesce(products.search_terms, '')))"))
                         .to_sql
      params = { documents: documents, tokens: words, max_edits: words.map { |word| self.class.max_edits(word) },
                 min_similarity: MIN_SIMILARITY, prefix_length: PREFIX_LENGTH, }
      Product.connection.select_rows(Product.sanitize_sql_array([SUGGESTIONS_SQL, params])).to_h
    end

    # ts_stat runs the documents query it is given (the store's active products) and returns
    # each distinct word with the number of products it appears in (nentry).
    SUGGESTIONS_SQL = <<~SQL.squish
      WITH vocabulary AS (SELECT word, nentry FROM ts_stat(:documents)),
           tokens AS (SELECT * FROM unnest(ARRAY[:tokens]::text[], ARRAY[:max_edits]::int[]) AS t(token, max_edits))
      SELECT DISTINCT ON (token) token, word
      FROM tokens
      JOIN vocabulary ON similarity(word, token) >= :min_similarity
      WHERE to_tsvector('english', token) <> ''::tsvector
        AND left(word, :prefix_length) = left(token, :prefix_length)
        AND levenshtein(word, token) <= max_edits
      ORDER BY token, levenshtein(word, token), similarity(word, token) DESC, nentry DESC
    SQL
    private_constant :SUGGESTIONS_SQL
  end
end
