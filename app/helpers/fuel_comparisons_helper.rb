module FuelComparisonsHelper
  def k_factor(value) = value && number_with_precision(value, precision: 4, strip_insignificant_zeros: true)

  # "3.1% high"
  def fuel_error(error)
    percent = (error * 100).round(1)
    return I18n.t("fuel_comparisons.exact") if percent.zero?
    I18n.t(percent.positive? ? "fuel_comparisons.reads_high" : "fuel_comparisons.reads_low", percent: percent.abs)
  end

  def fuel_dates(stretch) = [ fmt_date(stretch.from), fmt_date(stretch.to) ].join(" – ")
end
