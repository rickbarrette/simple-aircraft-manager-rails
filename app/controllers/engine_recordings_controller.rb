# The aircraft's engine monitor recordings (see EngineRecording).
class EngineRecordingsController < ApplicationController
  include AircraftScoped
  requires_permission :import_flights, only: %i[update destroy]
  before_action :set_recording, except: :index

  PER_PAGE = 100
  FILTERS = %w[all unmatched ground_runs].freeze
  NEARBY_DAYS = 10

  def index
    @filter = FILTERS.include?(params[:show]) ? params[:show] : "all"
    @page = [ params[:page].to_i, 1 ].max
    all = @aircraft.engine_recordings
    scopes = { "all" => all, "unmatched" => all.flying.unlinked, "ground_runs" => all.where(kind: "ground_run") }
    @counts = scopes.transform_values(&:count)
    list = scopes[@filter].order(Arel.sql("engine_recordings.tach_start IS NULL, engine_recordings.tach_start DESC, engine_recordings.recorded_at DESC"))
                          .includes(:flight_logs).offset((@page - 1) * PER_PAGE).limit(PER_PAGE + 1).to_a
    @more = list.size > PER_PAGE
    @recordings = list.first(PER_PAGE)
  end

  def show
    @recording = @engine_recording.parsed
  rescue EngineDataParser::Error, ActiveStorage::FileNotFoundError => e
    @error = t("flash.flight_logs.engine_data_unreadable", message: e.message)
  ensure
    @nearby = (@engine_recording.flight_logs.to_a + nearby_flights).uniq.sort_by { [ _1.date, _1.tach_in || 0 ] } if can?(:import_flights)
  end

  # JSON for the interactive chart viewer: the whole recording, or one flight's part.
  def series
    return unless stale?(etag: [ @engine_recording.cache_key_with_version, params[:flight], EngineDataParser::CACHE_VERSION ], public: false)
    recording = @engine_recording.parsed
    flight = @engine_recording.flight_logs.find_by(id: params[:flight]) if params[:flight]
    recording = @engine_recording.leg(flight, recording) if flight
    render json: recording.detail.merge(groups: helpers.engine_chart_groups(recording))
  rescue EngineDataParser::Error, ActiveStorage::FileNotFoundError => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  # Which flights it belongs to, by hand. Matching leaves it alone after that.
  def update
    ids = @aircraft.flight_logs.where(id: Array(params[:flight_ids]).compact_blank).ids
    before = @engine_recording.flight_log_ids
    EngineRecording.transaction do
      @engine_recording.update!(links_fixed: true)
      @engine_recording.flight_log_ids = ids
    end
    AirTrailPushJob.push_later(before | ids) # a leg's track depends on the others
    redirect_to aircraft_engine_recording_path(@aircraft, @engine_recording), notice: t("flash.engine_recordings.flights_saved")
  end

  def destroy
    @engine_recording.destroy!
    log_event("flight", t("flash.engine_recordings.deleted_event"), notes: @engine_recording.filename)
    redirect_to aircraft_engine_recordings_path(@aircraft), notice: t("flash.engine_recordings.deleted")
  end

  private

  def set_recording
    @engine_recording = @aircraft.engine_recordings.find(params[:id])
  end

  def nearby_flights
    day = @engine_recording.flown_on
    list = @aircraft.flight_logs.where(date: (day - NEARBY_DAYS)..(day + NEARBY_DAYS))
    if (tach = @engine_recording.tach_start)
      list = list.or(@aircraft.flight_logs.where(tach_in: (tach - 3)..(@engine_recording.tach_end || tach) + 3))
    end
    list.limit(60).to_a
  end
end
