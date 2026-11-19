# test/integration/cart_concurrency_test.rb
# frozen_string_literal: true

require "test_helper"

class CartConcurrencyTest < ActiveSupport::TestCase
  # Disable transactional tests so separate threads check out independent PostgreSQL connections
  # and real database commits/unique constraint violations occur at the PostgreSQL layer.
  self.use_transactional_tests = false

  setup do
    @org = Organization.find_by(slug: "carty") || organizations(:default)
    @user = User.create!(
      email_address: "concurrent-cart-#{SecureRandom.hex(6)}@example.com",
      password: "password123",
      role: "customer",
      organization: @org
    )
  end

  teardown do
    if @user&.persisted?
      CartItem.where(cart_id: @user.cart&.id).delete_all if @user.cart
      Cart.where(user_id: @user.id).delete_all
      @user.destroy
    end
  end

  test "concurrent threads attempting cart creation converge on one cart without duplicates" do
    barrier = Concurrent::CyclicBarrier.new(2)
    cart_ids = Concurrent::Array.new
    errors = Concurrent::Array.new

    threads = 2.times.map do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          barrier.wait

          begin
            cart = Cart.find_by(user_id: @user.id, org_id: @org.id)
            unless cart
              begin
                cart = Cart.create!(user_id: @user.id, org_id: @org.id)
              rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid => e
                if e.is_a?(ActiveRecord::RecordInvalid) && !e.record.errors.of_kind?(:user_id, :taken)
                  raise
                end
                cart = Cart.find_by!(user_id: @user.id, org_id: @org.id)
              end
            end
            cart_ids << cart.id
          rescue => err
            errors << err
          end
        end
      end
    end

    threads.each(&:join)

    assert_empty errors, "Expected zero unhandled errors, got: #{errors.map(&:message)}"
    assert_equal 2, cart_ids.size, "Both threads should successfully obtain a cart"
    assert_equal cart_ids.first, cart_ids.last, "Both threads must return the identical canonical cart ID"

    # Direct database verification
    db_count = Cart.where(user_id: @user.id, org_id: @org.id).count
    assert_equal 1, db_count, "Database must contain exactly 1 cart for this user and organization"
  end

  test "raw concurrent SQL INSERT triggers PostgreSQL unique constraint" do
    # First insert
    ActiveRecord::Base.connection.execute(
      ActiveRecord::Base.sanitize_sql([
        "INSERT INTO carts (user_id, org_id, created_at, updated_at) VALUES (?, ?, NOW(), NOW())",
        @user.id, @org.id,
      ])
    )

    # Second concurrent insert must raise RecordNotUnique from PostgreSQL
    assert_raises(ActiveRecord::RecordNotUnique) do
      ActiveRecord::Base.connection.execute(
        ActiveRecord::Base.sanitize_sql([
          "INSERT INTO carts (user_id, org_id, created_at, updated_at) VALUES (?, ?, NOW(), NOW())",
          @user.id, @org.id,
        ])
      )
    end
  end
end
