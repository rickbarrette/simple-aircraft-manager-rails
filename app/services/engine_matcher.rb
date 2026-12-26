# Pairs engine monitor recordings with the flights they recorded, by tach:
# the monitor's tach and the flight log's readings are the same meter, while
# the monitor's clock may be days off.
#
# The clock error is then worked out from the matches: around each recording,
# the most common difference between the flight's date and the monitor's. Going
# by neighbors keeps older recordings right after the clock is set.
class EngineMatcher
  # off_days: how far the flight's date is from the corrected one.
  Result = Struct.new(:recording, :flights, :shift_days, :off_days, keyword_init: true) do
    def date_disagrees? = off_days.to_i.abs > DATE_SLACK
    def flown_on = (recording.recorded_at + shift_days.days).in_time_zone.to_date
  end

  MIN_SHARE = 0.5   # overlap, as a share of the shorter of recording and flight
  SURE_HOURS = 0.3  # or this much, whatever the share
  ROUNDING = 0.05   # logged readings are to a tenth
  DATE_SLACK = 1
  NEIGHBORS = 7

  # Matches the aircraft's kept recordings again and saves the result (after
  # an import, or when a flight is logged or corrected).
  def self.apply!(aircraft)
    recordings = aircraft.engine_recordings.includes(:flight_logs).to_a
    changed = Set.new
    EngineRecording.transaction do
      new(aircraft, recordings).results.each do |result|
        r = result.recording
        wanted, linked = result.flights.map(&:id), r.flight_logs.map(&:id)
        if r.clock_shift_days != result.shift_days
          r.update_columns(clock_shift_days: result.shift_days, updated_at: Time.current)
          changed.merge(linked)
        end
        next if r.links_fixed?
        changed.merge((wanted | linked) - (wanted & linked))
        r.engine_recording_flights.where(flight_log_id: linked - wanted).delete_all if (linked - wanted).any?
        (wanted - linked).each { |id| r.engine_recording_flights.create!(flight_log_id: id) }
      end
    end
    AirTrailPushJob.push_later(changed.to_a)
  end

  def initialize(aircraft, recordings)
    @recordings = recordings.sort_by { [ _1.tach_start || 0, _1.recorded_at ] }
    @flights = aircraft.flight_logs.filter_map do |f|
      to = f.tach_in || (f.tach_out && f.tach_out + f.tach_time) or next
      from = f.tach_out || to - f.tach_time
      [ f, from.to_f, to.to_f ] if to > from
    end
  end

  def results
    @results ||= begin
      links = link
      shifts = clock_shifts(links)
      @recordings.map do |r|
        shift = shifts[r]
        flights = links[r]
        result = Result.new(recording: r, flights: flights, shift_days: shift)
        # The day by the monitor's zone or by ours, whichever is nearer (late evenings).
        days = [ r.monitor_date + shift, result.flown_on ]
        result.off_days = flights.flat_map { |f| days.map { (f.date - _1).to_i } }.min_by(&:abs)
        result
      end
    end
  end

  # The clock error of the latest recordings, in days (positive: it runs slow).
  def current_shift = results.last&.shift_days.to_i

  private

  def link
    flying, ground = @recordings.partition(&:flight?)
    links = flying.to_h { [ _1, matched(_1, @flights) ] }
    # A ground run belongs to a flight only when nothing that flew does (some
    # log run-ups as flights); otherwise it's a run of its own.
    flown = links.values.flatten.to_set
    rest = @flights.reject { flown.include?(_1.first) }
    ground.each { links[_1] = matched(_1, rest) }
    links
  end

  def matched(recording, flights)
    return recording.flight_logs.to_a if recording.links_fixed?
    from, to = recording.tach_start&.to_f, recording.tach_end&.to_f
    return [] unless from && to
    flights.filter_map do |flight, out, back|
      overlap = [ to, back ].min - [ from, out ].max
      shorter, longer = [ to - from, back - out ].minmax
      # Only the ends of a long and a short one meet: some of that is rounding
      # (next to a 0.1 h flight it can be all of it).
      sure = overlap < shorter - 0.001 && overlap < MIN_SHARE * longer ? overlap - ROUNDING : overlap
      flight if overlap.positive? && (overlap >= SURE_HOURS || sure >= MIN_SHARE * shorter)
    end.sort_by { [ _1.tach_in || 0, _1.id ] }
  end

  def clock_shifts(links)
    @recordings.group_by(&:unit_id).values.each_with_object({}) do |unit, shifts|
      known = unit.each_with_index.filter_map do |r, i|
        [ i, (links[r].first.date - r.monitor_date).to_i ] if r.flight? && links[r].any?
      end
      unit.each_with_index do |r, i|
        near = known.select { _1[0] < i }.last(NEIGHBORS) + known.select { _1[0] == i } + known.select { _1[0] > i }.first(NEIGHBORS)
        shifts[r] = usual_shift(near, i, r)
      end
    end
  end

  # The most common shift nearby (the closest recording's on a tie). Never one
  # that puts the recording after the day it was uploaded: the clock has been
  # set since.
  def usual_shift(near, index, recording)
    return 0 if near.empty?
    counts = near.map(&:last).tally
    shift = near.max_by { |i, days| [ counts[days], -(i - index).abs ] }.last
    uploaded = (recording.created_at || Time.current).in_time_zone.to_date
    recording.monitor_date + shift > uploaded && shift.positive? ? 0 : shift
  end
end
