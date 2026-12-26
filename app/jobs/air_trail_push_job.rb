# Create/update one flight in its pilot's AirTrail account.
class AirTrailPushJob < ApplicationJob
  queue_as :default
  # One at a time per pilot, so two jobs for a new flight can't both create it.
  limits_concurrency to: 1, group: "AirTrail", duration: 15.minutes, key: ->(flight_id) { "user_#{FlightLog.where(id: flight_id).pick(:user_id)}" } if respond_to?(:limits_concurrency)
  retry_on AirTrailClient::NetworkError, wait: :polynomially_longer, attempts: 6
  discard_on AirTrailClient::AuthError # recorded on the connection; user must fix the key

  # Flights whose engine recordings changed: the ones their pilots sync.
  def self.push_later(flight_ids)
    return if flight_ids.empty?
    ActiveRecord.after_all_transactions_commit do
      FlightLog.where(id: flight_ids, user_id: AirTrailConnection.active.select(:user_id)).ids.each { perform_later(_1) }
    end
  end

  def perform(flight_log_id)
    flight = FlightLog.includes(:aircraft, user: :air_trail_connection).find_by(id: flight_log_id) or return
    connection = flight.user&.air_trail_connection
    return unless connection&.enabled?
    return unless AirTrailFlightData.exportable?(flight)
    AirTrailSyncer.new(connection).push(flight)
  end
end
