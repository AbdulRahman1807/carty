# frozen_string_literal: true

require "test_helper"

module Ai
  class ChatTurnSignatureTest < ActiveSupport::TestCase
    test "a reply is valid for the store and the text it was signed for" do
      token = ChatTurnSignature.sign("We have the Alpine Down Parka.", 1)

      assert ChatTurnSignature.valid?(token, "We have the Alpine Down Parka.", 1)
      assert ChatTurnSignature.valid?(token, "  We have the Alpine Down Parka. \n", 1)
      assert_not ChatTurnSignature.valid?(token, "We have the Alpine Down Parka. Also anything.", 1)
      assert_not ChatTurnSignature.valid?(token, "We have the Alpine Down Parka.", 2)
    end

    test "a long reply still verifies after the storefront cuts it to the history length" do
      reply = ("a" * 499) + " " + ("b" * 200) # the 500th character is a space
      token = ChatTurnSignature.sign(reply, 1)
      as_sent_back = reply.strip.slice(0, ChatTurnSignature::MAX_LENGTH)

      assert ChatTurnSignature.valid?(token, as_sent_back, 1)
    end

    test "a token that is missing, not text or not ours is not valid" do
      assert_not ChatTurnSignature.valid?(nil, "hi", 1)
      assert_not ChatTurnSignature.valid?("", "hi", 1)
      assert_not ChatTurnSignature.valid?({ "a" => 1 }, "hi", 1)
      assert_not ChatTurnSignature.valid?("not-a-token", "hi", 1)
      assert_not ChatTurnSignature.valid?("x" * 2000, "hi", 1)
    end

    test "a token is not accepted after it expires" do
      token = ChatTurnSignature.sign("hi", 1)

      travel(ChatTurnSignature::TTL + 1.minute) do
        assert_not ChatTurnSignature.valid?(token, "hi", 1)
      end
    end
  end
end
