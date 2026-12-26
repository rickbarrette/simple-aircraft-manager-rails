module AircraftHelper
  OFFLINE_AIRCRAFT = 10

  # What the app saves ahead of time for use without signal (see
  # offline_prep_controller.js): for each of your aircraft, the Overview, W&B,
  # Log Flight and Report Squawk pages (when their role allows them), and its
  # photo (at both page sizes).
  def offline_pages
    current_user.accessible_aircraft.ordered.limit(OFFLINE_AIRCRAFT).map do |a|
      role = current_user.role_for(a)
      can = ->(permission) { current_user.admin? || role&.can?(permission) }
      { tail: a.tail_number, pages: [ aircraft_path(a), aircraft_weight_balance_records_path(a) ],
        flight: (new_aircraft_flight_log_path(a) if can.(:log_flights)), squawk: (new_aircraft_squawk_path(a) if can.(:report_squawks)),
        pictures: (%i[thumb card].map { url_for(a.picture_for(_1)) }.uniq if a.picture_shown?) }.compact
    end
  end
  # Tabs on the aircraft pages: [label, path, controller names that highlight it].
  # The map and the engine monitor have one once there's something on them.
  def aircraft_tabs(aircraft)
    [
      [ I18n.t("helpers.aircraft.overview"), aircraft_path(aircraft), %w[aircraft] ],
      [ I18n.t("helpers.aircraft.components"), aircraft_components_path(aircraft), %w[components] ],
      [ I18n.t("helpers.aircraft.squawks"), aircraft_squawks_path(aircraft), %w[squawks] ],
      [ I18n.t("helpers.aircraft.flights"), aircraft_flight_logs_path(aircraft), %w[flight_logs flight_imports air_trail_exports airport_codes engine_imports] ],
      ([ I18n.t("helpers.aircraft.flight_map"), aircraft_flight_map_path(aircraft), %w[flight_maps] ] if controller_name == "flight_maps" || aircraft.flight_logs.exists?),
      ([ I18n.t("helpers.aircraft.engine"), aircraft_engine_trends_path(aircraft), %w[engine_trends engine_recordings] ] if controller_name.in?(%w[engine_trends engine_recordings]) || aircraft.engine_recordings.exists?),
      [ I18n.t("helpers.aircraft.oil_fuel"), aircraft_consumable_records_path(aircraft), %w[consumable_records fuel_comparisons oil_analyses] ],
      [ I18n.t("helpers.aircraft.logbook"), aircraft_logbook_entries_path(aircraft), %w[logbook_entries] ],
      [ I18n.t("helpers.aircraft.inspections"), aircraft_inspections_path(aircraft), %w[inspections inspection_types inspection_records] ],
      [ I18n.t("helpers.aircraft.ads"), aircraft_airworthiness_directives_path(aircraft), %w[airworthiness_directives ad_compliances ad_imports] ],
      [ I18n.t("helpers.aircraft.documents"), aircraft_documents_path(aircraft), %w[documents document_collections] ],
      [ I18n.t("helpers.aircraft.major_records"), aircraft_major_records_path(aircraft), %w[major_records] ],
      [ I18n.t("helpers.aircraft.w_b"), aircraft_weight_balance_records_path(aircraft), %w[weight_balance_records loading_setups] ],
      [ I18n.t("helpers.aircraft.notes"), aircraft_notes_path(aircraft), %w[notes] ],
      [ I18n.t("helpers.aircraft.activity"), aircraft_events_path(aircraft), %w[events record_versions] ]
    ].compact
  end

  # Getting a new aircraft set up (Overview): [key, done?, path] for each step.
  def setup_steps(aircraft)
    [
      [ :components, aircraft.components.exists?, new_aircraft_component_path(aircraft) ],
      [ :inspections, aircraft.applicable_inspection_types.exists?, new_aircraft_standard_inspections_path(aircraft) ],
      [ :ads, aircraft.drs_imports.exists? || aircraft.applicable_ads.exists?, new_aircraft_ad_import_path(aircraft) ],
      [ :documents, aircraft.documents.where(doc_type: %w[REGISTRATION AIRWORTHINESS_CERT]).exists?, new_aircraft_document_path(aircraft, doc_type: "REGISTRATION") ],
      [ :weight_balance, aircraft.weight_balance_records.exists?, new_aircraft_weight_balance_record_path(aircraft) ]
    ]
  end

  def component_options(aircraft, include_blank: true)
    opts = aircraft.components.where.not(status: "DISPOSED").includes(:component_type).map { [ _1.to_s, _1.id ] }
    include_blank ? [ [ I18n.t("helpers.aircraft.none"), nil ] ] + opts : opts
  end

  def document_options(aircraft)
    [ [ I18n.t("helpers.aircraft.none"), nil ] ] + aircraft.documents.ordered.map { [ _1.name, _1.id ] }
  end

  def logbook_options(aircraft)
    [ [ I18n.t("helpers.aircraft.none"), nil ] ] + aircraft.logbook_entries.recent_first.limit(300).map { [ I18n.t("helpers.aircraft.entry_option", date: fmt_date(_1.date), text: _1.text.truncate(60)), _1.id ] }
  end
end
