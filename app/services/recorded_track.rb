# A flight's track from its engine recordings, as AirTrail's TrackInput:
# coordinates [lon, lat, altitude_m] with a time, ground speed and whether the
# way there is estimated for each.
#
# Times have the monitor's clock error taken out, to the day.
class RecordedTrack
  Sample = Struct.new(:time, :lat, :lon, :altitude, :speed, :estimated)

  def self.for(flight)
    samples = flight.engine_recordings.select(&:flight?).flat_map { of_recording(_1, flight) }.sort_by(&:time).uniq(&:time)
    return if samples.size < 2
    name = flight.engine_recordings.find(&:flight?).filename
    altitudes, speeds = filled(samples.map(&:altitude)), filled(samples.map(&:speed))
    track = {
      coordinates: samples.each_with_index.map { |s, i| [ s.lon, s.lat, altitudes && (altitudes[i] * TrackParser::FEET_TO_M).round(1) ].compact },
      sourceFormat: "csv", sourceName: name.first(255),
      times: samples.map(&:time),
      estimated: samples.map(&:estimated),
      # Said to be airborne throughout: AirTrail would otherwise take the
      # monitor's altitude of 0 for the ground, and work out wrong takeoff times.
      ground: samples.map { false }
    }
    track[:groundSpeedKt] = speeds.map(&:round) if speeds
    track
  end

  def self.of_recording(recording, flight)
    leg = recording.leg(flight)
    fixes = leg.track.to_a
    return [] if fixes.size < 2
    k = 0
    leg.positions(FlightMapData.sample_indexes(leg)).map.with_index do |(i, lat, lon), n|
      k += 1 while k < fixes.size - 2 && fixes[k + 1][0] < i
      gap = leg.times[fixes[k + 1][0]] - leg.times[fixes[k][0]]
      Sample.new((leg.times[i] + recording.clock_shift_days.days).to_i, lat, lon, leg[:gps_alt]&.at(i), leg[:ground_speed]&.at(i),
                 n.zero? || gap > FlightMapData::SPARSE_SECONDS)
    end
  rescue EngineDataParser::Error, ActiveStorage::FileNotFoundError
    []
  end
  private_class_method :of_recording

  # Blanks take the value before them (or the first one); nil if all are blank.
  def self.filled(values)
    last = values.compact.first or return
    values.map { last = _1 || last }
  end
  private_class_method :filled
end
