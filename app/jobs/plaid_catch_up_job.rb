# Plaid fetches a bank's history in the background after it's connected:
# the last month within seconds, the rest within minutes, sometimes longer.
# This reads it again, less and less often, until it's all there, rather
# than leave a new bank empty for the two hours to the next refresh.
class PlaidCatchUpJob < ApplicationJob
  queue_as :default

  WAITS = [ 20.seconds, 1.minute, 3.minutes, 10.minutes, 30.minutes ].freeze

  def self.follow(import, step: 0)
    return if !import.ok? || import.complete? || step >= WAITS.size

    set(wait: WAITS[step]).perform_later(import.connection.id, step)
  end

  def perform(connection_id, step)
    connection = PlaidConnection.readable.find_by(id: connection_id) or return # disconnected meanwhile

    result = connection.budget.refresh.connection!(connection)
    self.class.follow(result.imports.first, step: step + 1)
  end
end
