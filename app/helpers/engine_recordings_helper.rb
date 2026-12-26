module EngineRecordingsHelper
  # Links to the flights a recording covers, or what it is instead.
  def recording_flights(recording, flights)
    return tag.span(I18n.t(recording.flight? ? "engine_recordings.not_logged" : "engine_recordings.ground_run"), class: "text-slate-500") if flights.empty?
    safe_join(flights.map { |f| link_to([ fmt_date(f.date), f.route_summary.presence ].compact.join(" · "), aircraft_flight_log_path(recording.aircraft_id, f), class: "link whitespace-nowrap") }, tag.br)
  end

  # Charts of the cruise readings, flight by flight.
  def engine_trend_charts(trends)
    colors = FlightLogsHelper::CYLINDER_COLORS
    line = ->(name, &value) { { name: name, data: trends.recordings.filter_map { |r| (v = value.(r.cruise)) && [ r.flown_at, v.round(1) ] } } }
    cylinders = lambda do |metric, title, &value|
      { title: title, unit: "°F", colors: colors, series: trends.cylinders(metric).map { |key| line.("#{metric.upcase} #{key[/\d+/]}") { |c| value.(c, key) } } }
    end
    single = ->(title, key, unit) { { title: title, unit: unit, colors: [ FlightLogsHelper::CHART_COLOR ], series: [ line.(title) { _1[key] } ] } }
    versus = ->(c, key) { EngineTrends.versus_others(c, key) }
    [ cylinders.("cht", I18n.t("engine_trends.charts.cht_difference"), &versus), cylinders.("cht", "CHT") { |c, key| c[key] },
      cylinders.("egt", I18n.t("engine_trends.charts.egt_difference"), &versus),
      single.(I18n.t("helpers.flight_logs.oil_pressure"), "oil_p", "psi"), single.(I18n.t("helpers.flight_logs.oil_temp"), "oil_t", "°F"),
      single.(I18n.t("helpers.flight_logs.volts"), "volts", "V"), single.(I18n.t("helpers.flight_logs.fuel_flow"), "fuel_flow", "gph") ]
      .select { |chart| chart[:series].any? { _1[:data].any? } }
  end
end
