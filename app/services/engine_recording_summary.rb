# What's kept in the database about a recording, so lists, matching, the
# flight map and trends don't have to read the file again: when and at what
# tach it ran, whether it flew, a simplified track, and its cruise readings.
class EngineRecordingSummary
  MIN_RUNNING_SAMPLES = 3
  FLYING_KNOTS = 45       # ground speed only seen in the air (or on the takeoff roll)
  FLYING_SECONDS = 30
  FLYING_HOURS = 0.1      # the monitor's own flight timer, when there's no GPS
  PATH_POINTS = 250

  # Cruise: the engine held steady for a while in flight. Readings there can be
  # compared from flight to flight; climbs, descents and taxiing can't.
  STEP_SECONDS = 5
  WINDOW = 24             # steps: 2 minutes
  STEADY_RPM = 80
  STEADY_FEET = 300
  CRUISE_RPM = 2000
  MIN_CRUISE_STEPS = 36   # 3 minutes
  CRUISE_KEYS = %i[rpm map fuel_flow oil_p oil_t volts gps_alt].freeze

  GAUGE_SECONDS = 120     # of engine running, at each end: the gauges wake up slowly and slosh

  def initialize(recording)
    @r = recording
  end

  def engine_ran? = @r[:rpm].nil? || @r.running.size >= MIN_RUNNING_SAMPLES

  def flew?
    return @flew if defined?(@flew)
    @flew = seconds_fast >= FLYING_SECONDS || @r[:flight_hours].to_a.compact.max.to_f >= FLYING_HOURS
  end

  def attributes
    tach = @r[:tach].to_a.compact.select(&:positive?)
    { kind: flew? ? "flight" : "ground_run", tail_number: @r.metadata[:aircraft_id].presence, unit_id: @r.metadata[:unit_id].presence,
      flight_number: @r.metadata[:flight_number].presence&.to_i, recorded_at: @r.started_at, utc_offset: @r.utc_offset,
      tach_start: tach.first, tach_end: (tach.last if tach.any? && tach.last >= tach.first), engine_hours: @r[:engine_hours].to_a.compact.select(&:positive?).last, run_seconds: @r.run_time.round,
      fuel_burned: @r.fuel_burned&.round(2), fuel_levels: fuel_levels, path: path, cruise: cruise }
  end

  # Gallons in the tanks by the monitor's gauges, just after start and just
  # before shutdown; empty when it has no gauges.
  def fuel_levels
    tanks = [ @r[:fuel_l], @r[:fuel_r] ].compact
    running = @r.running
    return {} if tanks.empty? || running.empty?
    total = ->(indexes) { median(indexes.filter_map { |i| (v = tanks.map { _1[i] }).all? && v.sum }) }
    start, stop = total.(running.take_while { @r.times[_1] - @r.times[running.first] <= GAUGE_SECONDS }),
                  total.(running.reverse.take_while { @r.times[running.last] - @r.times[_1] <= GAUGE_SECONDS })
    return {} unless start && stop && [ start, stop ].max.positive?
    { "start" => start.round(1), "end" => stop.round(1) }
  end

  # [[lat, lon], …] thinned for drawing many flights on one map.
  def path
    fixes = @r.track.to_a
    return nil if fixes.size < 2 || !flew?
    step = [ (fixes.size.to_f / PATH_POINTS).ceil, 1 ].max
    (fixes.each_slice(step).map(&:first) | [ fixes.last ]).map { |_, lat, lon| [ lat.round(4), lon.round(4) ] }
  end

  # Median readings in cruise, or nil when there wasn't any to speak of.
  def cruise
    return nil unless flew? && @r[:rpm]
    keys = (CRUISE_KEYS + @r.cht_keys + @r.egt_keys).select { @r[_1] }
    steps = sampled
    rpm = steps.map { @r[:rpm][_1].to_f }
    alt = @r[:gps_alt] && steps.map { @r[:gps_alt][_1] }
    steady = steps.each_index.select do |i|
      next if i < WINDOW || rpm[i] < CRUISE_RPM
      window = (i - WINDOW)..i
      spread(rpm[window]) <= STEADY_RPM && (alt.nil? || spread(alt[window].compact) <= STEADY_FEET)
    end
    return nil if steady.size < MIN_CRUISE_STEPS
    keys.to_h { |key| [ key.to_s, median(steady.filter_map { |i| @r[key][steps[i]] })&.round(2) ] }.compact.merge("minutes" => steady.size * STEP_SECONDS / 60)
  end

  private

  def seconds_fast
    speed = @r[:ground_speed] or return 0
    @r.times.each_index.select { speed[_1].to_f.between?(FLYING_KNOTS, GpsTrack::MAX_KNOTS) }.map { @r.times[_1].to_i }.uniq.size
  end

  # Indexes of one sample every STEP_SECONDS.
  def sampled
    due = nil
    @r.times.each_index.select do |i|
      next if due && @r.times[i] < due
      due = @r.times[i] + STEP_SECONDS
    end
  end

  def spread(values) = values.empty? ? 0 : values.max - values.min

  def median(values)
    return if values.empty?
    sorted = values.sort
    (sorted[(sorted.size - 1) / 2] + sorted[sorted.size / 2]) / 2.0
  end
end
