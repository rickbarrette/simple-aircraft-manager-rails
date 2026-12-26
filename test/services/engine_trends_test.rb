require "test_helper"

class EngineTrendsTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @owner = create_user
    @aircraft = create_aircraft(owner: @owner)
  end

  # Flights with cruise readings; the block gives each flight's.
  def fly(count, engine_hours: 100, from: 0)
    count.times do |i|
      n = from + i
      cruise = { "cht1" => 300 + n % 3, "cht2" => 310 - n % 2, "cht3" => 305, "oil_p" => 45 + n % 2, "volts" => 14.0 }.merge(yield(i) || {})
      @aircraft.all_engine_recordings.create!(filename: "f#{n}", digest: SecureRandom.hex, kind: "flight", recorded_at: Time.utc(2026, 1, 1) + n.days, tach_start: n, tach_end: n + 1,
                                              engine_hours: engine_hours + n, cruise: cruise, confirmed_at: Time.current)
    end
  end

  def trends = EngineTrends.new(@aircraft.reload)

  test "steady readings and one odd flight raise nothing" do
    fly(30) { |i| { "cht2" => 380 } if i == 27 }
    assert trends.enough?
    assert_empty trends.alerts
  end

  test "weather that warms every cylinder raises nothing; one cylinder does" do
    fly(25) { nil }
    fly(5, from: 25) { { "cht1" => 340, "cht2" => 350, "cht3" => 345 } }
    assert_empty trends.alerts
    @aircraft.engine_recordings.order(:tach_start).last(5).each { |r| r.update!(cruise: r.cruise.merge("cht2" => 390)) }
    assert_equal [ "cht2:high" ], trends.alerts.map(&:key)
    assert_equal Date.new(2026, 1, 26), trends.alerts.first.since
    assert_match(/Cylinder 2 CHT is 4\d °F hotter/, trends.alerts.first.title)
  end

  test "oil pressure is reported when it falls, not when it rises" do
    fly(25) { nil }
    fly(5, from: 25) { { "oil_p" => 34 } }
    assert_equal [ "oil_p:low" ], trends.alerts.map(&:key)
    @aircraft.engine_recordings.order(:tach_start).last(5).each { |r| r.update!(cruise: r.cruise.merge("oil_p" => 60)) }
    assert_empty trends.alerts
  end

  test "a new engine or a set date starts the baseline over" do
    fly(25) { nil }
    fly(8, from: 25, engine_hours: -25) { { "oil_p" => 30 } }
    assert_equal 8, trends.current.size
    refute trends.enough?
    @aircraft.engine_recordings.update_all(engine_hours: nil) # without them it looks like a change
    @aircraft.engine_recordings.order(:tach_start).last(3).each(&:destroy)
    assert_equal [ "oil_p:low" ], trends.alerts.map(&:key)
    @aircraft.update!(engine_baseline_on: Date.new(2026, 1, 26))
    assert_operator trends.current.size, :<=, 8
    assert_empty trends.alerts
  end

  test "people who get reminders are told once" do
    PushSubscription.create!(user: @owner, endpoint: "https://fcm.googleapis.com/fcm/send/1", p256dh: "x", auth: "y")
    fly(25) { nil }
    fly(5, from: 25) { { "oil_p" => 34 } }
    assert_enqueued_jobs(1, only: PushNotificationJob) { EngineTrendJob.perform_now(@aircraft.id) }
    assert_equal [ "oil_p:low" ], @aircraft.reload.engine_trend_keys
    assert_no_enqueued_jobs(only: PushNotificationJob) { EngineTrendJob.perform_now(@aircraft.id) }
    @aircraft.engine_recordings.order(:tach_start).last(5).each { |r| r.update!(cruise: r.cruise.merge("oil_p" => 45)) }
    EngineTrendJob.perform_now(@aircraft.id)
    assert_empty @aircraft.reload.engine_trend_keys
  end
end
