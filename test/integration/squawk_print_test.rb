require "test_helper"
require "pdf-reader"

# Open squawks printed as a work list to hand to a shop.
class SquawkPrintTest < ActionDispatch::IntegrationTest
  setup do
    @owner = create_user("owner@example.com")
    @pilot = create_user("pilot@example.com")
    @a = create_aircraft(owner: @owner, pilot: @pilot, tail_number: "N12345", make: "Cessna", model: "172N", serial_number: "17200001")
    @engine = create_component(@a, component_type: component_type("Engine"), manufacturer: "Lycoming", model: "O-320-E2D",
                                   serial_number: "L-10000-27A")
    @grounding = @a.squawks.create!(priority: 0, issue_reported: "Left mag drop 300 RPM", component: @engine, reported_by: @pilot,
                                    notes: "Plugs cleaned, no change")
    @soon = @a.squawks.create!(priority: 2, issue_reported: "Nav light lens cracked", reported_by: @owner)
    @a.squawks.create!(priority: 1, issue_reported: "Already fixed", resolved: true, resolved_at: Time.current)
  end

  def text_of(body) = PDF::Reader.new(StringIO.new(body)).pages.map(&:text).join("\n").gsub(/\s+/, " ")

  test "a pilot prints the open squawks for a shop" do
    sign_in @pilot
    get aircraft_squawks_path(@a)
    assert_select "a[href='#{new_aircraft_squawk_print_path(@a)}']", text: "Print for shop"

    get new_aircraft_squawk_print_path(@a)
    assert_select "form[target=_blank][action='#{aircraft_squawk_print_path(@a, format: :pdf)}']"
    assert_select "input[type=checkbox][name='ids[]'][checked]", 2 # open ones only, all ticked
    assert_select "label", text: /Already fixed/, count: 0

    get aircraft_squawk_print_path(@a, format: :pdf), params: { ids: [ @grounding.id, @soon.id ], notes: "Call before any work over $500",
                                                                photos: "1", shop_space: "1" }
    assert_response :success
    assert_equal "application/pdf", response.media_type
    text = text_of(response.body)
    [ "N12345 squawks", "Cessna 172N", "S/N 17200001", "Airframe total time: 1,000.0 (tach)", "Engine: Lycoming O-320-E2D",
      "S/N L-10000-27A", "Prepared by pilot (pilot@example.com)", "Call before any work over $500", "2 open squawks",
      "1. Ground Aircraft", "Left mag drop 300 RPM", "Notes: Plugs cleaned, no change", "Reported", "by pilot",
      "2. Fix at Next Inspection", "Nav light lens cracked", "Work performed", "Initials" ].each { assert_includes text, _1 }
    assert_not_includes text, "Already fixed"
    assert_operator text.index("Left mag drop"), :<, text.index("Nav light lens") # by priority
    assert_equal "Squawks printed for a shop (2)", @a.events.last.event_name
  end

  test "only the chosen squawks print, without the shop's space if not wanted" do
    sign_in @owner
    get aircraft_squawk_print_path(@a, format: :pdf), params: { ids: [ @soon.id ], photos: "0", shop_space: "0" }
    text = text_of(response.body)
    assert_includes text, "Nav light lens cracked"
    assert_not_includes text, "Left mag drop"
    assert_not_includes text, "Work performed"

    get aircraft_squawk_print_path(@a, format: :pdf), params: { ids: [] }
    assert_redirected_to new_aircraft_squawk_print_path(@a)
  end

  test "photos are shrunk into the PDF; other files are counted" do
    jpeg = Vips::Image.black(2400, 1800).jpegsave_buffer
    @soon.attachments.attach(io: StringIO.new(jpeg), filename: "lens.jpg", content_type: "image/jpeg")
    @soon.attachments.attach(io: StringIO.new("%PDF-1.4 quote"), filename: "quote.pdf", content_type: "application/pdf")
    sign_in @owner
    get aircraft_squawk_print_path(@a, format: :pdf), params: { ids: [ @soon.id ], photos: "1" }
    reader = PDF::Reader.new(StringIO.new(response.body))
    images = reader.pages.first.xobjects.values.select { _1.hash[:Subtype] == :Image }
    assert_equal 1, images.size
    assert_operator images.first.hash[:Width], :<=, 600
    assert_includes text_of(response.body), "1 more attachment not shown"
  end

  test "no open squawks: nothing to print" do
    @a.squawks.active.each { _1.resolve! }
    sign_in @owner
    get new_aircraft_squawk_print_path(@a)
    assert_redirected_to aircraft_squawks_path(@a)
  end

  test "people without access to the aircraft can't print its squawks" do
    sign_in create_user("stranger@example.com")
    get aircraft_squawk_print_path(@a, format: :pdf), params: { ids: [ @soon.id ] }
    assert_response :not_found
  end
end
