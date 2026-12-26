require "test_helper"

class GpsTrackTest < ActiveSupport::TestCase
  T0 = Time.utc(2026, 3, 1, 12)

  def track(*samples)
    GpsTrack.new.tap { |g| samples.each_with_index { |(seconds, lat, lon), i| g.add(i, T0 + seconds, lat, lon) } }.points
  end

  test "an axis refreshed before the other is interpolated, not paired with the old value" do
    points = track([ 0, "N 41 30.00", "W 071 30.00" ], [ 240, "N 41 34.00", "W 071 30.00" ], [ 250, "N 41 34.00", "W 071 35.00" ], [ 480, "N 41 38.00", "W 071 40.00" ])
    assert_equal [ 0, 41.5, -71.5 ], points.first
    _, lat, lon = points[1]
    assert_in_delta 41.5667, lat, 0.0001
    assert_in_delta(-71.58, lon, 0.001) # 240/250 of the way, though the file still said 71 30.00
  end

  test "a default place before the first fix, garbled values and impossible jumps are dropped" do
    points = track([ 0, "N 39 4.05", "W 094 53.86" ], [ 200, "N 41 30.00", "W 071 30.00" ], [ 210, "G 41 0.99", "N 071 0.45" ], [ 215, "N 41 30.20", "W 000 0.30" ],
                   [ 220, "N 41 30.30", "W 071 30.30" ], [ 230, "N 14 30.40", "W 071 30.40" ], [ 240, "N 41 30.60", "W 071 30.60" ])
    assert points.all? { |_, lat, lon| lat.between?(41.49, 41.52) && lon.between?(-71.52, -71.49) }, points.inspect
    assert_operator points.size, :>=, 3
  end

  test "no position at all" do
    assert_empty track([ 0, "00 0.00", "000 0.00" ], [ 5, "00 0.00", "000 0.00" ])
    assert_empty track([ 0, "N 41 30.00", "W 071 30.00" ])
  end
end
