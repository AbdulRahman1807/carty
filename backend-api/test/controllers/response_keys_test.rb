# frozen_string_literal: true

require "test_helper"
require "prism"

# Every response key a controller or payment service names exists in config/locales: a missing
# one raises KeyError, and the customer gets a 500 instead of the answer the code meant to give.
# Read from the code: the key argument of each render call (both sides of a ternary), the keys in
# PaymentResult, and the *_response_key methods. A call that passes a key computed some other
# way (result.key, from PaymentResult) is covered where that key is written.
class ResponseKeysTest < ActiveSupport::TestCase
  # The argument that holds the key, by method: render_error(key, ...), render_success(data, key, ...).
  KEY_ARGUMENT = { render_error: 0, render_success: 1, render_record: 1 }.freeze

  test "every response key named in the code is in the locale file" do
    keys = Rails.root.glob("app/{controllers,services}/**/*.rb").flat_map { |path| response_keys_in(path) }

    assert_operator keys.size, :>, 220, "the scan found too few keys; the parsing is probably broken"
    missing = keys.reject { |key, _where| I18n.exists?("responses.#{key}", :en) }
    assert_empty missing, "missing from config/locales/en.yml under responses:"
  end

  private

  # [key, "file:line"] for each key written as a string.
  def response_keys_in(path)
    found = []
    walk = lambda do |node|
      return unless node

      where = "#{path.relative_path_from(Rails.root)}:#{node.location.start_line}"
      strings_in(key_node(node)).each { |key| found << [key, where] }
      node.compact_child_nodes.each(&walk)
    end
    walk.call(Prism.parse_file(path.to_s).value)
    found
  end

  # The part of the code that gives the key, if this node is one that names a response key.
  def key_node(node)
    return node.body if node.is_a?(Prism::DefNode) && node.name.end_with?("_response_key")
    return unless node.is_a?(Prism::CallNode)

    arguments = node.arguments&.arguments || []
    return payment_result_key(node.name, arguments) if node.receiver&.slice == "PaymentResult"

    arguments[KEY_ARGUMENT[node.name]] if KEY_ARGUMENT.key?(node.name)
  end

  # PaymentResult.success(data, key: "..."), PaymentResult.failure("...", message, status).
  def payment_result_key(name, arguments)
    case name
    when :success then keyword_value(arguments, :key)
    when :failure then arguments.first
    end
  end

  # The strings a key expression can give: itself, both sides of a ternary, a method's last line.
  def strings_in(node)
    case node
    when Prism::StringNode then [node.unescaped]
    when Prism::IfNode then strings_in(node.statements) + strings_in(node.subsequent)
    when Prism::ElseNode then strings_in(node.statements)
    when Prism::ParenthesesNode then strings_in(node.body)
    when Prism::StatementsNode then strings_in(node.body.last)
    else []
    end
  end

  def keyword_value(arguments, name)
    hash = arguments.find { |argument| argument.is_a?(Prism::KeywordHashNode) }
    hash&.elements&.find { |pair| pair.key.is_a?(Prism::SymbolNode) && pair.key.unescaped == name.to_s }&.value
  end
end
