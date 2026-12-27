require "test_helper"

class EngineRecordingsFlowTest < ActionDispatch::IntegrationTest
  include EngineFiles

  setup do
    @owner = create_user
    @pilot = create_user
    @aircraft = create_aircraft(owner: @owner, pilot: @pilot, tail_number: "N12345", tach_time: 103)
    sign_in @owner
  end

  def start_upload
    post aircraft_engine_imports_path(@aircraft), as: :json
    response.parsed_body.values_at("files_url", "review_url")
  end

  def add(url, content, name = "Flt0001_20260301F.csv")
    post url, params: { file: engine_upload(content, name) }, headers: { "Accept" => "application/json" }
    response.parsed_body
  end

  test "upload a folder, review the matches, save" do
    a = log_flight(@aircraft, "2026-03-05", 100.0, 100.5, departure_location: "KAAA", destination_location: "KBBB")
    b = log_flight(@aircraft, "2026-03-05", 100.5, 101.0)
    late = log_flight(@aircraft, "2026-03-20", 101.0, 101.6)
    2.times do |i| # uploaded before
      log_flight(@aircraft, "2026-03-0#{i + 2}", 98 + i, 99 + i)
      store_recording(@aircraft, from: 98.0 + i, to: 99.0 + i, at: "2026/02/2#{i + 6} 09:00:00", name: "Old#{i}.csv")
    end
    one = engine_file(from: 100.0, to: 101.0, legs: [ 100.5 ], number: 1)
    files, review = start_upload
    assert_equal "added", add(files, ActiveSupport::Gzip.compress(one), "Flt0001.csv.gz")["status"]
    assert_equal "duplicate", add(files, one)["status"], "the same recording, not compressed"
    assert_equal "added", add(files, engine_file(from: 101.0, to: 101.6, number: 2, at: "2026/03/01 15:00:00"), "Flt0002.csv")["status"]
    assert_equal "added", add(files, engine_file(from: 102.0, to: 102.5, number: 3, at: "2026/03/03 09:00:00"), "Flt0003.csv")["status"]
    assert_equal "added", add(files, engine_file(from: 101.6, to: 101.62, speed: 0, number: 4), "Flt0004.csv")["status"]
    assert_equal "added", add(files, engine_file(from: 1.0, to: 2.0, tail: "N99999", unit: "555"), "Demo.csv")["status"]
    assert_equal "not_run", add(files, engine_file(from: 102.5, to: 102.51, rpm: 0, speed: 0), "Flt0005P.csv")["status"]
    result = add(files, "a,b\n1,2\n", "other.csv")
    assert_response :unprocessable_entity
    assert_includes result["message"], "other.csv: Not a recognized"

    # Nothing shows before it's confirmed.
    get aircraft_engine_recordings_path(@aircraft)
    refute_includes response.body, "Flt0001"
    assert_empty a.reload.engine_recordings

    get review
    assert_response :success
    assert_includes response.body, "clock is 4 days slow"
    assert_includes response.body, "Demo.csv"
    checked = @aircraft.all_engine_recordings.find_by(filename: "Flt0002.csv")
    assert_select "input[name='link[]'][value='#{checked.id}'][checked]"

    patch review, params: { offered: [ checked.id ], link: [ checked.id ] }
    assert_redirected_to aircraft_flight_logs_path(@aircraft)
    assert_equal "Added 4 recordings, covering 3 flights.", flash[:notice]
    follow_redirect!
    assert_includes response.body, "1 engine recording has no flight logged"
    assert_equal %w[Flt0001.csv Flt0002.csv Flt0003.csv Flt0004.csv Old0.csv Old1.csv], @aircraft.engine_recordings.pluck(:filename).sort
    assert_equal [ a, b ], @aircraft.engine_recordings.find_by(filename: "Flt0001.csv").flight_logs.sort_by(&:id)
    assert_equal [ late ], checked.reload.flight_logs.to_a
    assert_equal Date.new(2026, 3, 5), checked.flown_on

    get aircraft_engine_recordings_path(@aircraft, show: "unmatched")
    assert_includes response.body, "Flt0003.csv"
    refute_includes response.body, "Flt0002.csv"

    # The same folder again adds nothing, and the declined file isn't offered again.
    get new_aircraft_engine_import_path(@aircraft)
    known = JSON.parse(css_select("form[data-engine-upload-known-value]").first["data-engine-upload-known-value"])
    assert_includes known, Digest::SHA256.hexdigest(engine_file(from: 1.0, to: 2.0, tail: "N99999", unit: "555"))
    assert_equal 5 + 2, known.size
    files, = start_upload
    assert_equal "duplicate", add(files, one)["status"]
  end

  test "unticked matches are kept without the flight; another aircraft's can be kept" do
    log_flight(@aircraft, "2026-03-20", 100.0, 101.0)
    files, review = start_upload
    2.times { |i| log_flight(@aircraft, "2026-03-0#{i + 2}", 101 + i, 102 + i) }
    add(files, engine_file(from: 100.0, to: 101.0), "a.csv")
    2.times { |i| add(files, engine_file(from: 101.0 + i, to: 102.0 + i, number: i + 2, at: "2026/03/0#{i + 2} 09:00:00"), "b#{i}.csv") }
    add(files, engine_file(from: 1.0, to: 2.0, tail: "N99999", unit: "555"), "Demo.csv")
    rec = @aircraft.all_engine_recordings.index_by(&:filename)
    patch review, params: { offered: [ rec["a.csv"].id ], foreign: [ rec["Demo.csv"].id ] }
    assert_empty rec["a.csv"].reload.flight_logs
    assert_equal 1, rec["b0.csv"].reload.flight_logs.size
    assert rec["Demo.csv"].reload.confirmed_at
  end

  test "each leg of a recording shows its own part, and the map its own track" do
    a = log_flight(@aircraft, "2026-03-01", 100.0, 100.5)
    b = log_flight(@aircraft, "2026-03-01", 100.5, 101.0)
    r = store_recording(@aircraft, from: 100.0, to: 101.0, legs: [ 100.52 ])
    EngineMatcher.apply!(@aircraft)

    get aircraft_flight_log_path(@aircraft, a)
    assert_select "turbo-frame#engine_recording_#{r.id}[src]"
    assert_select "[data-controller=flight-map]"
    assert_select "[data-flight-map-charts-value='']" # set by CHARTS_URL
    get aircraft_engine_recording_path(@aircraft, r, flight: a.id), headers: { "Turbo-Frame" => "engine_recording_#{r.id}" }
    assert_response :success
    assert_includes response.body, "covers 2 flights"
    assert_includes response.body, "100.00 → 100.52"

    first, second = [ a, b ].map do |f|
      get series_aircraft_engine_recording_path(@aircraft, r, flight: f.id, format: :json)
      response.parsed_body
    end
    assert_operator (first["times"].size - second["times"].size).abs, :<, 60
    assert_operator first["started_at"], :<, second["started_at"]

    tracks = [ a, b ].map { |f| get(map_aircraft_flight_log_path(@aircraft, f, format: :json)) && response.parsed_body["tracks"] }
    assert_equal [ 1, 1 ], tracks.map(&:size)
    assert_operator tracks[0][0]["points"].last[0], :<=, tracks[1][0]["points"].first[0] + 0.01
    assert_equal 3000, tracks[0][0]["points"].first[2]
  end

  test "a track log is used before the monitor's positions" do
    f = log_flight(@aircraft, "2026-03-01", 100, 101, track_log: fixture_file_upload("tracks/#{Dir[file_fixture("tracks").join("*.gpx")].map { File.basename(_1) }.first}", "application/gpx+xml"))
    store_recording(@aircraft, from: 100.0, to: 101.0)
    EngineMatcher.apply!(@aircraft)
    get map_aircraft_flight_log_path(@aircraft, f, format: :json)
    assert_equal [ "track_log" ], response.parsed_body["tracks"].map { _1["source"] }
  end

  test "the aircraft's map: recorded tracks, and straight lines for the rest" do
    [ [ "KAAA", 41.5, -71.5 ], [ "KBBB", 42.0, -72.0 ] ].each { |c, lat, lon| Airport.create!(ident: c, name: c, custom: true, latitude: lat, longitude: lon) }
    recorded = log_flight(@aircraft, "2026-03-01", 100, 101)
    straight = log_flight(@aircraft, "2026-03-02", 101, 102, departure_location: "KAAA", destination_location: "KBBB")
    log_flight(@aircraft, "2026-03-03", 102, 103, departure_location: "KAAA", destination_location: "KAAA")
    store_recording(@aircraft, from: 100.0, to: 101.0)
    EngineMatcher.apply!(@aircraft)
    sign_in @pilot
    get aircraft_flight_map_path(@aircraft)
    assert_select "[data-flight-map-url-value='#{aircraft_flight_map_path(@aircraft, format: :json)}']"
    get aircraft_flight_map_path(@aircraft, format: :json)
    data = response.parsed_body
    assert_equal [ straight.id, recorded.id ], data["flights"].map { _1["id"] }
    assert_equal [ [ [ 41.5, -71.5 ], [ 42.0, -72.0 ] ] ], data["flights"].first["paths"]
    assert_equal true, data["flights"].first["straight"]
  end

  test "flights can be chosen by hand, and a recording deleted" do
    a = log_flight(@aircraft, "2026-03-01", 100, 101)
    b = log_flight(@aircraft, "2026-03-01", 101, 102)
    r = store_recording(@aircraft, from: 100.0, to: 101.0)
    EngineMatcher.apply!(@aircraft)
    get aircraft_engine_recording_path(@aircraft, r)
    assert_select "input[name='flight_ids[]'][value='#{a.id}'][checked]"
    assert_select "input[name='flight_ids[]'][value='#{b.id}']:not([checked])"
    patch aircraft_engine_recording_path(@aircraft, r), params: { flight_ids: [ "", b.id ] }
    EngineMatcher.apply!(@aircraft)
    assert_equal [ b ], r.reload.flight_logs.to_a
    delete aircraft_engine_recording_path(@aircraft, r)
    assert_empty @aircraft.engine_recordings
  end

  test "a file attached to a flight joins the recordings, and leaves with it" do
    f = log_flight(@aircraft, "2026-03-01", 100, 101)
    perform_enqueued_jobs { patch engine_data_aircraft_flight_log_path(@aircraft, f), params: { flight_log: { engine_data: engine_upload(engine_file(from: 100.0, to: 101.0), "x.csv") } } }
    assert_equal [ [ "x.csv", [ f.id ] ] ], @aircraft.engine_recordings.map { [ _1.filename, _1.flight_log_ids ] }
    get aircraft_flight_log_path(@aircraft, f)
    assert_select "#engine-data", 1
    assert_select "turbo-frame[id^=engine_recording]", 0
    perform_enqueued_jobs { delete engine_data_aircraft_flight_log_path(@aircraft, f) }
    assert_empty @aircraft.engine_recordings.reload
  end

  test "pilots look but don't upload or change; others see nothing" do
    r = store_recording(@aircraft, from: 100.0, to: 101.0)
    sign_in @pilot
    [ aircraft_engine_recordings_path(@aircraft), aircraft_engine_recording_path(@aircraft, r), aircraft_engine_trends_path(@aircraft), aircraft_flight_map_path(@aircraft) ].each do |path|
      get path
      assert_response :success, path
    end
    post aircraft_engine_imports_path(@aircraft), as: :json
    assert_response :forbidden
    delete aircraft_engine_recording_path(@aircraft, r)
    patch aircraft_engine_trends_path(@aircraft), params: { aircraft: { engine_baseline_on: "2026-01-01" } }
    assert EngineRecording.exists?(r.id)
    assert_nil @aircraft.reload.engine_baseline_on
    sign_in create_user
    get series_aircraft_engine_recording_path(@aircraft, r, format: :json)
    assert_response :not_found
  end

  test "an upload left unreviewed is removed after a week; the baseline can be set" do
    files, = start_upload
    add(files, engine_file(from: 100.0, to: 101.0))
    EngineImport.purge_old
    assert_equal 1, @aircraft.all_engine_recordings.count
    travel(8.days) { EngineImport.purge_old }
    assert_equal 0, @aircraft.all_engine_recordings.count
    patch aircraft_engine_trends_path(@aircraft), params: { aircraft: { engine_baseline_on: "2026-01-01", engine_baseline_note: "Probes moved" } }
    follow_redirect!
    assert_select "input[value='2026-01-01']"
  end

  test "an archive carries the recordings" do
    f = log_flight(@aircraft, "2026-03-05", 100, 101)
    store_recording(@aircraft, from: 100.0, to: 101.0)
    EngineMatcher.apply!(@aircraft)
    @aircraft.update!(engine_baseline_on: "2026-01-01")
    path = File.join(Dir.mktmpdir, "a.sam.zip")
    AircraftArchive::Exporter.new(@aircraft).write_to(path)
    result = AircraftArchive::Importer.new(path, owner: @owner, tail_number: "N54321").run
    assert_empty result[:warnings]
    copy = result[:aircraft].engine_recordings.first
    assert_equal [ "Flt0001.csv", 4, [ f.date ] ], [ copy.filename, copy.clock_shift_days, copy.flight_logs.map(&:date) ]
    assert_equal 2.0, (copy.tach_start + copy.tach_end - 199).to_f
    assert_equal Date.new(2026, 1, 1), result[:aircraft].engine_baseline_on
  end
end
