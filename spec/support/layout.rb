# frozen_string_literal: true

# A window's layout written as the window looks: one entry per row of panes,
# each pane a letter and a width, rows stacked in height.  A letter in the same
# place in the row below is the same pane, reaching down.
#
#   [[12, "a30 b29"],    +--------------+-------------+
#    [12, "a30 c29"]]    | a            | b           |
#                        +--------------+-------------+
#                        | a            | c           |
#                        +--------------+-------------+
#
# Widths and heights are cells; a border between two panes counts as one cell
# of the window, so a row of "a30 b29" is 60 wide.
#
# Layout.read turns live panes back into the same thing, which is what makes a
# failure readable.
# Window geometry: a helper about a cell envies the cell, a grid nests its
# iterators, and an edge or an axis is a dispatch key, so the size and shape
# detectors have nothing useful to say about this class.
# :reek:BooleanParameter
# :reek:ControlParameter
# :reek:DuplicateMethodCall
# :reek:FeatureEnvy
# :reek:NestedIterators
# :reek:RepeatedConditional
# :reek:TooManyMethods
# :reek:TooManyStatements
# rubocop:disable Metrics
class Layout
  SCALE = 3

  Cell = Struct.new(:letter, :x, :y, :w, :h)

  Invalid = Class.new(StandardError)

  def self.read(window)
    cells = window.panes.map { |pane| Cell.new(pane.letter, pane.x, pane.y, pane.w, pane.h) }
    new(rows_of(cells))
  end

  # Cut the window at every pane top, so a pane that reaches down is written in
  # every row it covers.
  def self.rows_of(cells)
    bottom = cells.map { |cell| cell.y + cell.h }.max
    tops = cells.map(&:y).uniq.sort
    tops.each_with_index.map do |from, index|
      to = tops[index + 1] ? tops[index + 1] - 1 : bottom
      crossing = cells.select { |cell| cell.y <= from && cell.y + cell.h > from }.sort_by(&:x)
      [to - from, crossing.map { |cell| "#{cell.letter}#{cell.w}" }.join(" ")]
    end
  end

  def initialize(rows, columns_first: false)
    @rows = rows
    @axes = columns_first ? %i[x y] : %i[y x]
  end

  attr_reader :rows

  def width
    row = rows.first.last.split
    row.sum { |cell| width_of(cell) } + row.size - 1
  end

  def height = rows.sum(&:first) + rows.size - 1

  # Pressing a key would leave this pane where it is: it already sits on that
  # edge and spans the window, so there is nowhere to go.
  def already_there?(cell, edge)
    case edge
    when :top then cell.y.zero? && cell.w == width
    when :bottom then cell.y + cell.h == height && cell.w == width
    when :left then cell.x.zero? && cell.h == height
    when :right then cell.x + cell.w == width && cell.h == height
    end
  end

  # Every pane, with its place in the window worked out.
  def cells
    placed = []
    bands.each do |height, band|
      band.each do |letter, width, x, y|
        last = placed.reverse.find { |earlier| earlier.letter == letter }
        if last && last.y + last.h + 1 == y && last.x == x
          last.h += height + 1
        else
          placed << Cell.new(letter, x, y, width, height)
        end
      end
    end
    placed
  end

  # tmux wants "<checksum>,<tree>".  It hands the leaves to its own panes in the
  # order it walks the tree and pays no attention to the numbers written in the
  # string, so leaf_order is the order to line the window's panes up with.
  def to_layout_string
    body = node(sorted_cells, leaf_order.each_with_index.to_h { |letter, index| [letter, index] })
    "#{checksum(body)},#{body}"
  end

  def leaf_order = leaves(sorted_cells)

  # The window drawn to fit, for failure messages: a pane is a third of its
  # width, labelled with its letter and size, and a row of panes gets one line.
  def art
    drawn = rows.map { |height, line| [height, line.split.map { |name| [name, [width_of(name) / SCALE, 5].max] }] }
    lines = [rule(drawn.first.last.map(&:last))]
    drawn.each do |height, boxes|
      line = boxes.map { |name, width| "| #{name.ljust(width - 1)} " }.join
      lines << "#{height.to_s.rjust(3)} #{line}|"
      lines << rule(boxes.map(&:last))
    end
    lines.join("\n")
  end

  private

  #     +-----------+----------+
  def rule(widths) = "    +#{widths.map { |width| "-" * (width + 1) }.join("+")}+"

  def width_of(cell) = cell[/\d+/].to_i

  # One entry per row of the description, with the x and y of each pane in it.
  def bands
    y = 0
    rows.map do |height, line|
      x = 0
      band = line.split.map do |cell|
        letter, width = cell.match(/\A([a-z])(\d+)\z/).captures
        pane = [letter, width.to_i, x, y]
        x += width.to_i + 1
        pane
      end
      y += height + 1
      [height, band]
    end
  end

  # The panes as tmux walks them: top left first, then along the row.
  def sorted_cells = cells.sort_by { |cell| [cell.y, cell.x] }

  # tmux writes every cell - a pane or a split - as WxH,x,y, a split followed by
  # its children in [] for rows and {} for columns.
  def node(panes, ids)
    x, y, right, bottom = box(panes)
    cell = "#{right - x}x#{bottom - y},#{x},#{y}"
    return "#{cell},#{ids.fetch(panes.first.letter)}" if panes.size == 1

    axis, groups = cut(panes) || raise(Invalid, "no way to split #{panes.map(&:letter)}")
    open, close = axis == :y ? ["[", "]"] : ["{", "}"]
    "#{cell}#{open}#{groups.map { |group| node(group, ids) }.join(",")}#{close}"
  end

  # The panes in the order tmux walks the tree, which is the order it gives the
  # leaves to its own panes.
  def leaves(panes)
    letters = panes.map(&:letter)
    return letters if panes.size == 1

    _axis, groups = cut(panes) || raise(Invalid, "no way to split #{letters}")
    groups.flat_map { |group| leaves(group) }
  end

  def box(panes)
    [panes.map(&:x).min, panes.map(&:y).min,
     panes.map { |pane| pane.x + pane.w }.max, panes.map { |pane| pane.y + pane.h }.max]
  end

  # Panes that stop short of the next one, in rows before columns unless asked
  # for the other way round: tmux cuts a region everywhere at once, so three
  # panes stacked are one cell of three children, not two cells of two.  The two
  # orders are the two trees the same window can have - a grid cut into rows
  # first and one cut into columns first look identical from the outside.  Nil
  # when the panes all reach over each other and no cut is possible.
  def cut(panes)
    @axes.each do |axis|
      groups = []
      far = -1
      panes.sort_by { |pane| start_of(pane, axis) }.each do |pane|
        groups << [] if groups.empty? || start_of(pane, axis) > far
        groups.last << pane
        far = [far, end_of(pane, axis)].max
      end
      return [axis, groups] if groups.size > 1
    end
    nil
  end

  def start_of(pane, axis) = axis == :y ? pane.y : pane.x

  def end_of(pane, axis) = start_of(pane, axis) + (axis == :y ? pane.h : pane.w)

  # tmux's own: a 16-bit rolling sum over the text of the tree.
  def checksum(string)
    format("%04x", string.each_byte.reduce(0) { |sum, byte| ((sum >> 1) + ((sum & 1) << 15) + byte) & 0xffff })
  end
end
# rubocop:enable Metrics
