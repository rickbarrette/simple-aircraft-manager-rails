require "test_helper"

class RecordedTrackTest < ActiveSupport::TestCase
  include EngineFiles

  setup do
    @a = create_aircraft(tail_number: "N12345")
    @flight = log_flight(@a, Date.new(2026, 3, 5), 100.0, 100.5)
  end

  test "the recording's positions, altitudes in meters, and times with the clock corrected" do
    store_recording(@a, from: 100.0, to: 100.5, at: "2026/03/01 09:00:00")
    EngineMatcher.apply!(@a)
    track = RecordedTrack.for(@flight.reload)

    assert_equal [ "csv", "Flt0001.csv" ], track.values_at(:sourceFormat, :sourceName)
    lon, lat, altitude = track[:coordinates].first
    assert_in_delta(-71.5, lon, 0.01)
    assert_in_delta 41.5, lat, 0.01
    assert_equal 914.4, altitude # 3,000 ft
    assert_equal Time.utc(2026, 3, 5, 13), Time.at(track[:times].first).utc # 4 days slow
    assert_equal [ 95 ], track[:groundSpeedKt].uniq
    assert_equal [ false ], track[:ground].uniq
    sizes = track.values_at(:times, :estimated, :ground, :groundSpeedKt).map(&:size).uniq
    assert_equal [ track[:coordinates].size ], sizes
    assert_equal track[:times], track[:times].uniq.sort
    assert_not track[:estimated].drop(1).any?
  end

  test "the way between positions minutes apart is marked estimated" do
    every_four_minutes = ->(i) { m = 30 + (i / 48) * 4; [ format("N 41 %.2f", m % 60), format("W 071 %.2f", m % 60) ] }
    store_recording(@a, from: 100.0, to: 100.5, gps: every_four_minutes)
    EngineMatcher.apply!(@a)
    assert RecordedTrack.for(@flight.reload)[:estimated].all?
  end

  test "a leg of a longer recording is only that leg; none without GPS" do
    second = log_flight(@a, Date.new(2026, 3, 5), 100.5, 101.0)
    slow = ->(i) { [ format("N 41 %.2f", 10 + i / 24.0), format("W 071 %.2f", 10 + i / 24.0) ] }
    recording = store_recording(@a, from: 100.0, to: 101.0, legs: [ 100.5 ], gps: slow)
    EngineMatcher.apply!(@a)
    first, last = [ @flight, second ].map { RecordedTrack.for(_1.reload)[:times] }
    assert_operator first.last, :<=, last.first
    assert_in_delta first.last - first.first, last.last - last.first, 180
    recording.destroy!
    assert_nil RecordedTrack.for(@flight.reload)
  end
end
