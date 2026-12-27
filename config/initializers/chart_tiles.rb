# Our own FAA chart tile server, if there is one (CHARTS_URL). Flight maps use
# its tiles first and the FAA's wherever it has none; without it, just the FAA's.
# Only a plain http(s) address counts: it goes into the Content Security Policy
# (content_security_policy.rb, loaded after this).
Rails.application.config.x.charts_url =
  ENV["CHARTS_URL"].to_s.strip.chomp("/")[%r{\Ahttps?://[a-z0-9.-]+(:\d+)?(/[\w./-]*)?\z}i]
