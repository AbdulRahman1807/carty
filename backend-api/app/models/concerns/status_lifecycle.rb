# frozen_string_literal: true

# For models whose status columns are AASM state machines (orders, payments, refunds, returns,
# coupon reservations, email deliveries, the store, reviews).
#
# Status changes go through each machine's events; this adds what every such model needs:
# - allowed_transitions: the changes a machine allows, { "from" => ["to", ...] }, read from its
#   events, so the events are the only place the rules are written down;
# - a validation that holds direct writes (update!(status: ...), assigning the column) to the
#   same rules, so nothing can skip the lifecycle by writing the column;
# - helpers for error messages (which statuses an event starts from, and leads to).
module StatusLifecycle
  extend ActiveSupport::Concern

  included do
    validate :status_changes_follow_lifecycle, on: :update
  end

  class_methods do
    def allowed_transitions(machine = :default)
      @allowed_transitions ||= {}
      @allowed_transitions[machine.to_sym] ||= begin
        state_machine = aasm(machine.to_sym)
        table = state_machine.states.to_h { |state| [state.name.to_s, []] }
        state_machine.events.each do |event|
          event.transitions.each { |t| table[t.from.to_s] |= Array(t.to).map(&:to_s) }
        end
        table.transform_values(&:freeze).freeze
      end
    end

    # The statuses an event may start from.
    def statuses_allowing(event_name, machine = :default)
      lifecycle_event(event_name, machine).transitions.map { |t| t.from.to_s }.uniq
    end

    # The statuses an event can lead to.
    def statuses_reached_by(event_name, machine = :default)
      lifecycle_event(event_name, machine).transitions.flat_map { |t| Array(t.to) }.map(&:to_s).uniq
    end

    # "'confirmed' or 'processing'", for error messages.
    def allowed_statuses_sentence(event_name, machine = :default)
      statuses_allowing(event_name, machine).map { |s| "'#{s}'" }.to_sentence(two_words_connector: " or ", last_word_connector: " or ")
    end

    def lifecycle_event(event_name, machine = :default)
      aasm(machine.to_sym).events.find { |event| event.name == event_name.to_sym } ||
        raise(ArgumentError, "#{name} has no #{event_name.inspect} event")
    end
  end

  private

  def status_changes_follow_lifecycle
    AASM::StateMachineStore.fetch(self.class, true).machine_names.each do |machine|
      column = self.class.aasm(machine.to_sym).attribute_name.to_s
      next unless will_save_change_to_attribute?(column)

      from, to = attribute_change_to_be_saved(column)
      next if from.nil? || from.to_s == to.to_s
      next if self.class.allowed_transitions(machine).fetch(from.to_s, []).include?(to.to_s)

      errors.add(column.to_sym, "cannot transition from '#{from}' to '#{to}'")
    end
  end
end
