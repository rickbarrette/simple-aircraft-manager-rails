require "test_helper"

class EngineMatcherTest < ActiveSupport::TestCase
  include EngineFiles

  setup { @aircraft = create_aircraft(tail_number: "N12345") }

  def results = EngineMatcher.new(@aircraft, @aircraft.engine_recordings.to_a).results

  test "pairs by tach and works out how slow the clock is" do
    flights = [ [ "2026-03-05", 100.0, 101.2 ], [ "2026-03-07", 101.2, 102.0 ], [ "2026-03-09", 102.0, 102.5 ] ].map { |d, a, b| log_flight(@aircraft, d, a, b) }
    store_recording(@aircraft, from: 100.03, to: 101.18, at: "2026/03/01 09:00:00", number: 1)
    store_recording(@aircraft, from: 101.18, to: 102.01, at: "2026/03/03 09:00:00", number: 2)
    store_recording(@aircraft, from: 102.01, to: 102.52, at: "2026/03/05 09:00:00", number: 3)
    assert_equal flights.map { [ _1 ] }, results.map(&:flights)
    assert_equal [ 4, 4, 4 ], results.map(&:shift_days)
    assert results.none?(&:date_disagrees?)
  end

  test "after the clock is set, earlier recordings keep their correction and later ones need none" do
    10.times do |i|
      day = Date.new(2026, 3, 1) + i * 2
      monitor = i < 5 ? day - 4 : day
      log_flight(@aircraft, day, 100 + i, 101 + i)
      store_recording(@aircraft, from: 100.0 + i, to: 101.0 + i, at: monitor.strftime("%Y/%m/%d 09:00:00"), number: i)
    end
    assert_equal [ 4 ] * 5 + [ 0 ] * 5, results.map(&:shift_days)
  end

  test "a flight logged under another date is pointed out; the clock follows its neighbors" do
    4.times do |i|
      day = Date.new(2026, 3, 1) + i * 2
      log_flight(@aircraft, i == 1 ? day + 9 : day, 100 + i, 101 + i)
      store_recording(@aircraft, from: 100.0 + i, to: 101.0 + i, at: day.strftime("%Y/%m/%d 09:00:00"), number: i)
    end
    assert_equal [ 0, 0, 0, 0 ], results.map(&:shift_days)
    assert_equal [ false, true, false, false ], results.map(&:date_disagrees?)
  end

  test "one recording over several legs, several recordings of one flight, and rounding" do
    a = log_flight(@aircraft, "2026-03-01", 100.0, 100.6)
    b = log_flight(@aircraft, "2026-03-01", 100.6, 101.0)
    c = log_flight(@aircraft, "2026-03-01", 101.0, 102.0)
    store_recording(@aircraft, from: 100.02, to: 101.04, number: 1)
    store_recording(@aircraft, from: 101.04, to: 101.5, number: 2)
    store_recording(@aircraft, from: 101.5, to: 102.03, number: 3)
    assert_equal [ [ a, b ], [ c ], [ c ] ], results.map(&:flights)
  end

  test "a ground run is linked only to a flight nothing else covers" do
    flown = log_flight(@aircraft, "2026-03-01", 100.0, 101.0)
    run_up = log_flight(@aircraft, "2026-03-02", 101.0, 101.2)
    store_recording(@aircraft, from: 100.0, to: 100.9, number: 1)
    store_recording(@aircraft, from: 100.9, to: 101.0, speed: 0, number: 2)
    store_recording(@aircraft, from: 101.0, to: 101.2, speed: 0, number: 3)
    assert_equal [ [ flown ], [], [ run_up ] ], results.map(&:flights)
  end

  test "a correction never puts a recording in the future" do
    today = Time.zone.today
    log_flight(@aircraft, today - 3, 100, 101)
    store_recording(@aircraft, from: 100.0, to: 101.0, at: (today - 7).strftime("%Y/%m/%d 09:00:00"), number: 1)
    store_recording(@aircraft, from: 101.0, to: 102.0, at: (today - 1).strftime("%Y/%m/%d 09:00:00"), number: 2) # the clock was set
    assert_equal [ 4, 0 ], results.map(&:shift_days)
  end

  test "saving keeps links chosen by hand, and a flight logged later is picked up" do
    first = log_flight(@aircraft, "2026-03-01", 100, 101)
    r1 = store_recording(@aircraft, from: 100.0, to: 101.0, number: 1)
    r2 = store_recording(@aircraft, from: 101.0, to: 102.0, number: 2)
    r1.update!(links_fixed: true)
    EngineMatcher.apply!(@aircraft)
    assert_empty r1.reload.flight_logs
    assert_empty r2.reload.flight_logs
    second = nil
    perform_enqueued_jobs { second = log_flight(@aircraft, "2026-03-01", 101, 102) }
    assert_equal [ second ], r2.reload.flight_logs.to_a
    assert_empty first.reload.engine_recordings
  end
  include ActiveJob::TestHelper

  test "a short flight isn't given its neighbors' recordings for touching them within rounding" do
    aircraft = create_aircraft(tail_number: "N54321")
    before = log_flight(aircraft, Date.new(2026, 3, 1), 100.0, 100.7)
    short = log_flight(aircraft, Date.new(2026, 3, 5), 100.7, 100.8)
    after = log_flight(aircraft, Date.new(2026, 3, 9), 100.8, 102.0)
    recordings = [ store_recording(aircraft, from: 100.02, to: 100.75), store_recording(aircraft, from: 100.75, to: 102.0, at: "2026/03/09 09:00:00", number: 2) ]
    EngineMatcher.apply!(aircraft)
    assert_equal [ [ before ], [ after ] ], recordings.map { _1.reload.flight_logs.to_a }
    assert_empty short.engine_recordings
  end

  test "a short hop's own recording is matched though the readings are rounded" do
    aircraft = create_aircraft(tail_number: "N54321")
    hop = log_flight(aircraft, Date.new(2026, 3, 1), 101.0, 101.1)
    recording = store_recording(aircraft, from: 101.02, to: 101.15)
    EngineMatcher.apply!(aircraft)
    assert_equal [ hop ], recording.reload.flight_logs.to_a
  end
end
