# Makes a recording of the engine monitor file attached to a flight, so it's
# in the flight map and trends like those uploaded in bulk.
class EngineRecordingJob < ApplicationJob
  queue_as :default

  def perform(flight_id)
    flight = FlightLog.find_by(id: flight_id) or return
    old = flight.engine_recordings.where(source: "flight").to_a
    flight.engine_data.attached? ? keep(flight, old) : old.each(&:destroy!)
    EngineMatcher.apply!(flight.aircraft)
    AirTrailPushJob.push_later([ flight.id ])
    EngineTrendJob.perform_later(flight.aircraft_id)
  end

  private

  def keep(flight, old)
    content = EngineDataParser.inflate(flight.engine_data.download)
    digest = Digest::SHA256.hexdigest(content)
    old.each { _1.destroy! unless _1.digest == digest }
    recording = EngineRecording.find_by(aircraft_id: flight.aircraft_id, digest: digest)
    if recording # already uploaded in bulk
      recording.update!(confirmed_at: Time.current) unless recording.confirmed_at
    else
      recording = EngineRecording.store!(flight.aircraft, content, filename: flight.engine_data.filename.to_s, source: "flight",
                                                                   links_fixed: true, confirmed_at: Time.current)
    end
    recording.engine_recording_flights.find_or_create_by!(flight_log: flight)
  rescue EngineDataParser::Error, EngineRecording::NotRun, EngineRecording::Duplicate, ActiveStorage::FileNotFoundError => e
    Rails.logger.info("[engine recordings] flight #{flight.id}: #{e.class} #{e.message}")
  end
end
