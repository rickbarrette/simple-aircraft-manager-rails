# Fuel put in the tanks (fuel records) against fuel burned by the engine
# monitor's flow meter, from fill to fill.
#
# Fuel used between two fills is what was added since the first, plus what the
# gauges say the tanks lost: with full tanks both times, just what was added.
# The gauges also show fills that weren't logged, or logged with an amount that
# can't be right; stretches with one of those are left out until it's settled.
#
# The flow meter's error changes when its K-factor does (pulses per gallon), so
# the fills are split where the error clearly jumped, and only the latest part
# counts for a new K-factor.
class FuelComparison
  MIN_RISE = 2.5       # gallons on the gauges between two recordings
  MISSING = 5          # the least unlogged fuel worth asking about
  WRONG = 4            # gallons a record may differ from the gauges
  WRONG_SHARE = 0.35   # or this share, whichever is more
  GAUGE_ERROR = 4      # gauges that disagree this much with the burn aren't trusted
  REACH = 2.5          # tach hours a record may be from its rise
  MIN_FILLS = 5        # to work out a K-factor
  MIN_GALLONS = 50
  NEIGHBORS = 5        # fills either way that tell what's odd
  ODD_SHARE = 0.25
  ODD_GALLONS = 3
  SHIFT_FILLS = 6      # on each side of a jump
  SHIFT = 0.04
  SHIFT_SURE = 4       # standard errors

  # Fuel appearing on the gauges between two recordings.
  Rise = Struct.new(:tach, :from, :to, :date, :index, :digest, :sure, keyword_init: true) do
    def gallons = to - from
  end

  Fill = Struct.new(:record, :from, :to, keyword_init: true) do
    def gallons = record.quantity_added.to_f
    def distance(tach) = [ from - tach, tach - to, 0 ].max
  end

  # A fuel record to check. kind: missing, low or high.
  Check = Struct.new(:kind, :date, :tach, :gallons, :from, :to, :record, :key, keyword_init: true) do
    def logged = record&.quantity_added
  end

  # From one fill to the next.
  Interval = Struct.new(:from_date, :date, :from_tach, :tach, :added, :used, :burned, keyword_init: true) do
    def hours = tach - from_tach
  end

  # Fills over which the monitor read the same way.
  Stretch = Struct.new(:intervals, keyword_init: true) do
    def from = intervals.first.from_date
    def to = intervals.last.date
    def used = intervals.sum(&:used)
    def burned = intervals.sum(&:burned)
    def hours = intervals.sum(&:hours)
    def fills = intervals.size
    def ratio = burned / used
    def error = ratio - 1 # positive: the monitor reads high
    def enough? = fills >= MIN_FILLS && used >= MIN_GALLONS

    # Standard error of the ratio, from how much the fills scatter around it.
    def margin
      return Float::INFINITY if fills < 2
      Math.sqrt(fills / (fills - 1.0) * intervals.sum { (_1.burned - ratio * _1.used)**2 }) / used
    end

    # Off by more than a percent, and by more than the scatter explains.
    def off? = error.abs >= 0.01 && error.abs > 2 * margin
  end

  attr_reader :aircraft

  def initialize(aircraft)
    @aircraft = aircraft
  end

  def self.for?(aircraft) = aircraft.engine_recordings.where("fuel_burned > 0").exists?

  def recordings
    @recordings ||= aircraft.engine_recordings.where("fuel_burned > 0").where.not(tach_start: nil).where.not(tach_end: nil).chronological
                            .select(:id, :aircraft_id, :digest, :tach_start, :tach_end, :fuel_burned, :fuel_levels, :recorded_at, :clock_shift_days).to_a
  end

  # Recordings whose gauges haven't been read yet (from before this was here).
  def unread = @unread ||= recordings.count { _1.fuel_levels.nil? }
  def gauges? = recordings.any? { _1.fuel_levels.present? }

  # Fuel records to check, without the ones marked as right.
  def checks = all_checks.reject { ignored?(_1) }
  def ignored = all_checks.select { ignored?(_1) }

  # Between fills, without the odd ones out (a partial fill, say).
  def intervals = @intervals ||= all_intervals.reject.with_index { |_, i| odd?(i) }
  def all_intervals = @all_intervals ||= gauges? ? gauge_intervals : plain_intervals
  def left_out = all_intervals.size - intervals.size

  # Oldest first. Starts over on the date the K-factor was changed.
  def stretches
    @stretches ||= begin
      changed = aircraft.fuel_k_factor_on
      parts = changed ? intervals.partition { _1.from_date < changed }.reject(&:empty?) : [ intervals ].reject(&:empty?)
      # The fill the change falls into has some of both.
      parts[0] = parts[0].reject { _1.date > changed } if changed && parts.any?
      parts.reject(&:empty?).flat_map { split(_1) }
    end
  end

  # The one to go by now: nothing until there are fills since the K-factor changed.
  def current
    last = stretches.last
    last if last && (aircraft.fuel_k_factor_on.nil? || last.from >= aircraft.fuel_k_factor_on)
  end

  # Electronics International's formula (CGR-30P Operating Instructions, 6.1):
  # calculated fuel used × current K-factor ÷ actual fuel used.
  def self.new_k_factor(k_factor, burned:, used:)
    (k_factor * burned / used.to_f) if k_factor.to_f.positive? && burned.to_f.positive? && used.to_f.positive?
  end

  private

  # Far from how the fills around it compare.
  def odd?(index)
    around = all_intervals[[ index - NEIGHBORS, 0 ].max..index + NEIGHBORS].map { _1.burned / _1.used }.sort
    one, usual = all_intervals[index], around[around.size / 2]
    (one.burned - usual * one.used).abs > [ ODD_GALLONS, ODD_SHARE * one.used ].max
  end

  def ignored?(check) = aircraft.fuel_checks_ignored.include?(check.key)

  # When fuel was added on a flight, it was before it or after it.
  def fills
    @fills ||= aircraft.consumable_records.fuel.where("quantity_added > 0").includes(:flight_log).map do |r|
      back = r.flight_hours.to_f
      out = r.flight_log&.tach_out&.to_f
      Fill.new(record: r, from: out && out < back ? out : back, to: back)
    end.sort_by { [ _1.to, _1.from, _1.record.id ] }
  end

  def rises
    @rises ||= recordings.each_cons(2).with_index.filter_map do |(a, b), i|
      next if a.fuel_levels.blank? || b.fuel_levels.blank?
      from, to = a.fuel_levels["end"], b.fuel_levels["start"]
      next if to - from < MIN_RISE
      Rise.new(tach: b.tach_start.to_f, from: from, to: to, date: b.flown_on, index: i + 1, digest: b.digest, sure: steady?(a) && steady?(b))
    end
  end

  # Its gauges went down by about what it burned.
  def steady?(recording)
    (recording.fuel_levels["start"] - recording.fuel_levels["end"] - recording.fuel_burned.to_f).abs <= GAUGE_ERROR
  end

  # Pairs the rises with the records, both in order, at the least total cost:
  # gallons that don't agree, distance and days apart. → [[rise or nil, fill or nil], …]
  def pairs
    @pairs ||= begin
      list = recordings.any? ? fills.select { _1.to >= recordings.first.tach_start - 0.1 && _1.from <= recordings.last.tach_start + 0.1 } : []
      cost = Array.new(rises.size + 1) { Array.new(list.size + 1) }
      (0..rises.size).each do |i|
        (0..list.size).each do |j|
          options = []
          options << [ cost[i - 1][j][0] + rises[i - 1].gallons, :rise ] if i.positive?
          options << [ cost[i][j - 1][0] + list[j - 1].gallons * 1.5, :fill ] if j.positive?
          if i.positive? && j.positive? && (apart = mismatch(rises[i - 1], list[j - 1]))
            options << [ cost[i - 1][j - 1][0] + apart, :both ]
          end
          cost[i][j] = options.min_by(&:first) || [ 0.0, nil ]
        end
      end
      i, j, found = rises.size, list.size, []
      while (step = cost[i][j][1])
        found.unshift([ (rises[i - 1] unless step == :fill), (list[j - 1] unless step == :rise) ])
        i -= 1 unless step == :fill
        j -= 1 unless step == :rise
      end
      found
    end
  end

  # Dates only help to choose: both the monitor's and the logged ones can be off.
  def mismatch(rise, fill)
    far = fill.distance(rise.tach)
    return if far > REACH
    gallons = 2 * (rise.gallons - fill.gallons).abs
    # In the same place it's the same fill, however wrong the amount.
    gallons = [ gallons, rise.gallons + 1.5 * fill.gallons - 1 ].min if far <= 0.15
    gallons + 2 * far + ((rise.date - fill.record.date).to_i.abs - 1).clamp(0, 5)
  end

  def all_checks = @all_checks ||= pairs.filter_map { |rise, fill| check(rise, fill) }

  def check(rise, fill)
    return unless rise&.sure
    kind = if fill.nil?
      "missing" if rise.gallons >= MISSING
    elsif (rise.gallons - fill.gallons).abs > [ WRONG, WRONG_SHARE * [ rise.gallons, fill.gallons ].max ].max
      fill.gallons < rise.gallons ? "low" : "high"
    end
    return unless kind
    Check.new(kind: kind, date: fill&.record&.date || rise.date, tach: rise.tach, gallons: rise.gallons.round(1), from: rise.from, to: rise.to,
              record: fill&.record, key: [ kind, rise.digest.first(16), fill&.record&.quantity_added&.to_f ].compact.join(":"))
  end

  # Between fills seen on the gauges; the recordings in between are known exactly.
  def gauge_intervals
    open = checks.map(&:key).to_set
    last, added, spoiled = nil, 0.0, false
    pairs.filter_map do |rise, fill|
      added += fill.gallons if fill
      spoiled ||= (found = check(rise, fill)) && open.include?(found.key)
      next unless rise&.sure
      from, last = last, rise
      total, bad, added, spoiled = added, spoiled, 0.0, false
      next if from.nil? || bad || total.zero?
      build(recordings[from.index...rise.index], from.date, rise.date, from.tach, rise.tach, total, total + from.to - rise.to)
    end
  end

  # Without gauges: tanks are taken to be equally full after each fill. Fuel
  # logged with a flight is taken to be from before it, or from after it,
  # whichever agrees better with the burn.
  def plain_intervals
    %i[from to].map { |at| plain(at) }.min_by { |list| list.sum { (_1.burned - _1.used).abs } / [ list.size, 1 ].max } || []
  end

  def plain(at)
    fills.sort_by(&at).each_cons(2).filter_map do |a, b|
      from, to = a.public_send(at), b.public_send(at)
      covered = recordings.select { (_1.tach_start + _1.tach_end) / 2 > from && (_1.tach_start + _1.tach_end) / 2 <= to }
      build(covered, a.record.date, b.record.date, from, to, b.gallons, b.gallons)
    end
  end

  # Nothing when some of the flying in between wasn't recorded.
  def build(list, from_date, date, from, to, added, used)
    burned = list.sum { _1.fuel_burned.to_f }
    return unless used.positive? && burned.positive? && to > from
    return if (to - from) - list.sum { (_1.tach_end - _1.tach_start).to_f } > [ 0.15, 0.03 * (to - from) ].max
    Interval.new(from_date: from_date, date: date, from_tach: from, tach: to, added: added, used: used, burned: burned)
  end

  # Splits where the error jumped the most, then the parts again.
  def split(list)
    best = (SHIFT_FILLS..list.size - SHIFT_FILLS).filter_map do |i|
      a, b = Stretch.new(intervals: list[0...i]), Stretch.new(intervals: list[i..])
      jump = (a.ratio - b.ratio).abs
      [ jump / Math.hypot(a.margin, b.margin), i ] if jump >= SHIFT
    end.max_by(&:first)
    return [ Stretch.new(intervals: list) ] unless best && best[0] >= SHIFT_SURE
    split(list[0...best[1]]) + split(list[best[1]..])
  end
end
