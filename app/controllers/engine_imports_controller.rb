# Bulk upload of engine monitor recordings: the browser sends the files one at
# a time (engine_upload_controller.js), then the matches are reviewed and
# confirmed. Nothing shows on the flights until then.
class EngineImportsController < ApplicationController
  include AircraftScoped
  requires_permission :import_flights
  before_action :set_import, only: %i[show add update destroy]

  def new
    @open = @aircraft.engine_imports.open.order(:created_at).last
    @known = @aircraft.all_engine_recordings.pluck(:digest) | @aircraft.engine_imports.pluck(:declined).flatten
  end

  # An empty upload to add files to, or (without JavaScript) with its files.
  def create
    files = Array(params[:files]).select { _1.respond_to?(:read) }
    if request.format.html? && files.empty?
      return redirect_to(new_aircraft_engine_import_path(@aircraft), alert: t("flash.engine_imports.choose_files"))
    end
    import = @aircraft.engine_imports.create!(user: current_user)
    results = files.map { store(import, _1) }
    respond_to do |format|
      format.json { render json: { files_url: files_aircraft_engine_import_path(@aircraft, import), review_url: aircraft_engine_import_path(@aircraft, import) } }
      format.html do
        next redirect_to(aircraft_engine_import_path(@aircraft, import)) if results.any? { _1[:status] == "added" }
        import.discard!
        redirect_to new_aircraft_engine_import_path(@aircraft), alert: results.filter_map { _1[:message] }.first || t("flash.engine_imports.nothing_new")
      end
    end
  end

  # One file: { status: added / duplicate / not_run / error, message: }
  def add
    return render(json: { status: "error", message: t("flash.engine_imports.choose_files") }, status: :unprocessable_entity) unless params[:file].respond_to?(:read)
    result = store(@import, params[:file])
    render json: result, status: result[:status] == "error" ? :unprocessable_entity : :ok
  end

  def show
    @matches = @import.matches
    @foreign = @import.foreign
    return if @matches.any? || @foreign.any?
    @import.discard!
    redirect_to new_aircraft_engine_import_path(@aircraft), notice: t("flash.engine_imports.nothing_new")
  end

  def update
    unlink = ids(:offered) - ids(:link)
    kept = @import.confirm!(foreign_ids: ids(:foreign), unlink_ids: unlink)
    flights = EngineRecordingFlight.where(engine_recording_id: kept.map(&:id)).distinct.count(:flight_log_id)
    log_event("flight", t("flash.engine_imports.added_event", count: kept.size))
    redirect_to aircraft_flight_logs_path(@aircraft), notice: t("flash.engine_imports.added", recordings: t("counts.recording", count: kept.size), flights: t("counts.flight", count: flights))
  end

  def destroy
    @import.discard!
    redirect_to aircraft_flight_logs_path(@aircraft), notice: t("flash.engine_imports.discarded")
  end

  private

  def set_import
    @import = @aircraft.engine_imports.open.find(params[:id])
  end

  def ids(name) = Array(params[name]).map(&:to_i)

  def store(import, file)
    if file.size > UploadValidation.max_size
      return { status: "error", message: t("errors.messages.file_size", file: file.original_filename, limit: UploadValidation.max_size / 1.megabyte) }
    end
    EngineRecording.store!(@aircraft, file.read, filename: file.original_filename, engine_import: import)
    { status: "added" }
  rescue EngineRecording::Duplicate
    { status: "duplicate" }
  rescue EngineRecording::NotRun
    { status: "not_run" }
  rescue EngineDataParser::Error => e
    { status: "error", message: "#{file.original_filename}: #{e.message}" }
  end
end
