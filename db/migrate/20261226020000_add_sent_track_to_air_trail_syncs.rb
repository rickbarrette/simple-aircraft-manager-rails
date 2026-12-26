# The track last sent to AirTrail ({ digest, sourceName, pointCount }), to tell
# it from one the user added there.
class AddSentTrackToAirTrailSyncs < ActiveRecord::Migration[8.1]
  def change
    add_column :air_trail_syncs, :sent_track, :json
  end
end
