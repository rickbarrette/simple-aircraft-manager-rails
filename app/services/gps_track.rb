# Turns an engine monitor's position columns into a usable track.
#
# Monitors that take position from a panel GPS may refresh it only now and then
# (some for a few seconds every four minutes), latitude and longitude at
# different moments, and garble some values. A row's pair can therefore be a
# new latitude with an old longitude, miles off. So each axis is followed on
# its own: a value counts at the moment it changed, impossible jumps are
# dropped, and positions in between are interpolated.
class GpsTrack
  MAX_KNOTS = 400
  SLACK = 0.0025 # degrees: rounding of positions and times
  LATITUDE = /\A[NS] (\d{2}) (\d{1,2}\.\d+)\z/
  LONGITUDE = /\A[EW] (\d{3}) (\d{1,2}\.\d+)\z/

  def initialize
    @lat = []
    @lon = []
  end

  # A sample's texts ("N 41 35.60", "W 071 24.65"), in order.
  def add(index, time, lat_text, lon_text)
    note(@lat, index, time, lat_text, LATITUDE, "S") unless lat_text == @lat_text
    note(@lon, index, time, lon_text, LONGITUDE, "W") unless lon_text == @lon_text
    @lat_text = lat_text
    @lon_text = lon_text
  end

  # [[index, lat, lon], …] at each moment either axis was refreshed.
  def points
    lat = plausible(@lat, 60.0)
    return [] if lat.size < 2
    lon = plausible(@lon, 60.0 * Math.cos(lat.first[2] * Math::PI / 180).abs.clamp(0.1, 1))
    return [] if lon.size < 2
    from, to = [ lat.first[1], lon.first[1] ].max, [ lat.last[1], lon.last[1] ].min
    (lat + lon).select { _1[1].between?(from, to) }.uniq { _1[0] }.sort_by(&:first).map do |index, time, _|
      [ index, at(lat, time), at(lon, time) ]
    end
  end

  private

  # "N 41 35.60" → 41.5933; anything not exactly in that form is ignored.
  def note(axis, index, time, text, form, negative)
    m = form.match(text) or return
    minutes = m[2].to_f
    value = (m[1].to_i + minutes / 60) * (text.start_with?(negative) ? -1 : 1)
    axis << [ index, time, value.round(5) ] unless minutes >= 60 || value.abs < 0.1 || axis.last&.last == value.round(5)
  end

  # Splits an axis into runs that could have been flown. The longest is taken
  # as true (a GPS without a fix reports a default place), and others are kept
  # only where they connect to it.
  def plausible(axis, nm_per_degree)
    return [] if axis.empty?
    reachable = ->(a, b) { (b[2] - a[2]).abs <= SLACK + MAX_KNOTS / nm_per_degree * (b[1] - a[1]).abs / 3600.0 }
    runs = axis.chunk_while(&reachable).to_a
    main = runs.each_index.max_by { runs[_1].size }
    kept = [ runs[main] ]
    runs[(main + 1)..].each { |run| kept.push(run) if reachable.(kept.last.last, run.first) }
    runs[0...main].reverse_each { |run| kept.unshift(run) if reachable.(run.last, kept.first.first) }
    kept.flatten(1)
  end

  def at(axis, time)
    i = axis.bsearch_index { _1[1] >= time } or return axis.last[2]
    b = axis[i]
    return b[2] if i.zero? || b[1] == time
    a = axis[i - 1]
    (a[2] + (b[2] - a[2]) * ((time - a[1]) / (b[1] - a[1]).to_f)).round(5)
  end
end
