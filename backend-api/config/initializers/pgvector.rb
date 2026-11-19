# frozen_string_literal: true

# config/initializers/pgvector.rb
# Registers the PostgreSQL pgvector data type with ActiveRecord for seamless
# migration DSL (t.vector), schema dumping, and model attribute casting.

ActiveSupport.on_load(:active_record) do
  require "active_record/connection_adapters/postgresql_adapter"

  # Defined here, not in a file of its own, because it subclasses an ActiveRecord type and must
  # not load ActiveRecord before it is ready (the reason this whole file runs in on_load).
  module PgvectorActiveRecordSupport # rubocop:disable Lint/ConstantDefinitionInBlock
    class VectorType < ActiveRecord::Type::Value
      def initialize(limit: nil)
        super(limit: limit)
      end

      def type
        :vector
      end

      def cast(value)
        case value
        when Array
          value.map do |v|
            Float(v)
          rescue ArgumentError, TypeError
            raise ArgumentError, "Vector elements must be numeric, got: #{v.inspect}"
          end
        when String
          return nil if value.blank?
          cleaned = value.strip
          unless cleaned.start_with?("[") && cleaned.end_with?("]")
            raise ArgumentError, "Malformed vector string: #{value.inspect}"
          end
          elements = cleaned[1..-2].split(",").map(&:strip).reject(&:empty?)
          elements.map do |v|
            Float(v)
          rescue ArgumentError, TypeError
            raise ArgumentError, "Malformed vector element: #{v.inspect}"
          end
        when nil
          nil
        else
          super
        end
      end

      def serialize(value)
        case value
        when Array
          floats = value.map do |v|
            Float(v)
          rescue ArgumentError, TypeError
            raise ArgumentError, "Vector elements must be numeric, got: #{v.inspect}"
          end

          if limit && floats.length != limit
            raise ArgumentError, "Vector must have exactly #{limit} dimensions, got #{floats.length}"
          end

          "[#{floats.join(',')}]"
        when String
          return nil if value.blank?
          unless value =~ /\A\[\s*(-?\d+(\.\d+)?([eE]-?\d+)?\s*(,\s*-?\d+(\.\d+)?([eE]-?\d+)?\s*)*)?\]\z/
            raise ArgumentError, "Malformed vector string: #{value.inspect}"
          end
          if limit
            dim = value.strip[1..-2].to_s.split(",").map(&:strip).reject(&:empty?).length
            if dim != limit
              raise ArgumentError, "Vector must have exactly #{limit} dimensions, got #{dim}"
            end
          end
          value
        when nil
          nil
        else
          super
        end
      end
    end
  end

  # Register vector in native database types
  ActiveRecord::ConnectionAdapters::PostgreSQLAdapter::NATIVE_DATABASE_TYPES[:vector] = { name: "vector" }

  # Support t.vector in create_table (TableDefinition) and change_table (Table)
  ActiveRecord::ConnectionAdapters::PostgreSQL::TableDefinition.class_eval do
    def vector(*args, **options)
      args.each { |name| column(name, :vector, **options) }
    end
  end

  ActiveRecord::ConnectionAdapters::PostgreSQL::Table.class_eval do
    def vector(*args, **options)
      args.each { |name| column(name, :vector, **options) }
    end
  end

  # Register vector type in PostgreSQL connection adapter type map
  ActiveRecord::ConnectionAdapters::PostgreSQLAdapter.class_eval do
    alias_method :orig_initialize_type_map, :initialize_type_map
    def initialize_type_map(map = type_map)
      orig_initialize_type_map(map)
      map.register_type "vector" do |_, _, sql_type|
        limit = sql_type[/\((.*?)\)/, 1]&.to_i
        PgvectorActiveRecordSupport::VectorType.new(limit: limit)
      end
    end
  end
end
