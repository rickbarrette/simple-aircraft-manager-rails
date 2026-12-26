class EngineRecordingFlight < ApplicationRecord
  belongs_to :engine_recording
  belongs_to :flight_log
end
