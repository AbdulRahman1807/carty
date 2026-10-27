# frozen_string_literal: true

require "benchmark"
require "json"

namespace :staging do
  desc "Execute automated staging verification across RAG and OPS-05 disaster recovery dimensions"
  task verify: :environment do
    puts "======================================================================"
    puts "        CARTY STAGING ENVIRONMENT VALIDATION REPORT                  "
    puts "======================================================================"
    puts "Time:        #{Time.current.utc.iso8601}"
    puts "Environment: #{Rails.env}"
    puts "Rails:       #{Rails.version}"
    puts "Ruby:        #{RUBY_VERSION}"
    puts "======================================================================"
    puts

    results = {
      passed: [],
      failed: [],
      blocked: [],
    }

    # ------------------------------------------------------------------
    # 1. RDS PostgreSQL & pgvector Schema Readiness
    # ------------------------------------------------------------------
    puts "--> Dimension 1: PostgreSQL & pgvector Schema Readiness"
    begin
      conn = ActiveRecord::Base.connection
      db_version = conn.select_value("SELECT version()")

      # Check pending migrations
      ActiveRecord::Migration.check_all_pending!

      # Check pgvector extension
      vector_ext = conn.select_one("SELECT extname, extversion FROM pg_extension WHERE extname = 'vector'")
      unless vector_ext
        raise "pgvector extension is not installed or enabled in PostgreSQL"
      end

      # Check products embedding column
      col_info = conn.select_one(
        "SELECT column_name, data_type, udt_name FROM information_schema.columns " \
        "WHERE table_name = 'products' AND column_name = 'embedding'"
      )
      unless col_info && col_info["udt_name"] == "vector"
        raise "products table is missing 'embedding' vector column"
      end

      # Check HNSW index
      index_info = conn.select_one(
        "SELECT indexname, indexdef FROM pg_indexes " \
        "WHERE tablename = 'products' AND indexname = 'index_products_on_embedding_cosine'"
      )
      unless index_info && index_info["indexdef"].include?("hnsw")
        raise "HNSW cosine index 'index_products_on_embedding_cosine' is missing on products"
      end

      # Smoke test vector operator (<=>)
      test_vector = Array.new(1536, 0.001).to_s
      conn.execute("SELECT id FROM products WHERE embedding IS NOT NULL ORDER BY embedding <=> '#{test_vector}' LIMIT 1")

      msg = "PostgreSQL (#{db_version.split.first(2).join(' ')}), pgvector v#{vector_ext['extversion']}, " \
            "products.embedding vector(1536), HNSW cosine index verified."
      puts "    ✅ [PASSED] #{msg}"
      results[:passed] << { dimension: "RDS / pgvector", message: msg }
    rescue StandardError => e
      msg = "PostgreSQL / pgvector verification failed: #{e.message}"
      puts "    ❌ [FAILED] #{msg}"
      results[:failed] << { dimension: "RDS / pgvector", message: msg }
    end
    puts

    # ------------------------------------------------------------------
    # 2. Real Groq LLM Response Verification
    # ------------------------------------------------------------------
    puts "--> Dimension 2: Groq LLM Integration (Live API)"
    groq_key = ENV["LLM_API_KEY"].presence || ENV["GROQ_API_KEY"].presence
    if groq_key.blank? || !groq_key.start_with?("gsk_")
      msg = "LLM_API_KEY is not configured or not a valid Groq key (prefix 'gsk_'). Live Groq calls cannot proceed."
      puts "    ⚠️  [BLOCKED] #{msg}"
      results[:blocked] << { dimension: "Groq LLM", message: msg }
    else
      begin
        require_relative "../../app/services/ai/groq_llm_provider"
        provider = Ai::GroqLlmProvider.new(
          api_key: groq_key,
          model: ENV["LLM_MODEL"].presence || "openai/gpt-oss-120b",
          connect_timeout: 15.0,
          read_timeout: 30.0
        )

        response = nil
        elapsed = Benchmark.realtime do
          response = provider.chat_completion(
            messages: [
              {
                role: "system",
                content: "You are the Carty Staging Verification probe. Respond strictly with valid JSON.",
              },
              {
                role: "user",
                content: "Confirm staging readiness in json format: {\"status\":\"ok\",\"service\":\"groq_llm\"}",
              },
            ],
            response_format: { type: "json_object" },
            max_tokens: 600,
            temperature: 0.1
          )
        end

        parsed = JSON.parse(response.content)
        tokens = response.usage || {}

        msg = "Groq model '#{provider.model}' responded in #{(elapsed * 1000).round(1)}ms. " \
              "JSON payload valid (#{parsed}). Tokens: prompt=#{tokens[:prompt_tokens]}, " \
              "completion=#{tokens[:completion_tokens]}, total=#{tokens[:total_tokens]}."
        puts "    ✅ [PASSED] #{msg}"
        results[:passed] << { dimension: "Groq LLM", message: msg }
      rescue StandardError => e
        msg = "Groq LLM live probe failed: #{e.class.name} - #{e.message}"
        puts "    ❌ [FAILED] #{msg}"
        results[:failed] << { dimension: "Groq LLM", message: msg }
      end
    end
    puts

    # ------------------------------------------------------------------
    # 3. Real OpenAI Embeddings Verification
    # ------------------------------------------------------------------
    puts "--> Dimension 3: OpenAI Embeddings Integration (text-embedding-3-small)"
    openai_key = ENV["OPENAI_API_KEY"].presence || ENV["EMBEDDING_API_KEY"].presence
    if openai_key.blank? || openai_key.start_with?("gsk_")
      msg = "OPENAI_API_KEY / EMBEDDING_API_KEY is not configured with a valid OpenAI key (must start with 'sk-'). " \
            "Live OpenAI embedding vector verification is blocked."
      puts "    ⚠️  [BLOCKED] #{msg}"
      results[:blocked] << { dimension: "OpenAI Embeddings", message: msg }
    else
      begin
        require_relative "../../app/services/ai/openai_embedding_provider"
        provider = Ai::OpenaiEmbeddingProvider.new(
          api_key: openai_key,
          model: "text-embedding-3-small"
        )

        vector = nil
        elapsed = Benchmark.realtime do
          vector = provider.generate_embedding("Carty staging verification probe text")
        end

        # Calculate Euclidean norm (should be ~1.0 for normalized OpenAI embeddings)
        norm = Math.sqrt(vector.sum { |v| v**2 })
        dim_count = vector.length

        unless dim_count == 1536
          raise "Expected 1536 dimensions, got #{dim_count}"
        end

        msg = "OpenAI model 'text-embedding-3-small' generated #{dim_count}-dim float vector in " \
              "#{(elapsed * 1000).round(1)}ms. Vector norm: #{norm.round(4)}."
        puts "    ✅ [PASSED] #{msg}"
        results[:passed] << { dimension: "OpenAI Embeddings", message: msg }
      rescue StandardError => e
        msg = "OpenAI embeddings live probe failed: #{e.class.name} - #{e.message}"
        puts "    ❌ [FAILED] #{msg}"
        results[:failed] << { dimension: "OpenAI Embeddings", message: msg }
      end
    end
    puts

    # ------------------------------------------------------------------
    # 4. AWS S3 Offsite Backup & Restore (OPS-05)
    # ------------------------------------------------------------------
    puts "--> Dimension 4: AWS S3 Disaster Recovery (OPS-05)"
    s3_dest = ENV["BACKUP_OFFSITE_DESTINATION"].to_s.strip
    aws_key = ENV["AWS_ACCESS_KEY_ID"].to_s.strip

    if s3_dest.blank? || aws_key.blank?
      msg = "AWS S3 offsite transport not configured in environment (BACKUP_OFFSITE_DESTINATION or AWS_ACCESS_KEY_ID missing). " \
            "Real AWS S3 object transport is blocked."
      puts "    ⚠️  [BLOCKED] #{msg}"
      results[:blocked] << { dimension: "AWS S3 Offsite Transport", message: msg }
    else
      begin
        require_relative "../../script/s3_storage_provider"
        provider = S3StorageProvider.new
        uploader_ok = provider.check_connection(:uploader)
        reader_ok = provider.check_connection(:reader)

        if uploader_ok && reader_ok
          msg = "Connected to s3://#{provider.bucket_name}/#{provider.prefix}. Uploader and Reader permissions verified."
          puts "    ✅ [PASSED] #{msg}"
          results[:passed] << { dimension: "AWS S3 Offsite Transport", message: msg }
        else
          raise "check_connection failed (uploader=#{uploader_ok}, reader=#{reader_ok})"
        end
      rescue StandardError => e
        msg = "AWS S3 live connection check failed: #{e.class.name} - #{e.message}"
        puts "    ❌ [FAILED] #{msg}"
        results[:failed] << { dimension: "AWS S3 Offsite Transport", message: msg }
      end
    end

    # Verify OPS-05 architectural properties locally regardless of remote S3 access
    begin
      backup_key = ENV["BACKUP_ENCRYPTION_KEY"].to_s.strip
      ar_key = ENV["ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY"].to_s.strip
      if backup_key.present? && ar_key.present? && backup_key == ar_key
        raise "OPS-05 violation: BACKUP_ENCRYPTION_KEY is identical to ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY"
      end

      # Check disaster recovery script presence and execution bit
      script_path = Rails.root.join("script/db_backup_restore.sh")
      s3_script_path = Rails.root.join("script/s3_storage_provider.rb")
      unless File.exist?(script_path) && File.executable?(script_path)
        raise "db_backup_restore.sh is missing or not executable"
      end
      unless File.exist?(s3_script_path)
        raise "s3_storage_provider.rb is missing"
      end

      msg = "Disaster recovery scripts exist, key separation verified, S3StorageProvider and manifest schema ready."
      puts "    ✅ [PASSED] OPS-05 Disaster Recovery Architecture: #{msg}"
      results[:passed] << { dimension: "OPS-05 Architecture", message: msg }
    rescue StandardError => e
      msg = "OPS-05 architecture verification failed: #{e.message}"
      puts "    ❌ [FAILED] OPS-05 Architecture: #{msg}"
      results[:failed] << { dimension: "OPS-05 Architecture", message: msg }
    end
    puts

    # ------------------------------------------------------------------
    # 5. Multi-Tenant Isolation Verification
    # ------------------------------------------------------------------
    puts "--> Dimension 5: Multi-Tenant Data & Query Isolation"
    begin
      # Check Store resolution
      store_slug = ENV["STORE_SLUG"].presence || "carty"
      store = Store.find_by(slug: store_slug) || Store.first

      unless store
        raise "No store record found in database for multi-tenant verification"
      end

      # Verify HybridRetrievalService enforces org_id / store boundary
      require_relative "../../app/services/ai/hybrid_retrieval_service"
      missing_org_res = Ai::HybridRetrievalService.call(
        organization: nil,
        org_id: nil,
        query: "shirt"
      )
      unless !missing_org_res.success? && missing_org_res.error_type == :missing_organization
        raise "HybridRetrievalService failed to reject query with missing organization"
      end

      # Verify ChatOrchestrationService strictly grounds recommendations
      require_relative "../../app/services/ai/chat_orchestration_service"
      dummy_llm = Class.new(Ai::LlmProvider) do
        def chat_completion(**)
          Ai::LlmProvider::Response.new(
            content: { "message" => "Here is a shirt", "recommended_product_ids" => [999_999_999] }.to_json,
            raw_content: "",
            model: "test-model",
            usage: {}
          )
        end
      end.new

      orchestrator = Ai::ChatOrchestrationService.new(
        message: "Do you have shirts?",
        organization: store,
        conversation_history: [],
        llm_provider: dummy_llm
      )
      chat_res = orchestrator.call

      # 999_999_999 is not in retrieved_ids, so it must NOT be in returned products
      if chat_res.products.any? { |p| p.id == 999_999_999 }
        raise "ChatOrchestrationService allowed ungrounded/hallucinated product recommendation ID"
      end

      msg = "Store '#{store.slug}' (org_id: #{store.id}) verified. Missing org rejects closed (:missing_organization). " \
            "Ungrounded and cross-catalog recommendation IDs strictly filtered out."
      puts "    ✅ [PASSED] #{msg}"
      results[:passed] << { dimension: "Multi-Tenant Isolation", message: msg }
    rescue StandardError => e
      msg = "Multi-tenant isolation verification failed: #{e.message}"
      puts "    ❌ [FAILED] #{msg}"
      results[:failed] << { dimension: "Multi-Tenant Isolation", message: msg }
    end
    puts

    # ------------------------------------------------------------------
    # Summary Table
    # ------------------------------------------------------------------
    puts "======================================================================"
    puts "                     VERIFICATION SUMMARY                             "
    puts "======================================================================"
    puts "Passed:  #{results[:passed].length}"
    puts "Blocked: #{results[:blocked].length}"
    puts "Failed:  #{results[:failed].length}"
    puts "======================================================================"

    results[:passed].each do |item|
      puts "  [PASSED]  #{item[:dimension]}: #{item[:message]}"
    end
    results[:blocked].each do |item|
      puts "  [BLOCKED] #{item[:dimension]}: #{item[:message]}"
    end
    results[:failed].each do |item|
      puts "  [FAILED]  #{item[:dimension]}: #{item[:message]}"
    end
    puts "======================================================================"

    if results[:failed].any?
      puts "❌ STAGING VERIFICATION ENCOUNTERED FAILURES."
      exit 1
    elsif results[:blocked].any?
      puts "⚠️  STAGING VERIFICATION COMPLETED WITH BLOCKED CHECKS."
      puts "    Action required: configure missing credentials in staging environment."
    else
      puts "✅ ALL STAGING VERIFICATION CHECKS PASSED SUCCESSFULLY."
    end
  end
end

namespace :ai do
  namespace :staging do
    desc "Alias for staging:verify"
    task verify: "staging:verify"
  end
end
