# What the flight map draws. For one flight: its track (from the track log, or
# the engine monitor's GPS) with altitude, speed and temperatures along it.
# For all of an aircraft's flights: a simplified line each.
class FlightMapData
  STEP_SECONDS = 5
  MAX_POINTS = 2000
  SPARSE_SECONDS = 60 # positions further apart than this are said to be interpolated

  # Point values after [lat, lon], in order.
  METRICS = %w[altitude speed cht].freeze

  def self.for_flight(flight)
    airports = Airport.lookup_all([ flight.departure_location, flight.destination_location ])
    ends = [ flight.departure_location, flight.destination_location ].map { airports[_1.to_s.upcase] }
    tracks = [ track_log(flight) ].compact.presence || recorded(flight)
    { tracks: tracks, airports: ends.compact.uniq.filter_map { airport(_1) }, ends: ends.map { _1 && point(_1) } }
  end

  def self.track_log(flight)
    track = TrackParser.parse_attachment(flight.track_log) or return
    step = [ (track.points.to_f / MAX_POINTS).ceil, 1 ].max
    coordinates = track.coordinates.each_slice(step).map(&:first) | [ track.coordinates.last ]
    { source: "track_log", points: coordinates.map { |lon, lat, alt| [ lat, lon, alt && (alt / TrackParser::FEET_TO_M).round, nil, nil ] } }
  rescue TrackParser::Error, ActiveStorage::FileNotFoundError
    nil
  end

  def self.recorded(flight)
    flight.engine_recordings.select(&:flight?).filter_map do |r|
      recording = r.leg(flight)
      fixes = recording.track.to_a
      next if fixes.size < 2
      gaps = fixes.each_cons(2).map { |a, b| recording.times[b[0]] - recording.times[a[0]] }
      { source: "engine", points: points(recording), interval: (gaps.max.round if gaps.max > SPARSE_SECONDS),
        fixes: (fixes.map { |_, lat, lon| [ lat, lon ] } if gaps.max > SPARSE_SECONDS) }
    rescue EngineDataParser::Error, ActiveStorage::FileNotFoundError
      nil
    end
  end

  # Samples to draw: every few seconds, and wherever the position was refreshed.
  def self.sample_indexes(recording)
    step = [ STEP_SECONDS, recording.duration / MAX_POINTS ].max
    due = nil
    indexes = recording.times.each_index.select do |i|
      next if due && recording.times[i] < due
      due = recording.times[i] + step
    end
    (indexes + recording.track.map(&:first)).uniq.sort
  end

  def self.points(recording)
    recording.positions(sample_indexes(recording)).map do |i, lat, lon|
      [ lat, lon, recording[:gps_alt]&.at(i)&.round, recording[:ground_speed]&.at(i)&.round,
        recording.cht_keys.filter_map { recording[_1][i] }.max&.round ]
    end
  end

  # Every flight, newest first: { id, date, route, path } with a recorded path,
  # or a straight line between its airports (straight: true).
  def self.for_aircraft(aircraft)
    flights = aircraft.flight_logs.recent_first.includes(:engine_recordings).to_a
    airports = Airport.lookup_all(flights.flat_map { [ _1.departure_location, _1.destination_location ] })
    drawn = Set.new
    lines = flights.filter_map do |f|
      recorded = f.engine_recordings.select { _1.path.present? }
      ends = [ f.departure_location, f.destination_location ].map { airports[_1.to_s.upcase] }
      base = { id: f.id, date: f.date.iso8601, route: f.route_summary }
      if recorded.any?
        paths = recorded.select { drawn.add?(_1.id) }.map(&:path) # a recording over several legs is drawn once
        base.merge(paths: paths) if paths.any?
      elsif ends.all? && ends.uniq.many? && ends.all? { point(_1) }
        base.merge(paths: [ ends.map { point(_1) } ], straight: true)
      end
    end
    { flights: lines, airports: airports.values.uniq.filter_map { airport(_1) } }
  end

  def self.point(airport) = airport.latitude && airport.longitude && [ airport.latitude.to_f.round(4), airport.longitude.to_f.round(4) ]
  def self.airport(airport) = point(airport)&.then { { code: airport.code, name: airport.name, at: _1 } }

  private_class_method :track_log, :recorded, :points, :point, :airport
end
