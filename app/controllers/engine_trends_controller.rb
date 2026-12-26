# Engine readings from flight to flight, and what has changed lately.
class EngineTrendsController < ApplicationController
  include AircraftScoped
  requires_permission :manage_components, only: :update

  def show
    @trends = EngineTrends.new(@aircraft)
  end

  # Starts the baseline over, after maintenance that changes the readings.
  def update
    attributes = params.require(:aircraft).permit(:engine_baseline_on, :engine_baseline_note)
    @aircraft.update!(engine_baseline_on: attributes[:engine_baseline_on].presence,
                      engine_baseline_note: attributes[:engine_baseline_note].to_s.squish.first(200).presence)
    EngineTrendJob.perform_later(@aircraft.id)
    log_event("component", t("flash.engine_trends.baseline_event"), notes: [ @aircraft.engine_baseline_on&.iso8601, @aircraft.engine_baseline_note ].compact.join(": ").presence)
    redirect_to aircraft_engine_trends_path(@aircraft), notice: t("flash.engine_trends.baseline_saved")
  end
end
