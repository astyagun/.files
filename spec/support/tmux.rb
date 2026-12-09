# frozen_string_literal: true

require "open3"
require "tmpdir"
require "fileutils"
require_relative "layout"

# tmux commands - the ones bin/tmux-move-pane runs included - go to a private
# server, so a spec run never disturbs the session it was started from.
module Tmux
  # A socket path has to fit in about 100 characters, and $TMPDIR on macOS is
  # already 60 of them, so the server lives under /tmp with a short name.
  SOCKET_DIR = Dir.mktmpdir("mtp", "/tmp")

  module_function

  def environment = ENV.to_h.merge("TMUX" => nil, "TMUX_TMPDIR" => SOCKET_DIR)

  # -f keeps the server from reading ~/.tmux.conf: the sizes the specs assert
  # are tmux's own, not whatever a personal config makes of them.
  def run(*) = Open3.capture3(environment, "tmux", "-f", "/dev/null", *)

  def stop
    run("kill-server")
    FileUtils.remove_entry(SOCKET_DIR)
  end
end

# A tmux window to run the script against, described as a Layout.
#
# It is a thin shell over one tmux session: the geometry detectors below see a
# pane's edge or axis as a flag to remove and a session as state a constructor
# should own.
# :reek:BooleanParameter
# :reek:ControlParameter
# :reek:DuplicateMethodCall
# :reek:InstanceVariableAssumption
# :reek:NestedIterators
# :reek:TooManyInstanceVariables
# :reek:TooManyMethods
# :reek:TooManyStatements
# rubocop:disable Metrics
class Window
  WIDTH = 60
  HEIGHT = 25
  KEYS = {"J" => "down", "K" => "up", "H" => "left", "L" => "right", "=" => "equal"}.freeze
  FORMAT = "\#{pane_id} \#{pane_left} \#{pane_top} \#{pane_width} \#{pane_height} \#{pane_active} " \
           "\#{pane_at_top} \#{pane_at_bottom} \#{pane_at_left} \#{pane_at_right}"

  Pane = Struct.new(:id, :letter, :x, :y, :w, :h, :active, :at_top, :at_bottom, :at_left, :at_right) do
    def to_s = "#{letter} #{w}x#{h}@#{x},#{y}"

    def active? = active == "1"

    def at?(edge) = public_send(:"at_#{edge}") == "1"

    # A pane on the top or bottom edge has to span the width, one on the left or
    # the right the height.
    def spans_the_window?(edge) = %i[top bottom].include?(edge) ? w == Window::WIDTH : h == Window::HEIGHT

    def along(axis) = axis == :vertical ? h : w
  end

  # A window from a layout description.  columns_first builds the same window
  # out of the other tree: the pixels match, the layout tree does not.
  def self.open(description, columns_first: false) = new(description, columns_first:).open

  def initialize(description, columns_first: false)
    @description = description
    @columns_first = columns_first
  end

  def open
    # One tmux call for the whole window: a session, one split per extra pane,
    # and the layout.  Alternating the direction of the splits keeps tmux from
    # running out of room before all the panes exist.
    commands = ["new-session", "-d", "-P", "-F", "\#{session_id} \#{pane_id}", "-x", WIDTH.to_s, "-y", HEIGHT.to_s]
    (layout.cells.size - 1).times { |index| commands += [";", "split-window", index.even? ? "-v" : "-h"] }
    @session, = tmux(*commands, ";", "select-layout", layout.to_layout_string).split
    order = tmux("list-panes", "-t", @session, "-F", "\#{pane_id}").lines.map { |line| line.delete("%").to_i }
    @letters = layout.leaf_order.each_with_index.to_h { |letter, place| [letter, order[place]] }
    self
  end

  def close = tmux("kill-session", "-t", @session)

  def layout = @layout ||= Layout.new(@description, columns_first: @columns_first)

  def width = WIDTH

  def height = HEIGHT

  # The pane a letter stands for, before or after the window changed.
  def pane(letter) = panes.find { |found| found.letter == letter }

  # The panes as they are now, until the window is touched again.
  def panes
    @panes ||= read_panes.sort_by { |pane| [pane.y, pane.x] }
  end

  def select(letter)
    @panes = nil
    tmux("select-pane", "-t", id_of(letter))
    self
  end

  # What the tmux key runs, which the spec hands over: which script a key is
  # bound to is the spec's business, not this file's.
  def press(key, script)
    argument = KEYS.fetch(key)
    _out, err, status = Open3.capture3(Tmux.environment, script, argument)
    raise "#{script} #{argument}: #{err}" unless status.success? && err.empty?

    @panes = nil
    self
  end

  def art = Layout.read(self).art

  def tmux(*args)
    out, err, status = Tmux.run(*args)
    raise "tmux #{args.join(" ")}: #{err}" unless status.success?

    out
  end

  private

  def read_panes
    tmux("list-panes", "-t", @session, "-F", FORMAT).lines.map { |line| read(line) }
  end

  def id_of(letter) = "%#{@letters.fetch(letter)}"

  def read(line)
    id, *rest = line.split
    Pane.new(id, @letters.key(id.delete("%").to_i),
             *rest.map.with_index { |value, place| place < 4 ? value.to_i : value })
  end
end
# rubocop:enable Metrics

# The server this file starts is shared by the whole run; RSpec only honours
# after(:suite) on its configuration object, so the hook lives here.
RSpec.configure { |config| config.after(:suite) { Tmux.stop } }
