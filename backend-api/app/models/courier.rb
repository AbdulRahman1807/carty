# frozen_string_literal: true

# The couriers the store team ships with (config/couriers.yml): when an order is marked
# shipped with one of them, the customer's tracking link is built from the tracking number.
# Any other carrier can still be typed in, with a tracking link pasted by hand.
class Courier
  Entry = Data.define(:code, :name, :tracking_url, :tracking_page) do
    # The link the customer follows to track this shipment.
    def link_for(tracking_number)
      number = tracking_number.to_s.strip
      return tracking_page if tracking_url.blank? || number.empty?

      format(tracking_url, tracking_number: ERB::Util.url_encode(number))
    end

    def as_json(*)
      { code: code, name: name, links_to_shipment: tracking_url.present? }
    end
  end

  def self.list
    @list ||= YAML.load_file(Rails.root.join("config/couriers.yml")).map do |row|
      Entry.new(code: row.fetch("code"), name: row.fetch("name"), tracking_url: row["tracking_url"], tracking_page: row["tracking_page"])
    end.freeze
  end

  # The courier with this name (as the team picked or typed it), ignoring case and spaces.
  def self.named(name)
    key = normalize(name)
    return nil if key.empty?

    list.find { |courier| normalize(courier.name) == key || normalize(courier.code) == key }
  end

  def self.normalize(name)
    name.to_s.downcase.gsub(/[^a-z0-9]/, "")
  end
  private_class_method :normalize
end
