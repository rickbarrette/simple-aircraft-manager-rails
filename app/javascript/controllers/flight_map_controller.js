import { Controller } from "@hotwired/stimulus"
import { t, locale } from "i18n"

// The flight map: one flight's track colored by altitude, speed or
// temperature, or all of an aircraft's flights. Leaflet loads only here.
// Backgrounds are the FAA's sectional chart and OpenStreetMap (or none, see
// Admin → Settings).
const COLORS = [ "#2563eb", "#0891b2", "#16a34a", "#eab308", "#ea580c", "#dc2626" ]
const RECENT = "#db2777"
const PLAIN = "#7c3aed"
const METRICS = { altitude: 2, speed: 3, cht: 4 } // place in each point
const SHOW_ALL = '<svg viewBox="0 0 16 16" width="16" height="16" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true" class="mx-auto h-full"><path d="M2 6V2h4M10 2h4v4M14 10v4h-4M6 14H2v-4"/></svg>'
const CHARTS = "https://tiles.arcgis.com/tiles/ssFJjBXIUyZDrSYZ/arcgis/rest/services"
const UNITS = { altitude: "ft", speed: "kt", cht: "°F" }

export default class extends Controller {
  static targets = [ "map", "status", "legend", "color", "colorField", "year", "yearField", "note" ]
  static values = { url: String, tiles: Boolean, flightUrl: String }

  async connect() {
    this.gone = false
    try {
      const [ leaflet, response ] = await Promise.all([
        import("leaflet"), fetch(this.urlValue, { headers: { Accept: "application/json" }, credentials: "same-origin" })
      ])
      if (!response.ok) throw new Error(`HTTP ${response.status}`)
      this.content = await response.json()
      if (this.gone) return
      this.L = leaflet
      this.start()
    } catch (error) {
      if (!this.gone) this.statusTarget.textContent = t("flight_map.failed", { message: error.message })
    }
  }

  disconnect() {
    this.gone = true
    this.map?.remove()
    this.map = null
  }

  start() {
    const L = this.L
    this.map = L.map(this.mapTarget, { preferCanvas: true, scrollWheelZoom: Boolean(this.content.flights) }).setView([ 39, -96 ], 4)
    L.control.scale({ metric: false }).addTo(this.map)
    this.addShowAll()
    if (this.tilesValue) this.addBackgrounds()
    this.lines = L.layerGroup().addTo(this.map)
    if (this.content.flights) this.setUpYears()
    else this.setUpColors()
    this.addAirports()
    this.draw()
    this.fit()
  }

  // Under + and -: zooms to everything drawn (the chosen year's flights).
  addShowAll() {
    const button = document.createElement("a")
    button.href = "#"
    button.role = "button"
    button.title = t("flight_map.show_all")
    button.ariaLabel = button.title
    button.innerHTML = SHOW_ALL
    this.L.DomEvent.disableClickPropagation(button)
    button.addEventListener("click", (event) => { event.preventDefault(); this.fit() })
    this.map.zoomControl.getContainer().append(button)
  }

  // High-density screens get the next zoom's tiles at half size, which keeps
  // them sharp. (Leaflet's detectRetina would ask for chart zooms that don't
  // exist.) The FAA's charts cover zoom 8 to 12: street tiles show through
  // below that, and again when zoomed in so far that a chart would be a blur.
  addBackgrounds() {
    const L = this.L
    const sharp = L.Browser.retina ? 1 : 0
    const street = L.tileLayer("https://tile.openstreetmap.org/{z}/{x}/{y}.png", {
      maxZoom: 18, zoomOffset: sharp, tileSize: 256 >> sharp, attribution: '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a>'
    })
    this.closest = 13 - sharp // the last zoom with charts, at twice their size
    const faa = { maxZoom: this.closest, attribution: "FAA Aeronautical Information Services" }
    const sectional = L.tileLayer(`${CHARTS}/VFR_Sectional/MapServer/tile/{z}/{y}/{x}`, {
      ...faa, minZoom: 8 - sharp, maxNativeZoom: 12 - sharp, zoomOffset: sharp, tileSize: 256 >> sharp
    })
    // Terminal area charts have twice the detail, around the busier airports:
    // over the sectional where that would be stretched.
    const terminal = L.tileLayer(`${CHARTS}/VFR_Terminal/MapServer/tile/{z}/{y}/{x}`, { ...faa, minZoom: this.closest, maxNativeZoom: 12 })
    terminal.createTile = function (coords, done) { return chartTile(this.getTileUrl(coords), done) }
    street.addTo(this.map)
    const charts = L.layerGroup([ sectional, terminal ])
    L.control.layers(null, { [t("flight_map.sectional")]: charts }, { collapsed: false }).addTo(this.map)
    charts.addTo(this.map)
  }

  addAirports() {
    for (const airport of this.content.airports) {
      this.L.circleMarker(airport.at, { radius: 5, color: "#0f172a", weight: 2, fillColor: "#fff", fillOpacity: 1 })
        .bindTooltip(text(`${airport.code} ${airport.name}`)).addTo(this.map)
    }
  }

  setUpColors() {
    const points = this.content.tracks.flatMap((track) => track.points)
    const found = Object.keys(METRICS).filter((name) => points.some((point) => point[METRICS[name]]))
    this.colorTarget.replaceChildren(...found.map((name) => new Option(t(`flight_map.${name}`), name)))
    this.colorFieldTarget.hidden = found.length < 2
    const interval = Math.max(0, ...this.content.tracks.map((track) => track.interval || 0))
    if (interval) {
      this.noteTarget.textContent = t("flight_map.sparse", { minutes: Math.max(1, Math.round(interval / 60)) })
      this.noteTarget.hidden = false
    }
  }

  setUpYears() {
    const years = [ ...new Set(this.content.flights.map((flight) => flight.date.slice(0, 4))) ]
    this.yearTarget.replaceChildren(new Option(t("flight_map.all_years"), ""), ...years.map((year) => new Option(year, year)))
    this.yearFieldTarget.hidden = years.length < 2
  }

  draw() {
    if (!this.map) return
    this.lines.clearLayers()
    this.legendTarget.replaceChildren()
    this.content.flights ? this.drawFlights() : this.drawTracks()
  }

  shownFlights() {
    return this.content.flights.filter((flight) => flight.date.startsWith(this.yearTarget.value))
  }

  drawFlights() {
    const flights = this.shownFlights()
    this.statusTarget.textContent = t("flight_map.flights", { count: flights.length })
    // Oldest first, so the newest are on top.
    for (const flight of [ ...flights ].reverse()) {
      const style = flight.straight ? { color: PLAIN, weight: 2, opacity: 0.65 } : { color: RECENT, weight: 2, opacity: 0.65 }
      this.L.polyline(flight.paths, style).bindPopup(() => this.popup(flight)).addTo(this.lines)
    }
    this.legendTarget.append(swatch(RECENT, t("flight_map.recorded")), swatch(PLAIN, t("flight_map.straight")))
  }

  popup(flight) {
    const link = document.createElement("a")
    link.href = `${this.flightUrlValue}/${flight.id}`
    link.textContent = `${new Date(`${flight.date}T12:00:00`).toLocaleDateString(locale())} ${flight.route}`
    return link
  }

  drawTracks() {
    const { tracks, ends } = this.content
    this.statusTarget.textContent = tracks.length ? "" : t("flight_map.no_track")
    const metric = this.colorTarget.value
    const at = METRICS[metric]
    const values = at ? tracks.flatMap((track) => track.points.map((point) => point[at])).filter((value) => value != null) : []
    const low = values.reduce((a, b) => Math.min(a, b), Infinity)
    const high = values.reduce((a, b) => Math.max(a, b), -Infinity)
    const band = (value) => value == null || high <= low ? 0 : Math.min(COLORS.length - 1, Math.floor(((value - low) / (high - low)) * COLORS.length))

    for (const track of tracks) {
      let run = []
      let color = null
      const flush = () => { if (run.length > 1) this.L.polyline(run, { color: COLORS[color], weight: 4, opacity: 0.9 }).addTo(this.lines) }
      for (const point of track.points) {
        const next = band(at && point[at])
        const place = [ point[0], point[1] ]
        run.push(place)
        if (color === null) color = next
        else if (next !== color) { flush(); run = [ place ]; color = next }
      }
      flush()
      for (const fix of track.fixes || []) this.L.circleMarker(fix, { radius: 2, color: "#0f172a", weight: 1 }).addTo(this.lines)
    }
    this.joinAirports(tracks, ends)
    if (values.length) {
      const bar = document.createElement("span")
      bar.className = "inline-block h-2 w-24 rounded"
      bar.style.background = `linear-gradient(to right, ${COLORS.join(", ")})`
      this.legendTarget.append(low.toLocaleString(locale()), bar, `${high.toLocaleString(locale())} ${UNITS[metric]}`)
    }
  }

  // The recording can start or end a little way from the airport.
  joinAirports(tracks, [ from, to ]) {
    if (!tracks.length) return
    const last = tracks[tracks.length - 1].points
    for (const pair of [ [ from, tracks[0].points[0] ], [ last[last.length - 1], to ] ]) {
      if (pair[0] && pair[1]) this.L.polyline(pair.map((p) => [ p[0], p[1] ]), { color: "#475569", weight: 2, dashArray: "3 6" }).addTo(this.lines)
    }
  }

  fit() {
    const places = this.content.flights ? this.shownFlights().flatMap((flight) => flight.paths.flat())
      : [ ...this.content.tracks.flatMap((track) => track.points.map((p) => [ p[0], p[1] ])), ...this.content.airports.map((a) => a.at) ]
    if (places.length) this.map.fitBounds(this.L.latLngBounds(places), { padding: [ 24, 24 ], maxZoom: this.closest || 13 })
  }
}

function swatch(color, label) {
  const item = document.createElement("span")
  item.className = "inline-flex items-center gap-1"
  const dot = document.createElement("span")
  dot.className = "inline-block h-1 w-4 rounded"
  dot.style.background = color
  item.append(dot, label)
  return item
}

// A terminal chart tile. They're white where there's no chart; that is made
// clear, so the sectional under it shows. (A little white is part of a chart.)
function chartTile(url, done) {
  const canvas = document.createElement("canvas")
  canvas.width = canvas.height = 256
  const image = new Image()
  image.crossOrigin = "anonymous"
  image.onload = () => {
    const context = canvas.getContext("2d", { willReadFrequently: true })
    context.drawImage(image, 0, 0)
    const pixels = context.getImageData(0, 0, 256, 256)
    const blank = []
    const sides = [ 0, 0, 0, 0 ] // blank pixels along each side of the tile
    for (let i = 0; i < pixels.data.length; i += 4) {
      if (Math.min(pixels.data[i], pixels.data[i + 1], pixels.data[i + 2]) < 248) continue
      blank.push(i + 3)
      const [ x, y ] = [ (i / 4) % 256, Math.floor(i / 1024) ];
      [ x === 0, x === 255, y === 0, y === 255 ].forEach((on, side) => { if (on) sides[side]++ })
    }
    if (blank.length > 256 * 256 * 0.1 || Math.max(...sides) > 240) {
      for (const i of blank) pixels.data[i] = 0
      context.putImageData(pixels, 0, 0)
    }
    done(null, canvas)
  }
  image.onerror = () => done(new Error(url), canvas)
  image.src = url
  return canvas
}

// Leaflet takes strings as HTML.
function text(value) {
  const span = document.createElement("span")
  span.textContent = value
  return span
}
