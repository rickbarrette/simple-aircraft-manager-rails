require "test_helper"

class FuelComparisonTest < ActiveSupport::TestCase
  include EngineFiles

  setup { @aircraft = create_aircraft(owner: create_user) }

  # Two-hour flights that burn 12 gallons from full tanks (22), each filled up
  # afterwards. reads: the monitor's error; fills: gallons logged per flight,
  # by number (nil: not logged).
  def fly(count, reads: 1.0, fills: {}, from: 0, gauges: true)
    (from...from + count).each do |i|
      tach = 100.0 + i * 2
      burned = 12 + (i % 3 - 1) * 0.3
      day = Date.new(2026, 1, 1) + i
      @aircraft.all_engine_recordings.create!(filename: "f#{i}", digest: SecureRandom.hex(32), kind: "flight", recorded_at: day.to_time(:utc) + 15.hours,
                                              tach_start: tach, tach_end: tach + 2, fuel_burned: 12 * reads, confirmed_at: Time.current,
                                              fuel_levels: gauges ? { "start" => 22.0, "end" => (22 - burned).round(1) } : {})
      gallons = fills.fetch(i, burned)
      add(day, gallons, tach + 2) if gallons
    end
  end

  def add(date, gallons, tach) = @aircraft.consumable_records.create!(record_type: "fuel", date: date, quantity_added: gallons, flight_hours: tach)
  def comparison = FuelComparison.new(@aircraft.reload)

  test "tells how far the monitor reads off, and leaves small differences alone" do
    fly(12, reads: 1.05)
    c = comparison
    assert_empty c.checks
    assert_equal 1, c.stretches.size
    assert_in_delta 0.05, c.current.error, 0.01
    assert c.current.enough?
    assert c.current.off?
    @aircraft.engine_recordings.update_all(fuel_burned: 12.05)
    refute comparison.current.off?
  end

  test "a fill not logged, or logged wrong, is found and kept out of the comparison" do
    fly(14, fills: { 4 => nil, 8 => 2.0, 10 => 22.0 })
    c = comparison
    assert_equal [ [ "missing", nil ], [ "low", 2.0 ], [ "high", 22.0 ] ], c.checks.map { [ _1.kind, _1.logged&.to_f ] }
    missing = c.checks.first
    assert_equal [ Date.new(2026, 1, 6), 110.0 ], [ missing.date, missing.tach ]
    assert_in_delta 12, missing.gallons, 0.5
    assert_in_delta 0, c.current.error, 0.02

    @aircraft.update!(fuel_checks_ignored: [ c.checks.second.key ])
    assert_equal %w[missing high], comparison.checks.map(&:kind)
    assert_equal %w[low], comparison.ignored.map(&:kind)
    add(missing.date, 12, missing.tach)
    assert_equal %w[high], comparison.checks.map(&:kind)
  end

  test "gauges that don't follow the burn raise nothing" do
    fly(8, fills: { 4 => nil })
    @aircraft.engine_recordings.find_by(filename: "f4").update!(fuel_levels: { "start" => 22.0, "end" => 2.0 })
    assert_empty comparison.checks
  end

  test "partial fills are corrected by the gauges" do
    fly(7)
    @aircraft.engine_recordings.find_by(filename: "f6").update!(fuel_levels: { "start" => 16.0, "end" => 4.0 })
    @aircraft.consumable_records.find_by(flight_hours: 112).update!(quantity_added: 5.7)
    last = comparison.intervals.last
    assert_in_delta 5.7, last.added, 0.01
    assert_in_delta 11.7, last.used, 0.01
  end

  test "the numbers start over where the error jumps, and when the K-factor changed" do
    fly(10, reads: 0.88)
    fly(10, reads: 1.03, from: 10)
    c = comparison
    assert_equal 2, c.stretches.size
    assert_in_delta(-0.12, c.stretches.first.error, 0.02)
    assert_in_delta 0.03, c.current.error, 0.02

    @aircraft.update!(fuel_k_factor_on: Date.new(2026, 1, 15))
    assert_operator comparison.current.from, :>=, Date.new(2026, 1, 15)
    @aircraft.update!(fuel_k_factor_on: Date.new(2026, 6, 1))
    assert_nil comparison.current
    assert comparison.stretches.any?
  end

  test "without gauges it goes from record to record, wherever flights' fuel is logged" do
    fly(10, reads: 1.05, gauges: false)
    c = comparison
    refute c.gauges?
    assert_empty c.checks
    assert_in_delta 0.05, c.current.error, 0.01
    # Fuel logged with the flight it was bought before.
    @aircraft.consumable_records.each { |r| r.update!(flight_log: log_flight(@aircraft, r.date, r.flight_hours, r.flight_hours + 2), flight_hours: r.flight_hours + 2) }
    assert_in_delta 0.05, comparison.current.error, 0.01
  end

  test "flying that wasn't recorded is skipped, and nothing is needed to ask" do
    assert_empty comparison.stretches
    assert_nil comparison.current
    fly(8)
    @aircraft.engine_recordings.find_by(filename: "f4").destroy
    tachs = comparison.all_intervals.map { [ _1.from_tach, _1.tach ] }
    refute(tachs.any? { |from, to| from < 109 && to > 109 })
    assert tachs.any?
  end

  test "the manual's K-factor formula" do
    assert_in_delta 70_040, FuelComparison.new_k_factor(68_000, burned: 103, used: 100), 0.01
    assert_nil FuelComparison.new_k_factor(nil, burned: 103, used: 100)
    assert_nil FuelComparison.new_k_factor(68_000, burned: 103, used: 0)
  end

  test "gauges are read when a recording is saved, and later from ones kept before" do
    r = store_recording(@aircraft, from: 100.0, to: 101.0, tanks: [ 22, 16 ])
    assert_in_delta 21.9, r.fuel_levels["start"], 0.15
    assert_in_delta 16.1, r.fuel_levels["end"], 0.15
    levels = r.fuel_levels
    none = store_recording(@aircraft, from: 101.0, to: 102.0, name: "none.csv")
    assert_equal({}, none.fuel_levels)
    EngineRecording.update_all(fuel_levels: nil)
    assert_equal 2, comparison.unread
    FuelLevelJob.perform_now(@aircraft.id)
    assert_equal [ levels, {} ], [ r, none ].map { _1.reload.fuel_levels }
    assert_equal 0, comparison.unread
  end
end
