# Reads the tank gauges out of recordings kept from before they were
# (FuelComparison compares them with the fuel records).
class FuelLevelJob < ApplicationJob
  queue_as :default
  limits_concurrency to: 1, key: ->(aircraft_id) { aircraft_id }, duration: 15.minutes if respond_to?(:limits_concurrency)

  def self.unread(aircraft_id) = EngineRecording.where(aircraft_id: aircraft_id, fuel_levels: nil)

  def perform(aircraft_id)
    self.class.unread(aircraft_id).find_each do |recording|
      levels = begin
        content = EngineDataParser.inflate(recording.data.download)
        EngineRecordingSummary.new(EngineDataParser.new(content, filename: recording.filename).parse).fuel_levels
      rescue EngineDataParser::Error, ActiveStorage::FileNotFoundError => e
        Rails.logger.info("[fuel levels] recording #{recording.id}: #{e.class} #{e.message}")
        {}
      end
      recording.update_column(:fuel_levels, levels)
    end
  end
end
