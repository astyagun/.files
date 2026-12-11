# frozen_string_literal: true

require "json"
require "open3"
require "shellwords"
require "tmpdir"
require "zlib"

# Drives the real bin/mdb-* scripts against a throwaway catalog and marks
# database; MDB_DB and MDB_MARKS are the seam every mdb script honours.
module Mdb # rubocop:disable Metrics/ModuleLength
  BIN = File.expand_path("../../bin", __dir__)
  CATALOG_SQL = File.expand_path("../fixtures/mdb-catalog.sql", __dir__)

  # Shapes borrowed from aruba's command matchers (the gem itself is not
  # wanted): output is ANSI-stripped before matching, and failures quote the
  # command line plus stderr.
  Result = Struct.new(:exit, :out, :err, :cmd) do
    def output = @output ||= strip_ansi(out).chomp
    # unstripped: for contracts ABOUT escape bytes
    def raw_output = out
    def stderr_output = @stderr_output ||= strip_ansi(err).chomp

    # Piped mdb output is JSONL, one object per line.
    def json = out.each_line.map { |line| JSON.parse(line) }
    def tconsts = json.map { |row| row.fetch("tconst") }

    private

    def strip_ansi(text) = text.gsub(/\e\[[\d;]*m/, "")
  end

  RSpec.configure do |config|
    config.include self
    config.around do |example|
      Dir.mktmpdir("mdb-spec") do |dir|
        @mdb_dir = dir
        _, err, status = Open3.capture3("sqlite3", catalog_path, stdin_data: File.read(CATALOG_SQL))
        raise "fixture catalog failed: #{err}" unless status.success?

        example.run
      end
    end
  end

  attr_reader :mdb_dir

  def catalog_path = File.join(mdb_dir, "catalog.sqlite")
  def marks_path = File.join(mdb_dir, "marks.sqlite")

  # args stays named: it feeds the Result's failure description.
  # rubocop:disable Style/ArgumentsForwarding
  def mdb_run(script, *args, stdin: nil, env: {})
    overrides = {"MDB_DB" => catalog_path, "MDB_MARKS" => marks_path}.merge(env)
    out, err, status = Open3.capture3(overrides, File.join(BIN, script), *args, stdin_data: stdin.to_s)
    # the scripts speak UTF-8; the default external encoding here may not
    Result.new(status.exitstatus, out.force_encoding("UTF-8"), err.force_encoding("UTF-8"), [script, *args].shelljoin)
  end
  # rubocop:enable Style/ArgumentsForwarding

  # seasons of a stored mark (nil when absent or NULL).
  def marks_seasons(tconst)
    v = sqlite_query(marks_path, "SELECT seasons FROM marks WHERE tconst = '#{tconst}';")
    v.empty? ? nil : v.to_i
  end

  # [status, reason] of a stored mark, nil when the title carries none.
  def marks_row(tconst)
    row = sqlite_query(marks_path,
                       "SELECT status || '|' || IFNULL(reason, '<nil>') FROM marks WHERE tconst = '#{tconst}';")
    return nil if row.empty?

    status, reason = row.split("|", 2)
    [status, reason == "<nil>" ? nil : reason]
  end

  def write_feed(*tconsts)
    write_file("feed.tsv", "#{tconsts.join("\n")}\n")
  end

  def write_file(name, content)
    path = File.join(mdb_dir, name)
    File.write(path, content)
    path
  end

  def write_gz(path, lines)
    Zlib::GzipWriter.open(path) { |gz| gz.write("#{lines.join("\n")}\n") }
    path
  end

  # Offline seams: scripts reach the world through curl and macOS `open`;
  # a stub earlier on PATH answers instead.
  def stub_bin(name, body)
    dir = File.join(mdb_dir, "stub-bin")
    Dir.mkdir(dir) unless Dir.exist?(dir)
    path = File.join(dir, name)
    File.write(path, "#!/usr/bin/env bash\n#{body}\n")
    File.chmod(0o755, path)
    path
  end

  def stubbed_path = "#{File.join(mdb_dir, "stub-bin")}:#{system_path}"

  # System dirs plus wherever the harness's own PATH keeps bash and jq —
  # brew, macports and nix all install to different prefixes, and guessing
  # them broke on macOS. Deliberately NOT the whole PATH: the 127 test
  # needs an environment where fzf is absent.
  def find_bin(tool)
    ENV.fetch("PATH").split(":")
      .map { |dir| File.join(dir, tool) }
      .find { |path| File.executable?(path) && !File.directory?(path) }
  end

  def system_path
    @system_path ||= begin
      dirs = ["/usr/bin", "/bin"]
      %w[bash jq].each do |tool|
        found = find_bin(tool)
        dirs.unshift(File.dirname(found)) if found
      end
      dirs.uniq.join(":")
    end
  end

  # entries: [tconst, status, reason, seasons]
  def write_buffer(*entries)
    path = File.join(mdb_dir, "buffer")
    File.write(path, "#{entries.map { |row| row.join("\x1f") }.join("\n")}\n")
    path
  end

  # A minimal IMDb dump trio, as mdb-fetch would have stored it.
  # A temp dir a killed mdb-import run left behind, aged by hours.
  def orphan_tmp(dir, name, hours:)
    path = File.join(dir, "mdb-import.#{name}")
    Dir.mkdir(path)
    t = Time.now - (hours * 3600)
    File.utime(t, t, path)
    path
  end

  def write_dump_set(dir) # rubocop:disable Metrics/MethodLength
    Dir.mkdir(dir)
    write_gz(File.join(dir, "title.basics.tsv.gz"), [
      "tconst\ttitleType\tprimaryTitle\toriginalTitle\tisAdult\tstartYear\tendYear\truntimeMinutes\tgenres",
      "tt0001\tmovie\tThe Thing\tThe Thing\t0\t1982\t\\N\t109\tHorror,Sci-Fi",
      "tt0002\ttvSeries\tSeverance\tSeverance\t0\t2022\t\\N\t45\tSci-Fi,Drama"
    ])
    write_gz(File.join(dir, "title.ratings.tsv.gz"), [
      "tconst\taverageRating\tnumVotes",
      "tt0001\t7.8\t120000",
      "tt0002\t8.7\t200000"
    ])
    write_gz(File.join(dir, "title.episode.tsv.gz"), %W[
      tconst\tparentTconst\tseasonNumber\tepisodeNumber
      tt1001\ttt0002\t1\t1
      tt1002\ttt0002\t1\t2
    ])
  end

  def sqlite_query(db, sql)
    out, = Open3.capture3("sqlite3", "-list", db, sql)
    out.strip
  end
end

# The four aruba-shaped matchers that earn their keep; substring checks stay
# with RSpec's own `include`, which already takes several.
RSpec::Matchers.define :have_exit_status do |expected|
  match { |result| values_match?(expected, result.exit) }
  failure_message do |result|
    "expected `#{result.cmd}` to exit #{description_of expected}, got #{result.exit}\nstderr: #{result.err}"
  end
end

RSpec::Matchers.define :have_output do |expected|
  # Strings compare chomped on both sides, so heredoc goldens need no care
  # about the final newline (aruba chomps the same way).
  match do |result|
    if expected.nil?
      !result.output.empty?
    else
      values_match?(expected.is_a?(String) ? expected.chomp : expected, result.output)
    end
  end
  failure_message do |result|
    "expected `#{result.cmd}` to have output #{description_of expected}, but was:\n#{result.output}"
  end
end

RSpec::Matchers.define :have_output_on_stderr do |expected|
  match do |result|
    if expected.nil?
      !result.stderr_output.empty?
    else
      values_match?(expected.is_a?(String) ? expected.chomp : expected, result.stderr_output)
    end
  end
  failure_message do |result|
    "expected `#{result.cmd}` to have stderr #{description_of expected}, but was:\n#{result.stderr_output}"
  end
end
