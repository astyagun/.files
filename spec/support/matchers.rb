# frozen_string_literal: true

require_relative "layout"

# A pane of one cell is what a resize that went to the wrong boundary leaves
# behind.
RSpec::Matchers.define :have_no_sliver_panes do
  match do |window|
    @slivers = window.panes.reject { |p| p.w > 1 && p.h > 1 }
    @slivers.empty?
  end

  failure_message do |window|
    "expected no pane of one cell, got #{@slivers.map(&:letter).join(", ")}:\n#{window.art}"
  end
end

RSpec::Matchers.define :have_pane do |pane|
  chain(:on_the) { |edge| @edge = edge }
  chain(:spanning_the_window) { @span = true }
  chain(:holding_the_focus) { @focus = true }

  match do
    pane &&
      (@edge.nil? || pane.at?(@edge)) &&
      (@span.nil? || pane.spans_the_window?(@edge)) &&
      (@focus.nil? || pane.active?)
  end

  failure_message do |window|
    wanted = [("on the #{@edge} edge" if @edge), ("spanning the window" if @span), ("holding the focus" if @focus)]
      .compact.join(", ")
    "expected pane #{pane} to be #{wanted}, got:\n#{window.art}"
  end
end

# The pane you move must not swallow more of the window than the panes that
# stayed.
RSpec::Matchers.define :take_no_more_than_an_equal_share do |pane, axis|
  match do |window|
    @lanes = window.panes.map { |p| axis == :vertical ? p.y : p.x }.uniq.size
    usable = (axis == :vertical ? window.height : window.width) - @lanes + 1
    @share = (usable + @lanes - 1) / @lanes
    @taken = pane.along(axis)
    @taken <= @share
  end

  failure_message do |window|
    "expected pane #{pane.letter} to take no more than #{@share} of the " \
      "#{axis == :vertical ? "height" : "width"} across #{@lanes} lanes, it takes #{@taken}:\n#{window.art}"
  end
end

RSpec::Matchers.define :have_layout do |expected|
  match do |window|
    @actual = Layout.read(window).rows
    @actual == expected
  end

  failure_message do
    "expected the window to be:\n#{Layout.new(expected).art}\nand got:\n#{Layout.new(@actual).art}"
  end
end
