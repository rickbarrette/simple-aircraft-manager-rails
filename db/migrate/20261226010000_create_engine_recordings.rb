# Engine monitor recordings as records of their own (bulk uploads), each
# linked to the flights it covers.
class CreateEngineRecordings < ActiveRecord::Migration[8.1]
  def change
    create_table :engine_imports do |t|
      t.references :aircraft, null: false, foreign_key: { on_delete: :cascade }
      t.references :user, foreign_key: { on_delete: :nullify }
      t.datetime :confirmed_at
      t.json :declined, null: false, default: []
      t.timestamps
    end

    create_table :engine_recordings do |t|
      t.references :aircraft, null: false, foreign_key: true
      t.references :engine_import, foreign_key: { on_delete: :nullify }
      t.string :source, null: false, default: "bulk"
      t.string :filename, null: false
      t.string :digest, null: false
      t.string :kind, null: false
      t.string :tail_number
      t.string :unit_id
      t.integer :flight_number
      t.datetime :recorded_at, null: false
      t.integer :utc_offset, null: false, default: 0
      t.integer :clock_shift_days, null: false, default: 0
      t.decimal :tach_start, precision: 8, scale: 2
      t.decimal :tach_end, precision: 8, scale: 2
      t.decimal :engine_hours, precision: 8, scale: 2
      t.integer :run_seconds, null: false, default: 0
      t.decimal :fuel_burned, precision: 6, scale: 2
      t.json :path
      t.json :cruise
      t.boolean :links_fixed, null: false, default: false
      t.datetime :confirmed_at
      t.timestamps
      t.index %i[aircraft_id digest], unique: true
    end

    create_table :engine_recording_flights do |t|
      t.references :engine_recording, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.references :flight_log, null: false, foreign_key: { on_delete: :cascade }
      t.index %i[engine_recording_id flight_log_id], unique: true
    end

    add_column :aircraft, :engine_baseline_on, :date
    add_column :aircraft, :engine_baseline_note, :string
    add_column :aircraft, :engine_trend_keys, :json, default: [], null: false
  end
end
