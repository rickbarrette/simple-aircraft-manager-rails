# One day of flying on the Flights tab: its legs in the order flown, the
# route as one chain (KOQU → KBID → KOQU), the day's totals, the distance
# flown between airports and the cross-country time (14 CFR 61.1).
class FlightDay
  # 61.1 cross-country time for most certificates and ratings needs a landing
  # more than 50 NM straight-line from the original point of departure.
  XC_MIN_NM = 50

  attr_reader :date, :flights

  # `airports`: the logged codes looked up ({ "KOQU" => Airport }); looked up
  # here (in one query for all the days) when not given.
  def self.group(flight_logs, airports: nil)
    airports ||= Airport.lookup_all(flight_logs.flat_map { [ _1.departure_location, _1.destination_location ] })
    flight_logs.group_by(&:date).map { |date, flights| new(date, flights, airports: airports) }.sort_by(&:date).reverse
  end

  def initialize(date, flights, airports: {})
    @date = date
    @airports = airports
    # Order flown: by tach out where known, then by when they were logged.
    @flights = flights.sort_by { [ _1.tach_out || 0, _1.created_at || Time.at(0) ] }
  end

  # The day's airports chained leg to leg; a gap (a leg that doesn't start
  # where the last one ended, or a missing code) starts a new chain: "A → B · C → D".
  def route
    chains = []
    current = []
    flights.each do |f|
      from = f.departure_location.presence
      to = f.destination_location.presence
      if from && current.any? && from != current.last
        chains << current
        current = []
      end
      current << from if from && current.empty?
      current << to if to
    end
    chains << current if current.any?
    chains.map { _1.join(" → ") }.join(" · ")
  end

  # Straight-line distance of a leg between its airports, in NM; nil when an
  # airport is missing or unknown.
  def leg_distance(flight) = airport(flight.departure_location)&.distance_nm(airport(flight.destination_location))

  # The day's legs added up; nil when no leg's distance is known.
  def distance_nm
    values = flights.filter_map { leg_distance(_1) }
    values.sum if values.any?
  end

  # Cross-country time (61.1) as most certificates and ratings count it:
  # flight time of the trips with a landing more than 50 NM straight-line
  # from where they departed (every leg of the trip, the way home too).
  # nil when there's none.
  def cross_country_time
    legs = trips.select { cross_country?(_1) }.flatten
    values = legs.filter_map { flight_time(_1) }
    values.sum if values.any?
  end

  def tach_time = sum(:tach_time)
  def hobbs_time = sum(:hobbs_time)
  def fuel_added = sum(:fuel_added)
  def oil_added = sum(:oil_added)
  def pilots = flights.filter_map { _1.user&.display_name }.uniq
  def track_log? = flights.any? { _1.track_log.attached? }
  def engine_data? = flights.any? { _1.engine_data.attached? }

  private

  def airport(code) = code.present? ? @airports[code.to_s.upcase] : nil

  # The same place, whichever code it was logged under (1B9 / K1B9).
  def place(code) = airport(code)&.id || code

  # What the pilot logs: Hobbs where recorded, otherwise tach.
  def flight_time(flight) = flight.hobbs_time || flight.tach_time

  # The day's legs split into trips: a trip ends when it lands back where it
  # started (KOQU → KBID → KOQU), or where the next leg doesn't start where
  # the last one ended. Legs missing an airport can't be judged and are left out.
  def trips
    flights.each_with_object([]) do |f, list|
      next if f.departure_location.blank? || f.destination_location.blank?
      last = list.last
      if last.nil? || place(f.departure_location) != place(last.last.destination_location) ||
         place(last.last.destination_location) == place(last.first.departure_location)
        list << [ f ]
      else
        last << f
      end
    end
  end

  def cross_country?(trip)
    from = airport(trip.first.departure_location)
    trip.any? { (from&.distance_nm(airport(_1.destination_location)) || 0) > XC_MIN_NM }
  end

  # nil when no leg recorded it, so "—" can be shown instead of 0.
  def sum(attr)
    values = flights.filter_map(&attr)
    values.sum if values.any?
  end
end
