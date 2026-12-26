# Makes engine monitor files (CGR-30P layout) for tests; nothing in them is real.
module EngineFiles
  HEADER = "TIME,RPM;***,VOLTS;V,FLOW;GPH,CHT1;*F,CHT2;*F,EGT1;*F,EGT2;*F,OIL P;PSI,OIL T;*F,FLT;HRS,TACH;HRS,ENG;HRS,GPS Altitude,Gnd Speed,Latitude,Longitude".freeze

  # A run from tach `from` to `to`, a sample every 5 seconds. `legs`: tach
  # readings where it taxis for a while. The position goes from 41.5, -71.5
  # north-west by a minute of arc a minute.
  def engine_file(from:, to:, at: "2026/03/01 09:00:00", tail: "N12345", unit: "10000000", number: 1, rpm: 2500, speed: 95,
                  legs: [], cht: [ 300, 300 ], engine: 50, volts: 14.0, gps: nil)
    start = Time.strptime("#{at} UTC", "%Y/%m/%d %H:%M:%S %Z").utc
    samples = [ ((to - from) * 720).round, 4 ].max
    rows = (0..samples).map do |i|
      tach = from + (to - from) * i / samples
      taxi = legs.any? { (tach - _1).abs < 0.03 }
      gps_text = gps ? gps.call(i) : [ format("N 41 %.2f", (30 + i / 12.0) % 60), format("W 071 %.2f", (30 + i / 12.0) % 60) ]
      [ (start + i * 5).strftime("%H:%M:%S"), taxi ? 900 : rpm, volts, 6.0, cht[0], cht[1], 1400, 1380, 45, 180, format("%.2f", speed > 45 ? tach - from : 0),
        format("%.2f", tach), format("%.2f", engine + tach - from), 3000, taxi ? 0 : speed, *gps_text ].join(",")
    end
    <<~CSV
      Electronics International Inc
      CGR-30P Flight Data Recording
      Aircraft ID....: #{tail}
      Unit ID........: #{unit}
      Local Time: #{at}
      Zulu Time.: #{(start + 4 * 3600).strftime("%Y/%m/%d %H:%M:%S")}
      Flight Number: #{number}
      Tach Time....: #{from} hrs

      #{HEADER}
      #{rows.join("\n")}
    CSV
  end

  def store_recording(aircraft, name: "Flt0001.csv", confirmed: true, engine_import: nil, **options)
    EngineRecording.store!(aircraft, engine_file(**options), filename: name, confirmed_at: (Time.current if confirmed), engine_import: engine_import)
  end

  def log_flight(aircraft, date, out, back, **attributes)
    aircraft.flight_logs.create!(date: date, tach_out: out, tach_in: back, **attributes)
  end

  def engine_upload(content, name)
    path = File.join(Dir.mktmpdir, name)
    File.binwrite(path, content)
    Rack::Test::UploadedFile.new(path, "text/csv", true)
  end
end
