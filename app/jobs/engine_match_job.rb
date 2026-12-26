# Matches uploaded recordings again after a flight was logged or corrected.
class EngineMatchJob < ApplicationJob
  queue_as :default

  def perform(aircraft_id)
    aircraft = Aircraft.find_by(id: aircraft_id) and EngineMatcher.apply!(aircraft)
  end
end
