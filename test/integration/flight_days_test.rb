require "test_helper"

# Flights tab grouped by day: the day's route, totals, and its legs.
class FlightDaysTest < ActionDispatch::IntegrationTest
  setup do
    @owner = create_user("owner@example.com")
    @a = create_aircraft(owner: @owner, tail_number: "N12345")
  end

  def leg(date, from, to, tach_out, tach_in, fuel: nil, oil: nil)
    @a.flight_logs.create!(date: date, departure_location: from, destination_location: to, tach_out: tach_out, tach_in: tach_in,
                           fuel_added: fuel, oil_added: oil, user: @owner)
  end

  test "legs are grouped by day with the route chained and totals added up" do
    day = Date.new(2026, 11, 7)
    leg(day, "KBID", "KOQU", 101.0, 101.6, fuel: 10) # logged first but flown second
    leg(day, "KOQU", "KBID", 100.0, 100.7, oil: 1)
    leg(day, "1B9", "KOQU", 102.0, 102.4, fuel: 5.5) # repositioned in between: a gap
    leg(day - 1, "KOQU", "KOQU", 99.0, 99.5)

    days = FlightDay.group(@a.flight_logs.to_a)
    assert_equal [ day, day - 1 ], days.map(&:date)
    d = days.first
    assert_equal "KOQU → KBID → KOQU · 1B9 → KOQU", d.route
    assert_in_delta 1.7, d.tach_time, 0.001
    assert_in_delta 15.5, d.fuel_added, 0.001
    assert_equal 1, d.oil_added
    assert_nil days.last.fuel_added # nothing recorded: shown as "—"

    sign_in @owner
    get aircraft_flight_logs_path(@a)
    assert_select "details.flight-day", 2
    assert_select "details.flight-day summary", text: /Sat Nov 7, 2026.*3 flights.*KOQU → KBID → KOQU · 1B9 → KOQU/m
    assert_select "details.flight-day:first-of-type table tbody tr", 3
    assert_select "details.flight-day:first-of-type a", text: "Leg 1"
  end

  test "legs with missing airports still show" do
    leg(Date.new(2026, 11, 8), nil, "KOQU", 1, 1.5)
    leg(Date.new(2026, 11, 8), nil, nil, 2, 2.5)
    assert_equal "KOQU", FlightDay.group(@a.flight_logs.to_a).first.route
  end

  test "the log loads a page of days at a time; the next page comes in a lazy frame" do
    35.times { |i| leg(Date.new(2026, 1, 1) + i, "KOQU", "KBID", 100 + i, 100.5 + i) }
    sign_in @owner
    get aircraft_flight_logs_path(@a)
    assert_select "details.flight-day", FlightLogsController::DAYS_PER_PAGE
    assert_select "turbo-frame#flight-days-1[target=_top]"
    assert_select "turbo-frame#flight-days-2[loading=lazy][src=?]", aircraft_flight_logs_path(@a, page: 2)
    assert_select "h2", text: "Flight hours by month" # stats only on the full page

    get aircraft_flight_logs_path(@a, page: 2), headers: { "Turbo-Frame" => "flight-days-2" }
    assert_response :success
    assert_select "turbo-frame#flight-days-2 details.flight-day", 5
    assert_select "turbo-frame#flight-days-3", 0 # last page
    assert_select "h2", text: "Flight hours by month", count: 0
    assert_includes response.body, "Thu Jan 1, 2026"
  end

  def airports!
    { "KOQU" => [ 41.597, -71.412, "OQU" ], "KBID" => [ 41.168, -71.577, "BID" ], "K1B9" => [ 42.0, -71.19, "1B9" ],
      "KLEB" => [ 43.626, -72.304, "LEB" ] }.each do |ident, (lat, lon, local)|
      Airport.create!(ident: ident, airtrail_code: ident, gps_code: ident, local_code: local, name: "#{ident} Airport", kind: "small_airport",
                      latitude: lat, longitude: lon)
    end
  end

  test "distance between the airports, leg by leg and for the day" do
    airports!
    day = Date.new(2026, 11, 7)
    leg(day, "KOQU", "KBID", 100.0, 100.5)
    leg(day, "BID", "OQU", 100.5, 101.0) # logged by FAA code: same airports
    leg(day, "KOQU", "XXXX", 101.0, 101.2) # unknown airport: no distance
    d = FlightDay.group(@a.flight_logs.to_a).first
    assert_in_delta 26.8, d.leg_distance(d.flights.first), 0.5
    assert_nil d.leg_distance(d.flights.last)
    assert_in_delta 53.6, d.distance_nm, 1

    sign_in @owner
    get aircraft_flight_logs_path(@a)
    assert_select "details.flight-day summary .flight-day-xc", text: /54 NM/
    assert_select "details.flight-day table tbody tr:first-child td", text: "27 NM"
    assert_select "details.flight-day table tbody tr:last-child td", text: "27 NM", count: 0
  end

  test "cross-country time per 14 CFR 61.1: only trips with a landing over 50 NM out" do
    airports!
    day = Date.new(2026, 11, 7)
    @a.flight_logs.create!(date: day, departure_location: "KOQU", destination_location: "KOQU", tach_out: 100.0, tach_in: 100.6,
                           hobbs_time: 0.8, user: @owner) # pattern work: not cross-country
    leg(day, "KOQU", "KBID", 100.6, 101.0) # 27 NM out and back: too short to count
    leg(day, "KBID", "KOQU", 101.0, 101.4)
    @a.flight_logs.create!(date: day, departure_location: "KOQU", destination_location: "KLEB", tach_out: 101.4, tach_in: 102.6,
                           hobbs_time: 1.4, user: @owner) # 128 NM; Hobbs is counted where recorded
    leg(day, "KLEB", "KOQU", 102.6, 103.9) # the way home counts with the trip
    d = FlightDay.group(@a.flight_logs.to_a).first
    assert_in_delta 2.7, d.cross_country_time, 0.001

    sign_in @owner
    get aircraft_flight_logs_path(@a)
    assert_select "details.flight-day summary .flight-day-xc", text: /XC 2\.7/
  end

  test "stops along the way: the whole trip counts once one landing is over 50 NM out" do
    airports!
    day = Date.new(2026, 11, 8)
    leg(day, "KOQU", "1B9", 100.0, 100.3)
    leg(day, "K1B9", "KLEB", 100.3, 101.3) # the same airport, logged by another code
    leg(day, "KLEB", "KOQU", 101.3, 102.5)
    assert_in_delta 2.5, FlightDay.group(@a.flight_logs.to_a).first.cross_country_time, 0.001
  end

  test "short trips, local flights and legs missing an airport aren't cross-country" do
    airports!
    day = Date.new(2026, 11, 9)
    leg(day, "KOQU", "KBID", 99.0, 99.5)
    leg(day, "KBID", "KOQU", 99.5, 100.0)
    leg(day, "KOQU", "KOQU", 100.0, 100.5)
    leg(day, "OQU", "KOQU", 100.5, 101.0) # same airport by another code
    leg(day, nil, "KLEB", 101.0, 101.5)
    leg(day, "KOQU", "XXXX", 101.5, 102.0) # unknown airport: can't tell how far
    assert_nil FlightDay.group(@a.flight_logs.to_a).first.cross_country_time

    sign_in @owner
    get aircraft_flight_logs_path(@a)
    assert_select "details.flight-day summary .flight-day-xc", text: /54 NM/
    assert_select "details.flight-day summary .flight-day-xc", text: /XC/, count: 0
  end
end
