# All of an aircraft's flights on one map.
class FlightMapsController < ApplicationController
  include AircraftScoped

  def show
    respond_to do |format|
      format.html
      format.json { render json: FlightMapData.for_aircraft(@aircraft) }
    end
  end
end
