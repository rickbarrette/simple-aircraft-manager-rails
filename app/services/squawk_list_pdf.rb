require "prawn"
Prawn::Fonts::AFM.hide_m17n_warning = true # text is reduced to what the built-in fonts can show

# Open squawks as a PDF work list to hand to a shop: the aircraft (times,
# engines and propellers with serial numbers), who to contact, then each
# squawk with what was reported, its photos and room for the shop to write
# what they did.
class SquawkListPdf
  IN = 72 # points per inch
  MARGIN = 0.6 * IN
  PHOTO_SIZE = 1.6 * IN
  PHOTOS_PER_SQUAWK = 4
  SHOP_LINES = 3

  def initialize(aircraft, squawks, prepared_by:, notes: nil, photos: true, shop_space: true)
    @aircraft = aircraft
    @squawks = squawks
    @prepared_by = prepared_by
    @notes = notes.to_s.strip.first(2000).presence
    @photos = photos
    @shop_space = shop_space
  end

  def filename = "#{@aircraft.tail_number.downcase}-squawks.pdf"

  def t(key, **opts) = I18n.t(key, scope: "services.squawk_list_pdf", **opts)

  def render
    @pdf = Prawn::Document.new(page_size: "LETTER", margin: MARGIN,
                               info: { Title: t(:title, tail_number: @aircraft.tail_number), Creator: "Simple Aircraft Manager" })
    @pdf.stroke_color "999999"
    @pdf.line_width 0.5
    header
    @squawks.each.with_index(1) { |squawk, n| item(squawk, n) }
    @pdf.number_pages clean(t(:page_number, tail_number: @aircraft.tail_number)), at: [ 0, -MARGIN / 2 ],
                                                                                width: @pdf.bounds.width, align: :right, size: 7, color: "777777"
    @pdf.render
  end

  private

  def header
    @pdf.text clean(t(:title, tail_number: @aircraft.tail_number)), size: 18, style: :bold
    aircraft = [ [ @aircraft.make, @aircraft.model ].compact_blank.join(" ").presence,
                 (t(:serial, serial: @aircraft.serial_number) if @aircraft.serial_number.present?) ].compact.join("  ·  ")
    @pdf.text clean(aircraft), size: 11 if aircraft.present?
    @pdf.move_down 6
    lines = [ t(:airframe_time, hours: hrs(@aircraft.current_hours), basis: @aircraft.time_basis_label.downcase) ]
    report = MaintenanceReport.new(@aircraft)
    report.engines.each { lines << component_line(t(:engine), _1) }
    report.propellers.each { lines << component_line(t(:propeller), _1) }
    lines << t(:prepared, name: @prepared_by.display_name, email: @prepared_by.email_address, date: I18n.l(Date.current, format: :app))
    lines.each { @pdf.text clean(_1), size: 9, leading: 2 }
    if @notes
      @pdf.move_down 8
      @pdf.text clean(t(:notes)), size: 9, style: :bold
      @pdf.text clean(@notes), size: 10, leading: 1.5
    end
    @pdf.move_down 10
    @pdf.text clean(t(:count, count: @squawks.size)), size: 9, color: "555555"
    @pdf.move_down 4
    @pdf.stroke_horizontal_rule
    @pdf.move_down 10
  end

  def component_line(noun, c)
    [ "#{noun}: #{[ c.manufacturer, c.model ].compact_blank.join(' ').presence || '—'}",
      (t(:serial, serial: c.serial_number) if c.serial_number.present?),
      (t(:total_time, hours: hrs(c.hours_in_service)) if c.hours_in_service),
      ("#{c.since_overhaul_abbreviation}: #{hrs(c.hours_since_overhaul)}" if c.hours_since_overhaul) ].compact.join("     ")
  end

  def item(squawk, n)
    images = @photos ? photos(squawk) : []
    w = @pdf.bounds.width
    heading = clean("#{n}.  #{squawk.priority_label}")
    issue = clean(squawk.issue_reported)
    details = detail_lines(squawk, images.size)
    needed = 14 + @pdf.height_of(issue, width: w, size: 11, leading: 1.5) +
             details.sum { @pdf.height_of(_1, width: w, size: 8.5) + 2 } +
             (images.any? ? PHOTO_SIZE + 8 : 0) + (@shop_space ? shop_height : 0) + 16
    @pdf.start_new_page if needed > @pdf.cursor && @pdf.cursor < @pdf.bounds.height * 0.9

    @pdf.text heading, size: 10, style: :bold, color: squawk.grounding? ? "B91C1C" : "000000"
    @pdf.move_down 2
    @pdf.text issue, size: 11, leading: 1.5
    @pdf.move_down 3
    details.each { @pdf.text _1, size: 8.5, color: "444444", leading: 1 }
    draw_photos(images) if images.any?
    shop_section if @shop_space
    @pdf.move_down 8
    @pdf.stroke_horizontal_rule
    @pdf.move_down 10
  end

  def detail_lines(squawk, shown_photos)
    lines = []
    if (c = squawk.component)
      model = [ c.manufacturer, c.model ].compact_blank.join(" ")
      lines << [ t(:component, component: c.to_s), model.presence, (t(:serial, serial: c.serial_number) if c.serial_number.present?) ].compact.join("  ·  ")
    end
    lines << t(:reported, date: I18n.l(squawk.created_at.to_date, format: :app), by: squawk.reported_by&.display_name || "—")
    lines << t(:ref, ref: squawk.external_ref) if squawk.external_ref.present?
    if squawk.deferred?
      lines << t(:deferred, date: I18n.l(squawk.deferred_at.to_date, format: :app), action: squawk.deferral_action_label,
                            name: squawk.deferred_by_name, role: Squawk::DEFERRAL_ROLES[squawk.deferred_by_role].to_s.downcase)
    end
    lines << t(:notes_line, notes: squawk.notes.strip) if squawk.notes.present?
    others = squawk.attachments.size - shown_photos
    lines << t(:more_attachments, count: others) if others.positive?
    lines.map { clean(_1) }
  end

  # Image attachments shrunk for print; any that can't be read are skipped
  # (and counted with the other attachments).
  def photos(squawk)
    squawk.attachments.select { _1.image? && _1.variable? }.first(PHOTOS_PER_SQUAWK).filter_map do |a|
      StringIO.new(a.variant(resize_to_limit: [ 600, 600 ], format: :jpg, saver: { quality: 75 }).processed.download)
    rescue StandardError => e
      Rails.logger.warn("Squawk list PDF: skipped #{a.filename}: #{e.class}: #{e.message}")
      nil
    end
  end

  def draw_photos(images)
    @pdf.move_down 6
    top = @pdf.cursor
    tallest = images.each_with_index.map do |io, i|
      @pdf.image(io, at: [ i * (PHOTO_SIZE + 8), top ], fit: [ PHOTO_SIZE, PHOTO_SIZE ]).scaled_height
    end.max
    @pdf.move_cursor_to(top - tallest)
  end

  def shop_height = 16 + SHOP_LINES * 18 + 18

  # Ruled lines for the work done, and a box to tick with initials.
  def shop_section
    w = @pdf.bounds.width
    @pdf.move_down 8
    @pdf.text clean(t(:work_performed)), size: 8, style: :bold, color: "555555"
    SHOP_LINES.times do
      @pdf.move_down 18
      @pdf.stroke_horizontal_line 0, w
    end
    @pdf.move_down 6
    y = @pdf.cursor
    @pdf.stroke_rectangle [ 0, y ], 9, 9
    @pdf.text_box clean(t(:done)), at: [ 14, y ], width: 60, height: 10, size: 8
    @pdf.text_box clean(t(:initials)), at: [ w * 0.3, y ], width: w * 0.3, height: 10, size: 8
    @pdf.text_box clean(t(:date_blank)), at: [ w * 0.6, y ], width: w * 0.4, height: 10, size: 8
    @pdf.move_down 12
  end

  def hrs(value) = ActiveSupport::NumberHelper.number_to_delimited(format("%.1f", value))

  # The built-in PDF fonts cover Windows-1252; anything else becomes "?".
  def clean(text)
    text.to_s.unicode_normalize(:nfc).encode("Windows-1252", invalid: :replace, undef: :replace, replace: "?").encode("UTF-8")
  end
end
