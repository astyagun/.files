# rubocop:disable Naming/FileName, RSpec/DescribeClass
# The file is named after the script it runs, and a script is not a class.
# frozen_string_literal: true

require_relative "support/matchers"
require_relative "support/tmux"

# bin/tmux-move-pane moves the current pane to an edge of the window and shares
# the space out the way Vim's Ctrl-W J/K/H/L does, or evens the panes out like
# Ctrl-W =.
#
# Layouts are written as the window looks, see spec/support/layout.rb.  The
# sizes were measured from Vim 9.1 in a window one row shorter than this one,
# and what is pinned is the rule it applies at our size: Vim's totals do not
# always divide evenly where ours do, so a lane can be a row or two bigger than
# the screen it was measured on showed.
#
# Checked against tmux 3.8 and against both awk families - GNU awk here, and
# one-true-awk, which is what macOS ships and which is stricter about -v values.

# tmux key => the edge it moves the pane to, and the axis it moves along
KEYS = {"J" => %i[bottom vertical], "K" => %i[top vertical],
        "H" => %i[left horizontal], "L" => %i[right horizontal]}.freeze

# Each layout is the window as it looks, and what its panes are called in the
# groups below.  The two sit together so that reshaping a window means the
# names of its panes are right there to be reshaped too.
LAYOUTS = {
  "one pane"                                   => {
    rows:  [[25, "a60"]],
    panes: {"a" => "the only pane"}
  },
  "two panes stacked"                          => {
    rows:  [[13, "a60"], [11, "b60"]],
    panes: {"a" => "the top row", "b" => "the bottom row"}
  },
  "two panes side by side"                     => {
    rows:  [[25, "a30 b29"]],
    panes: {"a" => "the left column", "b" => "the right column"}
  },
  "three panes stacked"                        => {
    rows:  [[9, "a60"], [7, "b60"], [7, "c60"]],
    panes: {"a" => "the top row", "b" => "the middle row", "c" => "the bottom row"}
  },
  "three panes in a row"                       => {
    rows:  [[25, "a20 b19 c19"]],
    panes: {"a" => "the left column", "b" => "the middle column", "c" => "the right column"}
  },
  "rows of 18, 3 and 2"                        => {
    rows:  [[18, "a60"], [3, "b60"], [2, "c60"]],
    panes: {"a" => "the tall top row", "b" => "the thin row below it", "c" => "the thin bottom row"}
  },
  "a 2x2 grid"                                 => {
    rows:  [[12, "a30 b29"], [12, "c30 d29"]],
    panes: {"a" => "the top left", "b" => "the top right", "c" => "the bottom left", "d" => "the bottom right"}
  },
  "a 2x2 grid with a short top row"            => {
    rows:  [[4, "a30 b29"], [20, "c30 d29"]],
    panes: {"a" => "the short top left", "b" => "the short top right",
            "c" => "the tall bottom left", "d" => "the tall bottom right"}
  },
  "a tall pane on the left, two on the right"  => {
    rows:  [[12, "a30 b29"], [12, "a30 c29"]],
    panes: {"a" => "the tall pane on the left", "b" => "the top right", "c" => "the bottom right"}
  },
  "two on the left, tall pane on the right"    => {
    rows:  [[12, "a29 b30"], [12, "c29 b30"]],
    panes: {"a" => "the top left", "b" => "the tall pane on the right", "c" => "the bottom left"}
  },
  "three columns, the middle one split in two" => {
    rows:  [[12, "a15 b14 c29"], [12, "a15 d14 c29"]],
    panes: {"a" => "the left column", "b" => "the top of the middle column",
            "c" => "the right column", "d" => "the bottom of the middle column"}
  },
  "four panes stacked"                         => {
    rows:  [[10, "a60"], [5, "b60"], [4, "c60"], [3, "d60"]],
    panes: {"a" => "the top row", "b" => "the second row", "c" => "the third row", "d" => "the bottom row"}
  },
  "three on top, one below"                    => {
    rows:  [[12, "a20 b19 c19"], [12, "d60"]],
    panes: {"a" => "the top left", "b" => "the top middle", "c" => "the top right", "d" => "the row below"}
  },
  "six in a grid"                              => {
    rows:  [[6, "a30 b29"], [5, "a30 c29"], [6, "d30 e29"], [5, "f30 e29"]],
    panes: {"a" => "the left over the top two rows", "b" => "the top right", "c" => "the right of the second row",
            "d" => "the left of the third row", "e" => "the right over the bottom two rows",
            "f" => "the bottom left"}
  },
  "a tall pane beside a corner split in two"   => {
    rows:  [[12, "a30 b29"], [12, "a30 c14 d14"]],
    panes: {"a" => "the tall pane on the left", "b" => "the top right",
            "c" => "the bottom right, left of the pair", "d" => "the bottom right, right of the pair"}
  }
}.freeze

# A window whose panes already reach over each other is a nested tree, and a
# move across it is off; the last group checks those instead of this one.
NESTED = {"six in a grid" => %w[H L]}.freeze

# Every pane move to check, grouped window, then key, then pane.  Worked out
# here, where it is plain Ruby, so the groups below only loop.  A pane with
# nowhere to go is listed apart from the ones that move.
MOVES = LAYOUTS.map do |name, window|
  shape = Layout.new(window[:rows])
  keys = (KEYS.keys - NESTED.fetch(name, [])).map do |key|
    edge = KEYS.fetch(key).first
    moving, staying = shape.cells.partition { |cell| !shape.already_there?(cell, edge) }
    {key: key, moving: moving.map(&:letter), staying: staying.map(&:letter)}
  end
  {name: name, keys: keys}
end.freeze

RSpec.describe "bin/tmux-move-pane" do
  # The thing under test: every window below is one this script has edited.
  subject(:script) { File.expand_path("../bin/tmux-move-pane", __dir__) }

  # The windows an example opened, closed when it ends.
  let(:open_windows) { [] }

  after { open_windows.each(&:close) }

  # :reek:BooleanParameter
  def opened(description, columns_first: false)
    Window.open(description, columns_first:).tap { |window| open_windows << window }
  end

  # A label for a pane that no longer exists, or one the layout grew without,
  # would otherwise only show up as a missing group or a stale name.
  it "names every pane of every layout" do
    LAYOUTS.each_value do |layout|
      expect(Layout.new(layout[:rows]).cells.map(&:letter).sort).to eq layout[:panes].keys.sort
    end
  end

  describe "the window" do
    subject(:window) { opened(layout, columns_first: columns_first).select(pane).press(key, script) }

    let(:layout) { LAYOUTS.fetch(name)[:rows] }
    let(:columns_first) { false }

    # A window, then a key, then the pane that was selected.
    # rubocop:disable RSpec/NestedGroups
    example_group "moving a pane to an edge" do
      MOVES.each do |layout_case|
        context "when the window is #{layout_case[:name]}" do
          let(:name) { layout_case[:name] }

          layout_case[:keys].each do |key_case|
            context "and Ctrl-W #{key_case[:key]} is pressed" do
              let(:key) { key_case[:key] }
              let(:edge) { KEYS.fetch(key).first }
              let(:axis) { KEYS.fetch(key).last }

              key_case[:moving].each do |letter|
                context "and the pane is #{letter}, #{LAYOUTS.fetch(layout_case[:name])[:panes].fetch(letter)}" do
                  let(:pane) { letter }

                  # One promise about a move, told in four checks: the pane lands
                  # on the edge and spans it, nothing is left a cell wide, the
                  # moved pane takes no more than its share, and pressing the key
                  # again changes nothing.
                  # rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations
                  it "moves to the #{KEYS.fetch(key_case[:key]).first} edge and shares the space out" do
                    now = window.pane(pane)
                    expect(window).to have_pane(now).on_the(edge).spanning_the_window.holding_the_focus
                    expect(window).to have_no_sliver_panes
                    expect(window).to take_no_more_than_an_equal_share(now, axis)

                    before = window.art
                    expect(window.press(key, script).art).to eq(before),
                                                             "pane #{pane} + #{key} moved twice:\n#{window.art}"
                  end
                  # rubocop:enable RSpec/ExampleLength, RSpec/MultipleExpectations
                end
              end

              # A pane with nowhere to go leaves the window exactly as it was, so
              # this one looks at the window before the key is pressed.
              key_case[:staying].each do |letter|
                context "and the pane is #{letter}, #{LAYOUTS.fetch(layout_case[:name])[:panes].fetch(letter)}" do
                  let(:pane) { letter }

                  it "moves to the #{KEYS.fetch(key_case[:key]).first} edge and leaves the window alone" do
                    untouched = opened(layout).select(pane)
                    before = Layout.read(untouched).rows
                    expect(untouched.press(key, script)).to have_layout(before)
                  end
                end
              end
            end
          end
        end
      end
    end
    # rubocop:enable RSpec/NestedGroups

    example_group "the sizes, measured against Vim 9.1" do
      context "when the tall top row of an 18, 3 and 2 window is moved down with Ctrl-W J" do
        let(:name) { "rows of 18, 3 and 2" }
        let(:pane) { "a" }
        let(:key) { "J" }

        it { is_expected.to have_layout([[8, "b60"], [7, "c60"], [8, "a60"]]) }
      end

      context "when the top left of a 2x2 grid is moved down with Ctrl-W J" do
        let(:name) { "a 2x2 grid" }
        let(:pane) { "a" }
        let(:key) { "J" }

        it { is_expected.to have_layout([[8, "b60"], [7, "c30 d29"], [8, "a60"]]) }
      end

      context "when the top left of a 2x2 grid is moved up with Ctrl-W K" do
        let(:name) { "a 2x2 grid" }
        let(:pane) { "a" }
        let(:key) { "K" }

        it { is_expected.to have_layout([[8, "a60"], [8, "b60"], [7, "c30 d29"]]) }
      end

      context "when the top of the middle column is moved down with Ctrl-W J" do
        let(:name) { "three columns, the middle one split in two" }
        let(:pane) { "b" }
        let(:key) { "J" }

        it { is_expected.to have_layout([[12, "a15 d14 c29"], [12, "b60"]]) }
      end

      context "when the thin bottom row of an 18, 3 and 2 window is moved up with Ctrl-W K" do
        let(:name) { "rows of 18, 3 and 2" }
        let(:pane) { "c" }
        let(:key) { "K" }

        it { is_expected.to have_layout([[8, "c60"], [8, "a60"], [7, "b60"]]) }
      end

      context "when the top right of a tall pane and two is moved down with Ctrl-W J" do
        let(:name) { "a tall pane on the left, two on the right" }
        let(:pane) { "b" }
        let(:key) { "J" }

        it { is_expected.to have_layout([[12, "a30 c29"], [12, "b60"]]) }
      end

      context "when the top row of four stacked is moved down with Ctrl-W J" do
        let(:name) { "four panes stacked" }
        let(:pane) { "a" }
        let(:key) { "J" }

        it { is_expected.to have_layout([[6, "b60"], [5, "c60"], [5, "d60"], [6, "a60"]]) }
      end

      context "when the top left of a 2x2 grid is moved left with Ctrl-W H" do
        let(:name) { "a 2x2 grid" }
        let(:pane) { "a" }
        let(:key) { "H" }

        it { is_expected.to have_layout([[12, "a20 b39"], [12, "a20 c19 d19"]]) }
      end

      # Four windows that end as three columns of 19, 19 and 20: Vim gives the
      # moved pane the odd cell, and where the panes are siblings the script
      # lands on the same numbers.
      context "when the middle of three in a row is moved right with Ctrl-W L" do
        let(:name) { "three panes in a row" }
        let(:pane) { "b" }
        let(:key) { "L" }

        it { is_expected.to have_layout([[25, "a19 c19 b20"]]) }
      end

      context "when the middle of three in a row is moved left with Ctrl-W H" do
        let(:name) { "three panes in a row" }
        let(:pane) { "b" }
        let(:key) { "H" }

        it { is_expected.to have_layout([[25, "b20 a19 c19"]]) }
      end

      # Vim rebuilds these two into columns; the script only moves borders, and
      # still comes out with the same widths.
      context "when the top right of a tall pane and two is moved right with Ctrl-W L" do
        let(:name) { "a tall pane on the left, two on the right" }
        let(:pane) { "b" }
        let(:key) { "L" }

        it { is_expected.to have_layout([[25, "a19 c19 b20"]]) }
      end

      context "when the top left of two and a tall pane is moved right with Ctrl-W L" do
        let(:name) { "two on the left, tall pane on the right" }
        let(:pane) { "a" }
        let(:key) { "L" }

        it { is_expected.to have_layout([[25, "c19 b19 a20"]]) }
      end

      # Two windows the move leaves nested: the pane that was moved takes the
      # share Vim gives it, but a row inside the region keeps what join-pane
      # left it, because the boundary between its panes belongs to a pane the
      # move cannot reach.  Vim evens those rows.
      context "when the top left of a 2x2 grid is moved right with Ctrl-W L" do
        before { pending "the row inside the region is left uneven" }

        let(:name) { "a 2x2 grid" }
        let(:pane) { "a" }
        let(:key) { "L" }

        it { is_expected.to have_layout([[12, "b39 a20"], [12, "c19 d19 a20"]]) }
      end

      context "when the right of three over one row is moved right with Ctrl-W L" do
        before { pending "the row inside the region is left uneven" }

        let(:name) { "three on top, one below" }
        let(:pane) { "c" }
        let(:key) { "L" }

        it { is_expected.to have_layout([[12, "a19 b19 c20"], [12, "d39 c20"]]) }
      end
    end

    # A tall pane on the left, its right column split into a row of three over
    # one pane.  The row the middle of the three leaves is 39 columns, not 60.
    context "when the middle of three is moved out of a row that does not span the window" do
      let(:layout) { [[12, "a20 b12 c12 d13"], [12, "a20 e39"]] }
      let(:pane) { "c" }
      let(:key) { "J" }

      it { is_expected.to have_layout([[7, "a20 b19 d19"], [8, "a20 e39"], [8, "c60"]]) }
    end

    # A grid built out of the other tree: the same pixels as a grid cut into
    # rows first, a different layout tree.  Here a resize along the top row moves
    # a column boundary and drags the panes below along, squeezing the last
    # column to a cell, so the row is left as join-pane left it.
    context "when the top-left pane is moved out of a row whose columns run past it" do
      let(:layout) { [[12, "a20 c19 e19"], [12, "b20 d19 f19"]] }
      let(:columns_first) { true }
      let(:pane) { "a" }
      let(:key) { "J" }

      it { is_expected.to have_layout([[7, "b20 c19 e19"], [8, "b20 d19 f19"], [8, "a60"]]) }
    end

    context "when Ctrl-W = is pressed on the first pane" do
      let(:pane) { "a" }
      let(:key) { "=" }

      context "and the window is a 2x2 grid with a short top row" do
        let(:name) { "a 2x2 grid with a short top row" }

        it { is_expected.to have_layout([[12, "a29 b30"], [12, "c29 d30"]]) }
      end

      context "and the window is rows of 18, 3 and 2" do
        let(:name) { "rows of 18, 3 and 2" }

        it { is_expected.to have_layout([[7, "a60"], [7, "b60"], [9, "c60"]]) }
      end

      context "and the window is three columns, the middle one split in two" do
        let(:name) { "three columns, the middle one split in two" }

        it { is_expected.to have_layout([[12, "a19 b19 c20"], [12, "a19 d19 c20"]]) }
      end

      context "and the window is six in a grid, whose rows are out of reach" do
        let(:name) { "six in a grid" }

        it { is_expected.to have_layout([[6, "a29 b30"], [5, "a29 c30"], [6, "d29 e30"], [5, "f29 e30"]]) }
      end

      context "and the window is already even" do
        let(:name) { "three panes in a row" }

        it "changes nothing when pressed again" do
          was = Layout.read(window).rows
          expect(window.press("=", script)).to have_layout(was)
        end
      end
    end

    # A nested tree: the move lands and the moved pane takes Vim's share, but a
    # row inside the region keeps what join-pane left it, and can be left a cell
    # wide.
    example_group "moves in a nested window, known to be off" do
      context "when the lanes are not siblings" do
        before { pending "resize-pane cannot reach the boundaries of a nested tree" }

        [%w[a H], %w[a L], %w[e H], %w[e L]].each do |letter, move|
          context "and #{LAYOUTS.dig("six in a grid", :panes, letter)} is moved with Ctrl-W #{move}" do
            let(:name) { "six in a grid" }
            let(:pane) { letter }
            let(:key) { move }

            it { is_expected.to have_no_sliver_panes }
          end
        end
      end

      context "when the left over the top two rows of six in a grid is moved with Ctrl-W H" do
        let(:name) { "six in a grid" }
        let(:pane) { "a" }
        let(:key) { "H" }

        it "leaves a cell that Ctrl-W = clears" do
          expect(window.press("=", script)).to have_no_sliver_panes
        end
      end
    end
  end
end

# rubocop:enable Naming/FileName, RSpec/DescribeClass
