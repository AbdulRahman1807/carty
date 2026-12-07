require "test_helper"

class AddressIntelligenceProviderTest < ActiveSupport::TestCase
  setup do
    @original = ENV["ADDRESS_INTELLIGENCE_PROVIDER"]
    @original_logger = Rails.logger
    @log = StringIO.new
    Rails.logger = ActiveSupport::Logger.new(@log)
    AddressIntelligence.reset_providers!
  end

  teardown do
    Rails.logger = @original_logger
    @original ? ENV["ADDRESS_INTELLIGENCE_PROVIDER"] = @original : ENV.delete("ADDRESS_INTELLIGENCE_PROVIDER")
    AddressIntelligence.reset_providers!
  end

  test "a provider name nothing implements (such as the removed amazon adapter) uses the mock and logs a warning" do
    ENV["ADDRESS_INTELLIGENCE_PROVIDER"] = "amazon"

    assert_instance_of AddressIntelligence::MockProvider, AddressIntelligence.provider(organizations(:default))
    assert_match(/Unknown provider "amazon"/, @log.string)
  end

  test "mock, google and nominatim are the providers" do
    providers = {
      "mock" => AddressIntelligence::MockProvider,
      "google" => AddressIntelligence::GoogleAddressValidationProvider,
      "nominatim" => AddressIntelligence::NominatimProvider,
    }
    providers.each do |name, klass|
      ENV["ADDRESS_INTELLIGENCE_PROVIDER"] = name
      assert_instance_of klass, AddressIntelligence.provider(organizations(:default))
    end
    assert_no_match(/Unknown provider/, @log.string)
  end
end
