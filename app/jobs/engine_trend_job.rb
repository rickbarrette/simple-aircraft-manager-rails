# After new recordings: tells those who get the aircraft's reminders about
# engine readings that have newly changed. Each is sent once, until it's back
# to normal.
class EngineTrendJob < ApplicationJob
  queue_as :default

  def perform(aircraft_id)
    aircraft = Aircraft.find_by(id: aircraft_id) or return
    alerts = EngineTrends.new(aircraft).alerts
    fresh = alerts.reject { aircraft.engine_trend_keys.include?(_1.key) }
    if fresh.any?
      recipients = aircraft.roles.includes(:role, :user).select { _1.role.can?(:receive_reminders) }.map(&:user).reject(&:disabled?)
      PushNotifier.notify(recipients, :engine_trend, path: Rails.application.routes.url_helpers.aircraft_engine_trends_path(aircraft),
                                                     tag: "engine-trend-#{aircraft.id}", tail: aircraft.tail_number, items: fresh.map(&:title).join(". "))
    end
    aircraft.update_column(:engine_trend_keys, alerts.map(&:key)) if alerts.map(&:key).sort != aircraft.engine_trend_keys.sort
  end
end
