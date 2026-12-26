require "test_helper"

class FuelComparisonFlowTest < ActionDispatch::IntegrationTest
  include EngineFiles
  include ActiveJob::TestHelper

  setup do
    @owner = create_user
    @pilot = create_user
    @aircraft = create_aircraft(owner: @owner, pilot: @pilot, tail_number: "N12345", tach_time: 112)
    sign_in @owner
  end

  def fly
    6.times do |i|
      tach = 100 + i * 2
      @aircraft.all_engine_recordings.create!(filename: "f#{i}", digest: SecureRandom.hex(32), kind: "flight", recorded_at: Time.utc(2026, 1, 1 + i, 15), tach_start: tach, tach_end: tach + 2,
                                              fuel_burned: 12.6, fuel_levels: { "start" => 22, "end" => 10 }, confirmed_at: Time.current)
      @aircraft.consumable_records.create!(record_type: "fuel", date: Date.new(2026, 1, 1 + i), quantity_added: 12, flight_hours: tach + 2) unless i == 1
    end
  end

  test "the tab and the map tab show once there's something on them" do
    get aircraft_consumable_records_path(@aircraft)
    assert_select "a[href='#{aircraft_fuel_comparison_path(@aircraft)}']", 0
    assert_select "nav a[href='#{aircraft_engine_trends_path(@aircraft)}']", 0
    assert_select "nav a[href='#{aircraft_flight_map_path(@aircraft)}']", 0
    get aircraft_fuel_comparison_path(@aircraft)
    assert_includes response.body, "Nothing to compare yet"

    fly
    log_flight(@aircraft, "2026-01-01", 100, 102)
    get aircraft_consumable_records_path(@aircraft)
    assert_select "a[href='#{aircraft_fuel_comparison_path(@aircraft)}']", "Fuel vs. monitor"
    assert_select "a[href='#{aircraft_fuel_comparison_path(@aircraft, anchor: "records-to-check")}']", "See them"
    get aircraft_engine_recordings_path(@aircraft)
    assert_select "nav.md\\:flex a.tab-active", "Engine"
    get aircraft_flight_map_path(@aircraft)
    assert_select "nav.md\\:flex a.tab-active", "Flight map"
  end

  test "a missing fill can be added from the page, or put aside" do
    fly
    get aircraft_fuel_comparison_path(@aircraft)
    assert_response :success
    assert_select ".fuel-check", 1
    link = css_select(".fuel-check a").first["href"]
    get link
    assert_equal 12, css_select("input[name='consumable_record[quantity_added]']").first["value"].to_f
    assert_select "input[name='consumable_record[date]'][value='2026-01-03']"
    assert_select "input[name='consumable_record[flight_hours]'][value='104.0']"

    key = FuelComparison.new(@aircraft).checks.first.key
    post check_aircraft_fuel_comparison_path(@aircraft), params: { key: key, right: 1 }
    follow_redirect!
    assert_select ".fuel-check", 0
    assert_includes response.body, "1 you marked as right"
    post check_aircraft_fuel_comparison_path(@aircraft), params: { key: key, right: 0 }
    post check_aircraft_fuel_comparison_path(@aircraft), params: { key: "made-up", right: 1 }
    assert_empty @aircraft.reload.fuel_checks_ignored
  end

  test "the K-factor is worked out and saved" do
    fly
    @aircraft.consumable_records.create!(record_type: "fuel", date: "2026-01-03", quantity_added: 12, flight_hours: 104)
    patch aircraft_fuel_comparison_path(@aircraft), params: { aircraft: { fuel_k_factor: "68000", fuel_k_factor_on: "" } }
    follow_redirect!
    assert_select "[data-k-factor-target=result]", "71400" # reads 5% high
    assert_includes response.body, "The monitor reads 5.0% high"
    patch aircraft_fuel_comparison_path(@aircraft), params: { aircraft: { fuel_k_factor: "71400", fuel_k_factor_on: "2026-02-01" } }
    follow_redirect!
    assert_includes response.body, "Nothing to compare yet since the K-factor was changed"
    patch aircraft_fuel_comparison_path(@aircraft), params: { aircraft: { fuel_k_factor: "-1" } }
    assert_equal 71_400, @aircraft.reload.fuel_k_factor
  end

  test "pilots look but don't change; others see nothing" do
    fly
    key = FuelComparison.new(@aircraft).checks.first.key
    sign_in @pilot
    get aircraft_fuel_comparison_path(@aircraft)
    assert_response :success
    assert_select "form[action='#{aircraft_fuel_comparison_path(@aircraft)}']", 0
    patch aircraft_fuel_comparison_path(@aircraft), params: { aircraft: { fuel_k_factor: "5" } }
    post check_aircraft_fuel_comparison_path(@aircraft), params: { key: key, right: 1 }
    assert_nil @aircraft.reload.fuel_k_factor
    assert_empty @aircraft.fuel_checks_ignored
    sign_in create_user
    get aircraft_fuel_comparison_path(@aircraft)
    assert_response :not_found
  end

  test "recordings from before are read in the background" do
    store_recording(@aircraft, from: 100.0, to: 101.0, tanks: [ 22, 16 ])
    EngineRecording.update_all(fuel_levels: nil)
    perform_enqueued_jobs { get aircraft_fuel_comparison_path(@aircraft) }
    assert_includes response.body, "Reading the fuel gauges of 1 recording"
    assert EngineRecording.first.fuel_levels.present?
    assert_no_enqueued_jobs(only: FuelLevelJob) { get aircraft_fuel_comparison_path(@aircraft) }
  end

  test "an archive carries the K-factor" do
    @aircraft.update!(fuel_k_factor: 68_000, fuel_k_factor_on: "2026-01-01", fuel_checks_ignored: [ "missing:abc" ])
    path = File.join(Dir.mktmpdir, "a.sam.zip")
    AircraftArchive::Exporter.new(@aircraft).write_to(path)
    copy = AircraftArchive::Importer.new(path, owner: @owner, tail_number: "N54321").run[:aircraft]
    assert_equal [ 68_000, Date.new(2026, 1, 1), [ "missing:abc" ] ], [ copy.fuel_k_factor, copy.fuel_k_factor_on, copy.fuel_checks_ignored ]
  end
end
