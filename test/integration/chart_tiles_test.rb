require "test_helper"

# CHARTS_URL: flight maps use our own chart tile server before the FAA's.
class ChartTilesTest < ActiveSupport::TestCase
  test "only a plain web address is used, and the security policy allows it" do
    assert_equal [ "https://charts.example.com", true ], boot("https://charts.example.com/")
    assert_equal [ "http://10.0.0.5:8080/faa", true ], boot("http://10.0.0.5:8080/faa")
    [ "", "charts.example.com", "https://a.example; script-src *", "javascript:alert(1)" ].each do |bad|
      assert_equal [ nil, false ], boot(bad), bad.inspect
    end
  end

  private

  # What the initializers make of an address: the setting, and whether images
  # from there are allowed.
  def boot(address)
    before = [ ENV["CHARTS_URL"], Rails.configuration.x.charts_url, Rails.configuration.content_security_policy ]
    ENV["CHARTS_URL"] = address
    load Rails.root.join("config/initializers/chart_tiles.rb")
    policy = ActionDispatch::ContentSecurityPolicy.new
    app = Struct.new(:policy) { def content_security_policy = yield(policy) }.new(policy)
    source = File.read(Rails.root.join("config/initializers/content_security_policy.rb"))[/^  config\.content_security_policy do.*?^  end$/m]
    app.instance_eval(source.sub("config.content_security_policy", "content_security_policy"))
    url = Rails.configuration.x.charts_url
    [ url, url.present? && policy.directives["img-src"].include?(url[%r{\Ahttps?://[^/]+}]) ]
  ensure
    ENV["CHARTS_URL"], Rails.configuration.x.charts_url = before.first(2)
  end
end
