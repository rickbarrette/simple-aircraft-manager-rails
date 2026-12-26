# Compares an engine's latest flights with the ones before them, on their
# cruise readings, and points out what has changed.
#
# Each of the last RECENT flights is held against the BASE flights before
# them. A change is reported when it's larger than what a pilot would call
# noticeable (floor) and than the engine's own scatter, on nearly every recent
# flight. Cylinder temperatures are compared with the other cylinders on the
# same flight, so weather, altitude and power don't matter.
#
# Maintenance changes readings too (a new engine, moved probes): the baseline
# starts over when the monitor's engine hours go back, or on the date set by
# hand (Aircraft#engine_baseline_on).
class EngineTrends
  RECENT = 5
  BASE = 30
  MIN_BASE = 15
  SCATTER = 3        # times the baseline's scatter
  MOVED_SHARE = 0.7  # of the largest change among the cylinders
  AGREE = 4          # of the recent flights

  # floor: the least change worth reporting; worse: which way matters.
  CHECKS = {
    "cht" => { floor: 15, worse: nil, unit: "°F", per_cylinder: true },
    "egt" => { floor: 40, worse: nil, unit: "°F", per_cylinder: true },
    "oil_p" => { floor: 5, worse: :low, unit: "psi" },
    "oil_t" => { floor: 20, worse: :high, unit: "°F" },
    "volts" => { floor: 0.4, worse: nil, unit: "V" }
  }.freeze

  Alert = Struct.new(:metric, :cylinder, :change, :since, keyword_init: true) do
    def key = "#{metric}#{cylinder}:#{direction}"
    def direction = change.positive? ? "high" : "low"
    def unit = CHECKS[metric][:unit]
    def title
      amount = "#{metric == "volts" ? change.abs.round(1) : change.abs.round} #{unit}"
      I18n.t("engine_trends.alerts.#{metric}.#{direction}", cylinder: cylinder, amount: amount)
    end
    def advice = I18n.t("engine_trends.alerts.#{metric}.advice")
  end

  attr_reader :aircraft

  def initialize(aircraft)
    @aircraft = aircraft
  end

  # Flights with cruise readings, oldest first.
  def recordings
    @recordings ||= aircraft.engine_recordings.flying.chronological.select { _1.cruise.present? }
  end

  # Since the baseline last started over.
  def current
    @current ||= begin
      from = engine_reset_index
      list = recordings[from..] || []
      aircraft.engine_baseline_on ? list.select { _1.flown_on >= aircraft.engine_baseline_on } : list
    end
  end

  def needed = MIN_BASE + RECENT
  def enough? = current.size >= needed
  def cylinders(metric) = recordings.flat_map { _1.cruise.keys.grep(/\A#{metric}\d+\z/) }.uniq.sort_by { _1[/\d+/].to_i }

  # How a cylinder reads against the average of the others.
  def self.versus_others(cruise, key)
    others = cruise.select { |k, v| k != key && v && k.match?(/\A#{key[/\D+/]}\d+\z/) }.values
    cruise[key] - others.sum / others.size.to_f if cruise[key] && others.any?
  end

  def alerts
    return [] unless enough?
    @alerts ||= CHECKS.flat_map do |metric, check|
      if check[:per_cylinder]
        found = cylinders(metric).filter_map { |key| check(metric, check, key[/\d+/].to_i) { |c| self.class.versus_others(c, key) } }
        # One cylinder running hot makes the others look cool: keep the one(s) that moved.
        most = found.map { _1.change.abs }.max
        found.select { _1.change.abs > most * MOVED_SHARE }
      else
        [ check(metric, check, nil) { |c| c[metric] } ]
      end
    end.compact
  end

  private

  def check(metric, rule, cylinder)
    recent = current.last(RECENT)
    base = current[0...-RECENT].last(BASE).filter_map { yield _1.cruise }
    now = recent.filter_map { yield _1.cruise }
    return if base.size < MIN_BASE || now.size < RECENT
    normal = median(base)
    change = median(now) - normal
    limit = [ rule[:floor], SCATTER * 1.4826 * median(base.map { (_1 - normal).abs }) ].max
    sign = change.positive? ? 1 : -1
    return if change.abs < limit || (rule[:worse] == :low && sign.positive?) || (rule[:worse] == :high && sign.negative?)
    return if now.count { (_1 - normal) * sign > limit * 0.6 } < AGREE
    # It began with the first flight of the unbroken run that reads this way.
    began = current.reverse.take_while { |r| (v = yield r.cruise).nil? || (v - normal) * sign > limit * 0.6 }.last || recent.first
    Alert.new(metric: metric, cylinder: cylinder, change: change, since: began.flown_on)
  end

  def median(values)
    sorted = values.sort
    (sorted[(sorted.size - 1) / 2] + sorted[sorted.size / 2]) / 2.0
  end

  # First recording after the monitor's engine hours last went back (a new or
  # overhauled engine). One odd reading isn't enough.
  def engine_reset_index
    hours = recordings.map { _1.engine_hours&.to_f }
    (1...hours.size).reverse_each.find do |i|
      before = hours[i - 1]
      before && hours[i] && hours[i] < before - 5 && (hours[i + 1].nil? || hours[i + 1] < before - 5)
    end || 0
  end
end
