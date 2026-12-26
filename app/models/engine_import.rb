# A bulk upload of engine monitor recordings, waiting to be reviewed. Its
# recordings show nowhere else until it's confirmed. `declined`: digests of
# another aircraft's files left out, so the upload page skips them next time.
class EngineImport < ApplicationRecord
  KEEP_DAYS = 7

  belongs_to :aircraft
  belongs_to :user, optional: true
  has_many :engine_recordings, dependent: :nullify

  scope :open, -> { where(confirmed_at: nil) }

  def self.purge_old = open.where(created_at: ...KEEP_DAYS.days.ago).find_each(&:discard!)

  def discard!
    raise ArgumentError, "already confirmed" if confirmed_at
    engine_recordings.destroy_all
    destroy!
  end

  # Matches for the review page, worked out along with the recordings already kept.
  def matches
    @matches ||= EngineMatcher.new(aircraft, aircraft.engine_recordings.to_a + staged).results.select { _1.recording.engine_import_id == id }
  end

  # Recordings that say they're from another aircraft.
  def foreign = @foreign ||= all_staged.select(&:other_aircraft?)

  # foreign_ids: recordings from "another aircraft" to keep anyway;
  # unlink_ids: ones to keep without the flights suggested for them.
  def confirm!(foreign_ids: [], unlink_ids: [])
    transaction do
      left_out = foreign.reject { foreign_ids.include?(_1.id) }
      left_out.each(&:destroy!)
      engine_recordings.where(id: unlink_ids).update_all(links_fixed: true)
      engine_recordings.reload.update_all(confirmed_at: Time.current)
      update!(confirmed_at: Time.current, declined: left_out.map(&:digest))
      EngineMatcher.apply!(aircraft)
    end
    EngineTrendJob.perform_later(aircraft_id)
    engine_recordings.reload
  end

  private

  def all_staged = @all_staged ||= engine_recordings.to_a
  def staged = all_staged - foreign
end
