# Fuel records against the engine monitor's fuel flow (FuelComparison), and a
# new K-factor for the monitor.
class FuelComparisonsController < ApplicationController
  include AircraftScoped
  requires_permission :manage_components, only: :update
  requires_permission :manage_consumables, only: :check

  def show
    @comparison = FuelComparison.new(@aircraft)
    FuelLevelJob.perform_later(@aircraft.id) if @comparison.unread.positive? && !Viewer.enabled?
  end

  # The K-factor now set in the monitor, and since when.
  def update
    attributes = params.require(:aircraft).permit(:fuel_k_factor, :fuel_k_factor_on)
    if @aircraft.update(fuel_k_factor: attributes[:fuel_k_factor].presence, fuel_k_factor_on: attributes[:fuel_k_factor_on].presence)
      log_event("component", t("flash.fuel_comparisons.k_factor_event"),
                notes: [ @aircraft.fuel_k_factor_on&.iso8601, helpers.k_factor(@aircraft.fuel_k_factor) ].compact.join(": ").presence)
      redirect_to aircraft_fuel_comparison_path(@aircraft), notice: t("flash.fuel_comparisons.k_factor_saved")
    else
      redirect_to aircraft_fuel_comparison_path(@aircraft), alert: @aircraft.errors.full_messages.to_sentence
    end
  end

  # Marks a fuel record as right (or to be checked again).
  def check
    key = FuelComparison.new(@aircraft).then { _1.checks + _1.ignored }.map(&:key).find { _1 == params[:key] }
    if key
      keys = params[:right] == "1" ? @aircraft.fuel_checks_ignored | [ key ] : @aircraft.fuel_checks_ignored - [ key ]
      @aircraft.update_column(:fuel_checks_ignored, keys)
    end
    redirect_to aircraft_fuel_comparison_path(@aircraft)
  end
end
