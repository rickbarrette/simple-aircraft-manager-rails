# Open squawks as a PDF work list to hand to a shop.
class SquawkPrintsController < ApplicationController
  include AircraftScoped
  before_action :set_squawks

  def new; end

  def show
    chosen = Array(params[:ids]).map(&:to_i)
    squawks = @squawks.select { chosen.include?(_1.id) }
    return redirect_to(new_aircraft_squawk_print_path(@aircraft), alert: t("flash.squawk_prints.choose_the_squawks")) if squawks.empty?

    pdf = SquawkListPdf.new(@aircraft, squawks, prepared_by: current_user, notes: params[:notes],
                                                photos: params[:photos] == "1", shop_space: params[:shop_space] == "1")
    log_event("squawk", t("flash.squawk_prints.squawks_printed", count: squawks.size))
    send_data pdf.render, filename: pdf.filename, type: "application/pdf", disposition: "inline"
  end

  private

  def set_squawks
    @squawks = @aircraft.squawks.active.by_priority.includes(:component, :reported_by).with_attached_attachments.to_a
    redirect_to aircraft_squawks_path(@aircraft), alert: t("flash.squawk_prints.no_open_squawks") if @squawks.empty?
  end
end
