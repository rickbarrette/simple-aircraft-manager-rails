# The tank gauges at the start and end of each recording (null until they've
# been read), and the monitor's fuel flow calibration.
class AddFuelComparison < ActiveRecord::Migration[8.1]
  def change
    add_column :engine_recordings, :fuel_levels, :json
    add_column :aircraft, :fuel_k_factor, :decimal, precision: 12, scale: 4
    add_column :aircraft, :fuel_k_factor_on, :date
    add_column :aircraft, :fuel_checks_ignored, :json, default: [], null: false
  end
end
