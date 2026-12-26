require "digest"

# One engine monitor recording (from start-up to shutdown) of an aircraft. It
# can cover several flights, when the engine kept running between legs, and a
# flight can have several. The file is stored gzipped; what lists, matching,
# maps and trends need is in the columns (EngineRecordingSummary).
#
# recorded_at is what the monitor's clock said. Clocks are often wrong, so
# clock_shift_days corrects it (EngineMatcher works it out from the flights).
class EngineRecording < ApplicationRecord
  class Duplicate < StandardError; end
  class NotRun < StandardError; end

  KINDS = %w[flight ground_run].freeze
  SOURCES = %w[bulk flight].freeze # uploaded in bulk, or attached to a flight

  belongs_to :aircraft
  belongs_to :engine_import, optional: true
  before_destroy(prepend: true) { @flights_before = engine_recording_flights.pluck(:flight_log_id) }
  after_destroy_commit { AirTrailPushJob.push_later(@flights_before) }
  has_many :engine_recording_flights, dependent: :delete_all
  has_many :flight_logs, through: :engine_recording_flights
  has_one_attached :data

  validates :kind, inclusion: { in: KINDS }
  validates :source, inclusion: { in: SOURCES }
  validates :filename, :digest, :recorded_at, presence: true

  scope :confirmed, -> { where.not(confirmed_at: nil) }
  scope :flying, -> { where(kind: "flight") }
  scope :unlinked, -> { where.missing(:engine_recording_flights) }
  scope :chronological, -> { order(:tach_start, :recorded_at) }

  # Reads a file (as recorded, or gzipped) and saves it. Raises
  # EngineDataParser::Error, Duplicate, or NotRun (the monitor was only on).
  def self.store!(aircraft, data, filename:, **attributes)
    data = data.b
    content = EngineDataParser.inflate(data)
    digest = Digest::SHA256.hexdigest(content)
    raise Duplicate if aircraft_recordings(aircraft).exists?(digest: digest)
    summary = EngineRecordingSummary.new(EngineDataParser.new(content, filename: filename).parse)
    raise NotRun unless summary.engine_ran?

    name = File.basename(filename.to_s.scrub.tr("\\", "/")).delete_suffix(".gz").first(200).presence || "recording.csv"
    recording = new(aircraft: aircraft, filename: name, digest: digest, **summary.attributes, **attributes)
    packed = content.equal?(data) ? ActiveSupport::Gzip.compress(content) : data
    recording.data.attach(io: StringIO.new(packed), filename: "#{name}.gz", content_type: "application/gzip", identify: false)
    recording.save!
    recording
  rescue ActiveRecord::RecordNotUnique
    raise Duplicate
  end

  def self.aircraft_recordings(aircraft) = where(aircraft_id: aircraft.id)

  def parsed = EngineDataParser.parse_attachment(data)

  def flight? = kind == "flight"
  def tach_time = tach_start && tach_end && tach_end - tach_start

  # The date on the monitor when it started, and the date it really was.
  def monitor_date = (recorded_at.utc + utc_offset).to_date
  def flown_at = recorded_at + clock_shift_days.days
  def flown_on = flown_at.in_time_zone.to_date

  # Its Aircraft ID names another aircraft, and no recording kept here came
  # from the same monitor (which may just have the wrong name set).
  def other_aircraft?
    plain = ->(tail) { tail.to_s.upcase.gsub(/[^A-Z0-9]/, "") }
    return false if plain.(tail_number).blank? || plain.(tail_number) == plain.(aircraft.tail_number)
    unit_id.blank? || !aircraft.engine_recordings.where.not(id: id).exists?(unit_id: unit_id)
  end

  # The part of the recording that is one flight's: all of it, or its leg when
  # it covers several.
  def leg(flight, recording = parsed)
    range = leg_range(flight, recording)
    range ? recording.slice(range) : recording
  end

  private

  LANDED_RPM = 1500
  NEAR_HOURS = 0.1

  def leg_range(flight, recording)
    legs = flight_logs.select(&:tach_in).sort_by { [ _1.tach_in, _1.id ] }
    at = legs.index(flight)
    return if at.nil? || legs.one? || recording[:tach].nil?
    from = at.zero? ? 0 : cut(recording, legs[at - 1].tach_in.to_f)
    to = at == legs.size - 1 ? recording.samples - 1 : cut(recording, legs[at].tach_in.to_f)
    from..to if to - from > 1
  end

  # Where one leg ends and the next starts: logged readings are to a tenth, so
  # it's the longest stretch of taxi power near the reading.
  def cut(recording, reading)
    tach, rpm = recording[:tach], recording[:rpm]
    near = tach.each_index.select { tach[_1] && (tach[_1] - reading).abs <= NEAR_HOURS }
    return tach.index { _1.to_f >= reading } || tach.size - 1 if near.empty?
    taxi = rpm ? near.select { rpm[_1].to_f < LANDED_RPM }.slice_when { |a, b| b != a + 1 }.max_by(&:size) : nil
    taxi ||= near.group_by { (tach[_1] - reading).abs.round(2) }.min_by(&:first).last
    taxi[taxi.size / 2]
  end
end
