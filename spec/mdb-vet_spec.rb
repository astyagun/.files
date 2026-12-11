# frozen_string_literal: true

require "support/mdb"

RSpec.describe "bin/mdb-vet" do
  describe "--render" do
    subject(:render) { mdb_run("mdb-vet", "--render", env: render_env) }

    let(:render_env) do
      {"MDB_VET_FEED" => feed, "MDB_VET_BUFFER" => buffer, "FZF_COLUMNS" => "100", "MDB_VET_STRIPED" => "1"}
    end
    let(:feed) { write_feed("tt0087803", "tt1111111") }
    let(:buffer) { "" }

    let(:items) { render.output.split("\0").reject(&:empty?).map(&:rstrip) }

    it "renders one item per feed title, in feed order" do
      expect(items.size).to eq 2
    end

    it "renders The Thing's row" do
      expect(items.first).to start_with("  \x1ftt0087803\x1f   m   The Thing")
        .and(include("Horror, Sci-Fi", "1982", "120000", "7.8", "[ ]"))
    end

    it "renders Severance's row" do
      expect(items.last).to start_with("  \x1ftt1111111\x1f   tv  Severance")
        .and(include("Sci-Fi, Drama", "2x(11..12)", "2022-2025", "200000", "8.7", "[ ]"))
    end

    it "keeps every item the same width" do
      expect(items.map(&:length).uniq.size).to eq 1
    end

    context "when the catalog marks a title" do
      before { mdb_run("mdb-mark", "tt0087803", "seen") }

      it "shows the seen mark" do
        expect(render.output.each_line.first).to include("The Thing", "[s]")
      end
    end

    context "when the buffer holds a watching mark with a season count" do
      let(:buffer) { write_buffer(["tt1111111", "watching", "", "2"]) }

      it "shows the count right away, before any commit" do
        item = render.output.split("\0").last
        expect(item.each_line.first).to include("Severance", "[w2]")
      end
    end

    context "when the buffer un-marks a marked title" do
      let(:buffer) { write_buffer(["tt0087803", "u", ""]) }

      before { mdb_run("mdb-mark", "tt0087803", "seen") }

      it "shows the empty box again" do
        expect(render.output.each_line.first).to include("The Thing", "[ ]")
      end
    end

    context "when the feed names a title the catalog lacks" do
      let(:feed) { write_feed("tt9999999", "tt0087803") }

      it "drops the unknown title" do
        expect(render.output.split("\0").count { |element| !element.empty? }).to eq 1
      end
    end

    context "when the feed holds a line without a tconst" do
      let(:feed) { write_file("bad.tsv", "not-a-tconst\tpayload\n") }

      it { is_expected.to have_exit_status(65) }
    end

    context "when the feed's last line has no newline" do
      let(:feed) { write_file("feed.tsv", "tt0087803\tpayload") }

      it "still renders that line" do
        expect(render.output.split("\0").count { |element| !element.empty? }).to eq 1
      end
    end

    context "when the feed has CRLF line endings" do
      let(:feed) { write_file("feed.tsv", "tt0087803\tpayload\r\ntt1111111\tpayload\r\n") }

      it "renders both lines" do
        expect(render.output.split("\0").count { |element| !element.empty? }).to eq 2
      end
    end

    # IMDb genre names are single tokens, so a cut may only land between them.
    context "when a title's genres overflow the column" do
      let(:feed) { write_feed("tt0066921") }

      before do
        sqlite_query(catalog_path, <<~SQL)
          INSERT INTO titles VALUES ('tt0066921','movie','Once Upon a Time in the West','x',0,1968,NULL,165,8.6,200000);
          INSERT INTO genres_titles VALUES
            ((SELECT id FROM genres WHERE name='Western'),'tt0066921'),
            ((SELECT id FROM genres WHERE name='Action'),'tt0066921'),
            ((SELECT id FROM genres WHERE name='Mystery'),'tt0066921'),
            ((SELECT id FROM genres WHERE name='Thriller'),'tt0066921');
        SQL
      end

      it "keeps the genres that fit whole" do
        expect(render.output.each_line.first).to include("Western, Action")
      end

      it "leaves no dangling comma" do
        expect(render.output.each_line.first).not_to include("Action,")
      end

      it "drops what does not fit whole" do
        expect(render.output.each_line.first).not_to include("Mystery")
      end
    end

    # macOS ships bash 3.2 and a launcher's PATH decides which bash the
    # shebang finds; render must not lean on bash 4+.
    context "when the feed carries payload" do
      let(:feed) { write_file("payload-feed.tsv", "tt0087803\tseeds: 23 · 12.4GB\ntt1111111\n") }

      context "when the payload is longer than the row" do
        let(:feed) { write_file("long-feed.tsv", "tt0087803\t#{"x" * 200}\n") }

        it "truncates it to line 1's width" do
          lines = render.output.split("\0").reject(&:empty?).flat_map(&:lines)
          lines = lines.map { |l| l.chomp.gsub(/\e\[[0-9;]*m/, "").tr("\x1f", "") }
          expect([lines.size, lines.map(&:length).uniq.size]).to eq [2, 1]
        end
      end

      it "keeps the payload on the same item" do
        expect(render.output.split("\0").reject(&:empty?).first.lines.size).to eq 2
      end

      it "renders the payload verbatim on line 2" do
        expect(render.output.split("\0").reject(&:empty?).first.lines.last).to include("seeds: 23 · 12.4GB")
      end

      # regression: fzf parses ANSI only on an item's FIRST line; escapes on
      # the payload line arrive at the screen as literal text ("[2m")
      it "keeps the payload line free of escape bytes" do
        item = render.raw_output.split("\0").reject(&:empty?).first
        expect(item.lines.last).not_to include("\e")
      end

      context "when the payload is JSON" do
        let(:feed) { write_file("json-feed.tsv", "tt0087803\t{\"num_votes\":120000,\"runtime_minutes\":109}\n") }

        it "renders the extra as key=value" do
          expect(render.output.lines.last).to include("runtime_minutes=109") # num_votes is consumed by line 1
        end

        it "leaves no JSON punctuation behind" do
          expect(render.output.lines.last).not_to match(/[{}"]/)
        end
      end

      context "when the JSON payload has nested values" do
        let(:feed) { write_file("json-feed.tsv", "tt0087803\t{\"genres\":[\"Horror\"],\"torrent\":{\"seeds\":23}}\n") }

        it "renders nested extras compact" do
          expect(render.output.lines.last).to include(%(torrent={"seeds":23}))
        end

        it "leaves line-1 fields off the payload line" do
          expect(render.output.lines.last).not_to include("genres") # consumed by line 1
        end
      end

      it "leaves a payload-less item one line" do
        expect(render.output.split("\0").reject(&:empty?).last.lines.size).to eq 1
      end
    end

    context "with a series that ended the year it started" do
      let(:feed) { write_feed("tt0005") }

      before do
        system("sqlite3", catalog_path,
               "INSERT INTO titles VALUES('tt0005','tvSeries','Short Lived','Short Lived',0,2002,2002,NULL,6.0,100);",
               exception: true)
      end

      it "prints the year once" do
        expect(render.output).to include("2002 ")
      end

      it "leaves no degenerate range behind" do
        expect(render.output).not_to include("2002-")
      end
    end

    context "when the stats range is at its widest" do
      it "shows it in full, parens and all — the column grew to fit" do
        line = render.raw_output.split("\0").find { |entry| entry.include?("tt1111111") }
        expect(line).to include "2x(11..12)"
      end
    end

    context "with only the system tools on PATH" do
      let(:render_env) { super().merge("PATH" => "/usr/bin:/bin") }

      it { is_expected.to have_exit_status(0) }
    end

    context "when the buffer path names no file" do
      let(:buffer) { File.join(mdb_dir, "gone") }

      it { is_expected.to have_exit_status(1) }
    end

    # the marker bar: one color per status; interested rides the fzf theme's
    # marker color (FZF_DEFAULT_OPTS is the theme, last --color wins)
    # narrow splits must never lose rating/mark to fzf's ellipsis — expendable
    # columns go first: votes, then the whole genre column
    example_group "on narrow screens" do
      context "with 92 columns" do
        let(:render_env) { super().merge("FZF_COLUMNS" => "92") }

        it "drops the votes column" do
          expect(render.output.each_line.first).not_to include("120000")
        end

        it "keeps genre and rating" do
          expect(render.output.each_line.first).to include("Horror", "7.8")
        end

        # the dropped votes column must leave its separator, or a 4-char
        # rating glues to the year: "1982" + "10.0" -> "198210.0"
        it "keeps a separator where the votes column was" do
          expect(render.output.each_line.first).to include("  7.8")
        end
      end

      context "with a movie-only feed at 92 columns" do
        let(:feed) { write_feed("tt0032138") }
        let(:render_env) { super().merge("FZF_COLUMNS" => "92") }

        it "keeps the votes the empty stats and short years gave back" do
          expect(render.output.each_line.first).to include("50000")
        end
      end

      context "with 84 columns" do
        let(:render_env) { super().merge("FZF_COLUMNS" => "84") }

        it "drops the genre column too" do
          expect(render.output.each_line.first).not_to include("Horror")
        end

        it "keeps the rating" do
          expect(render.output.each_line.first).to include("7.8")
        end
      end

      context "with 100 columns" do
        it "shows everything the width allows" do
          line = render.output.each_line.first
          expect(line).to include("120000", "Horror", "7.8")
        end
      end
    end

    example_group "the marker bar" do
      def item(tconst) = render.raw_output.split("\0").reject(&:empty?).find { |entry| entry.include?(tconst) }

      def bar(tconst) = item(tconst)[/\e\[38[0-9;]*m/, 0]

      context "when a title is unmarked" do
        it "paints no bar" do
          expect(bar("tt0087803")).to be_nil
        end
      end

      # bindings act on {2}; fzf splits on \x1f (-d), so the marker column can
      # never poison the id — glued or spaced, {1} would eat or shift the field
      it "keeps the tconst the second field when marked" do
        mdb_run("mdb-mark", "tt0087803", "rejected", "genre")
        line = render.raw_output.split("\0").find { |l| l.include?("tt0087803") }
        expect(line.split("\x1f")[1]).to eq "tt0087803"
      end

      it "keeps the tconst the second field when unmarked" do
        line = render.raw_output.split("\0").find { |l| l.include?("tt1111111") }
        expect(line.split("\x1f")[1]).to eq "tt1111111"
      end

      context "when a title is interested" do
        before { mdb_run("mdb-mark", "tt0087803", "interested") }

        it "paints amber" do
          expect(bar("tt0087803")).to eq "\e[38;5;214m"
        end

        it "colors the mark on the right alike" do
          expect(item("tt0087803")).to include("\e[38;5;214m[i]")
        end
      end

      context "when a series is watching" do
        before { mdb_run("mdb-mark", "tt1111111", "watching") }

        it "falls back to red without a theme marker color" do
          expect(bar("tt1111111")).to eq "\e[38;5;167m"
        end

        context "with a 256-color theme marker" do
          let(:render_env) { super().merge("FZF_DEFAULT_OPTS" => "--color='pointer:161,marker:168'") }

          it "uses the theme color" do
            expect(bar("tt1111111")).to eq "\e[38;5;168m"
          end
        end

        context "with a truecolor theme marker" do
          let(:render_env) { super().merge("FZF_DEFAULT_OPTS" => "--color=marker:#E17899") }

          it "uses the theme color" do
            expect(bar("tt1111111")).to eq "\e[38;2;225;120;153m"
          end
        end
      end

      context "when a title is seen" do
        before { mdb_run("mdb-mark", "tt0087803", "seen") }

        it "paints green" do
          expect(bar("tt0087803")).to eq "\e[38;5;108m"
        end
      end

      context "when a title is rejected" do
        before { mdb_run("mdb-mark", "tt0087803", "rejected", "genre") }

        it "paints cold blue" do
          expect(bar("tt0087803")).to eq "\e[38;5;67m"
        end
      end
    end

    context "when a series is seen up to a season" do
      before { mdb_run("mdb-mark", "tt1111111", "seen", "--seasons", "1") }

      it "shows the season count in the mark" do
        expect(render.output).to include("[s1]")
      end
    end

    context "when the buffer overrides the catalog mark" do
      let(:buffer) { write_buffer(%w[tt0087803 rejected slop]) }

      before { mdb_run("mdb-mark", "tt0087803", "seen") }

      it "shows the buffered verdict with its reason" do
        expect(render.output.each_line.first).to include("[r]", "slop")
      end

      it "puts a single space between the mark and the reason" do
        expect(render.output.each_line.first).to include("[r] slop")
      end

      # The reason column pads every line, so a reason never shifts a column
      # nor pushes a line into fzf's ellipsis.
      it "keeps all lines equally wide" do
        lines = render.output.split("\0").reject(&:empty?).flat_map(&:lines).map { |l| l.chomp.tr("\x1f", "") }
        expect([lines.size, lines.map(&:length).uniq.size]).to eq [2, 1]
      end
    end
  end

  describe "--open" do
    subject(:open_title) { mdb_run("mdb-vet", "--open", "tt0087803", *rest, env: {"PATH" => stubbed_path}) }

    let(:rest) { [] }

    before { stub_bin("mdb-open", %(echo "$@" >> "#{mdb_dir}/opened.log")) }

    it "opens the default service" do
      open_title
      expect(File.read(File.join(mdb_dir, "opened.log"))).to eq "tt0087803\n"
    end

    context "with pick" do
      let(:rest) { %w[pick] }

      before { stub_bin("fzf", "echo tmdb") }

      it "opens the picked service" do
        open_title
        expect(File.read(File.join(mdb_dir, "opened.log"))).to eq "tt0087803 tmdb\n"
      end

      context "when the picker is aborted" do
        before { stub_bin("fzf", "exit 130") }

        it "opens nothing" do
          open_title
          expect(File).not_to exist(File.join(mdb_dir, "opened.log"))
        end
      end
    end
  end

  describe "--buf unmark" do
    subject(:unmark) { mdb_run("mdb-vet", "--buf", "unmark", "tt0087803", env: {"MDB_VET_BUFFER" => buffer}) }

    let(:buffer) { write_file("buffer", "") }

    it "appends the verdict in the buffer grammar" do
      unmark
      expect(File.read(buffer)).to eq "tt0087803\x1fu\x1f\x1f\n"
    end
  end

  describe "--buf add with a season count" do
    subject(:add) do
      mdb_run("mdb-vet", "--buf", "add", "seen", "tt1111111", "1", env: {"MDB_VET_BUFFER" => buffer})
    end

    let(:buffer) { write_file("buffer", "") }

    it "records seasons in the buffer" do
      add
      expect(File.read(buffer)).to eq "tt1111111\x1fseen\x1f\x1f1\n"
    end
  end

  describe "--search" do
    subject(:search) do
      mdb_run("mdb-vet", "--search",
              env: {"MDB_VET_FEED" => feed, "PATH" => stub_path})
    end

    let(:feed) { write_file("search-feed.tsv", "tt1111111\tSeverance.1080p.x264\n") }
    # creates the stub, hands back the PATH
    let(:stub_path) { stub_bin("fzf", stub_body) && stubbed_path }

    context "when the picker is asked what to show" do
      let(:list_file) { File.join(mdb_dir, "picked-list.txt") }
      let(:stub_body) { %(cat > "#{list_file}"\nexit 130\n) }

      it "offers one row per feed item: tconst, title (years) genres, payload" do
        search
        expect(File.read(list_file)).to include "tt1111111	Severance (2022-2025) · Sci-Fi, Drama	Severance.1080p.x264"
      end
    end

    context "when a row is picked after typing a word" do
      let(:stub_body) do
        %(if [[ "$*" == *--filter* ]]; then printf 'tt1111111\tSev\tpay\tSci-Fi\n'; ) +
          %(else cat > /dev/null; printf 'sev\ntt1111111\tSev\tpay\tSci-Fi\n'; fi)
      end

      it "pins the picker's match set as exact tconst terms — width cannot shrink it" do
        expect(search.out).to eq "'tt1111111"
      end
    end

    context "when a row below the top is picked without typing" do
      let(:feed) { write_file("search-feed.tsv", "tt1111111\ntt5555555\n") }
      let(:stub_body) { "cat > /dev/null; printf '\ntt5555555\tMob Land (2022-2024)\tpay\n'" }

      it "answers with the tconst — arrowing there was deliberate" do
        expect(search.out).to eq "'tt5555555"
      end
    end

    context "when Enter is pressed on the top row with an empty query" do
      let(:stub_body) { %(list=$(cat)\nprintf '\\n%s\\n' "${list%%$'\\n'*}"\n) }

      it "answers empty — the picker showed everything, so the outer list keeps it" do
        expect(search.out).to eq ""
      end
    end

    context "when a word search finishes" do
      let(:stub_body) do
        %(if [[ "$*" == *--filter* ]]; then printf 'tt1111111\tSev\tpay\n'
          else cat > /dev/null; printf 'sev\ntt1111111\tSev\tpay\n'; fi)
      end

      it "remembers the word for the next pick" do
        mdb_run("mdb-vet", "--search",
                env: {"MDB_VET_FEED" => feed, "MDB_VET_DIR" => mdb_dir,
                      "PATH" => stub_path})
        expect(File.read(File.join(mdb_dir, "word"))).to eq "sev"
      end
    end

    context "when a previous filter is on file" do
      let(:stub_body) { %(printf '%s\n' "$*" > "#{File.join(mdb_dir, "args.txt")}"\ncat > /dev/null\nexit 130\n) }

      it "prefills the picker so / edits instead of restarting" do
        File.write(File.join(mdb_dir, "word"), "sev")
        mdb_run("mdb-vet", "--search",
                env: {"MDB_VET_FEED" => feed, "MDB_VET_DIR" => mdb_dir,
                      "PATH" => stub_path})
        expect(File.read(File.join(mdb_dir, "args.txt"))).to include "--query=sev"
      end
    end

    context "when the feed's last line has no trailing newline" do
      let(:feed) { write_file("nonl-feed.tsv", "tt1111111\tPay A\ntt5555555\tPay B") }
      let(:stub_body) do
        %(if [[ "$*" == *--filter* ]]; then cat > "#{File.join(mdb_dir, "rows.txt")}"; exit 1
          else cat > /dev/null; printf 'pay\n'; exit 1; fi)
      end

      it "offers that line to the picker too, like render does" do
        search
        expect(File.read(File.join(mdb_dir, "rows.txt"))).to include "tt5555555"
      end
    end

    context "when the filter re-run matches the picker's columns" do
      let(:stub_body) do
        %(if [[ "$*" == *--filter* ]]; then [[ "$*" == *--with-nth* ]] && printf 'tt1111111\tx\ty\n'
          exit 1 # rc 1 = no selection, the printed query is the verdict
          else cat > /dev/null; printf 'sev\n'; exit 1; fi)
      end

      it "pins only what the picker's columns would have shown" do
        expect(search.out).to eq "'tt1111111"
      end
    end

    context "when the word matches nothing (empty picker)" do
      let(:stub_body) do
        %(if [[ "$*" == *--filter* ]]; then exit 1; ) +
          %(else cat > /dev/null; printf 'zzz\n'; exit 1; fi)
      end

      it "mirrors the empty picker with an empty outer list" do
        r = mdb_run("mdb-vet", "--search",
                    env: {"MDB_VET_FEED" => feed, "MDB_VET_DIR" => mdb_dir,
                          "PATH" => stub_path})
        expect(r.out).to eq "'tt00000000000"
      end

      it "remembers the failed word so / prefills it for another go" do
        File.write(File.join(mdb_dir, "word"), "sev")
        mdb_run("mdb-vet", "--search",
                env: {"MDB_VET_FEED" => feed, "MDB_VET_DIR" => mdb_dir,
                      "PATH" => stub_path})
        expect(File.read(File.join(mdb_dir, "word"))).to eq "zzz"
      end
    end

    context "with a JSONL payload" do
      let(:feed) { write_file("search-feed.tsv", %(tt1111111\t{"tconst":"tt1111111","genres":"Sci-Fi"}\n)) }
      let(:list_file) { File.join(mdb_dir, "picked-list.txt") }
      let(:stub_body) { %(cat > "#{list_file}"\nexit 130\n) }

      it "keeps the raw record out of the picker — the catalog columns say it all" do
        search
        expect(File.read(list_file)).not_to include "{"
      end
    end

    context "when the word matches but Enter is pressed without a selection" do
      let(:stub_body) do
        %(if [[ "$*" == *--filter* ]]; then printf 'tt1111111\tx\ty\n'; printf 'tt5555555\tx\ty\n'
          else cat > /dev/null; printf 'mob land\n'; exit 1; fi # --print-query prints the query, rc 1)
      end

      it "pins both matches — the outer list shows what the picker showed" do
        expect(search.out).to eq "'tt1111111 | 'tt5555555"
      end
    end

    context "when the pick is aborted with Esc" do
      let(:stub_body) { "cat > /dev/null; exit 130" }

      it "answers empty, which clears the filter" do
        expect(search.out).to eq ""
      end
    end
  end

  describe "--reject-pick" do
    subject(:pick) do
      mdb_run("mdb-vet", "--reject-pick", "tt0087803",
              env: {"MDB_VET_BUFFER" => buffer, "PATH" => stub_path})
    end

    let(:buffer) { write_file("buf", "") }
    # creates the stub, hands back the PATH
    let(:stub_path) { stub_bin("fzf", stub_body) && stubbed_path }

    context "when the picker returns a word" do
      let(:stub_body) { "printf 'slw\\nslow\\n'" } # query line, then the selection

      it "rejects with the picked reason" do
        expect { pick }.to change { File.read(buffer) }.from("").to("tt0087803\x1frejected\x1fslow\x1f\n")
      end
    end

    context "when nothing matches the typed word" do
      let(:stub_body) { "printf 'slop\\n'; exit 1" } # --print-query prints the query, rc 1

      it "rejects with the new word" do
        expect { pick }.to change { File.read(buffer) }.from("").to("tt0087803\x1frejected\x1fslop\x1f\n")
      end
    end

    context "when the pick is aborted with Esc" do
      let(:stub_body) { "printf 'gen\\n' >&2; exit 130" }

      it "leaves the buffer alone — no verdict, not even a reasonless one" do
        expect { pick }.not_to(change { File.read(buffer) })
      end
    end
  end

  describe "--apply" do
    subject(:apply) { mdb_run("mdb-vet", "--apply", buffer) }

    let(:buffer) { write_buffer(["tt0087803", "seen", ""]) }

    it "replays the buffer into the marks database" do
      expect { apply }.to change { marks_row("tt0087803") }.from(nil).to(["seen", nil])
    end

    it "reports the replay on stderr" do
      expect(apply).to have_output_on_stderr(/1 verdict\(s\) replayed/)
    end

    context "when the buffer carries a season count" do
      let(:buffer) { write_buffer(["tt1111111", "watching", "", "2"]) }

      it "stores it in the marks database" do
        expect { apply }.to change { marks_seasons("tt1111111") }.from(nil).to(2)
      end
    end

    context "when a watching verdict has no season count" do
      let(:buffer) { write_buffer(["tt1111111", "watching", "", ""]) }

      it "snapshots at commit" do
        expect { apply }.to change { marks_seasons("tt1111111") }.from(nil).to(2)
      end
    end

    context "when the buffer holds two verdicts for one title" do
      let(:buffer) { write_buffer(["tt0087803", "seen", ""], %w[tt0087803 rejected slop]) }

      it "keeps the last verdict" do
        expect { apply }.to change { marks_row("tt0087803") }.from(nil).to(%w[rejected slop])
      end
    end

    context "when a verdict un-marks an earlier one" do
      let(:buffer) { write_buffer(["tt0087803", "seen", ""], ["tt0087803", "u", ""]) }

      before { mdb_run("mdb-mark", "tt0087803", "interested") }

      it "leaves the title unmarked" do
        expect { apply }.to change { marks_row("tt0087803") }.from(["interested", nil]).to(nil)
      end
    end

    context "when a line breaks the rules" do
      let(:buffer) { write_buffer(["tt0087803", "seen", ""], ["tt0032138", "watching", ""]) }

      it { is_expected.to have_exit_status(65) }

      it "applies none of the buffer" do
        expect { apply }.not_to(change { marks_row("tt0087803") })
      end
    end

    context "when a line holds a bad tconst" do
      let(:buffer) { write_file("buffer", "not-a-tconst\tseen\t\n") }

      it { is_expected.to have_exit_status(65) }
    end

    context "when a line holds a bad reason" do
      let(:buffer) { write_file("buffer", "tt0087803\tseen\tBad Reason\n") }

      it { is_expected.to have_exit_status(65) }
    end

    context "when the buffer's last line has no newline" do
      let(:buffer) { write_file("buffer", "tt0087803\x1fseen\x1f\x1f") }

      it "still replays it" do
        expect { apply }.to change { marks_row("tt0087803") }.from(nil).to(["seen", nil])
      end
    end

    # The catalog is rebuildable cache; a recovery run must never conjure it.
    context "when the catalog is gone" do
      let(:buffer) { write_buffer(["tt0032138", "watching", ""]) }

      it "refuses with 66 and leaves no empty catalog behind" do
        missing = File.join(mdb_dir, "nope.sqlite")
        result = mdb_run("mdb-vet", "--apply", buffer, env: {"MDB_DB" => missing})

        expect([result.exit, File.exist?(missing)]).to eq [66, false]
      end
    end

    context "when the buffer holds no verdicts" do
      let(:buffer) { write_file("buffer", "\n") }

      it { is_expected.to have_exit_status(0) }
    end
  end

  describe "--buf add" do
    subject(:add) { mdb_run("mdb-vet", "--buf", "add", status, tconst, env: {"MDB_VET_BUFFER" => buffer}) }

    let(:buffer) { write_file("buf", "") }
    let(:status) { "seen" }
    let(:tconst) { "tt0087803" }

    it "appends the verdict to the buffer" do
      expect { add }.to change { File.read(buffer) }.from("").to("tt0087803\x1fseen\x1f\x1f\n")
    end

    context "when the status is watching on a movie" do
      let(:status) { "watching" }

      it { is_expected.to have_exit_status(0) }

      it "leaves the buffer alone" do
        expect { add }.not_to(change { File.read(buffer) })
      end
    end

    context "when the status is watching on a series" do
      let(:status) { "watching" }
      let(:tconst) { "tt1111111" }

      it "snapshots the finished-season count into the buffer" do
        expect { add }.to change { File.read(buffer) }.from("").to("tt1111111\x1fwatching\x1f\x1f2\n")
      end
    end
  end

  # The write model: q is the only commit path. A stub fzf plays the user —
  # it finds the commit-marker touch inside the bind list, like fzf would.
  describe "session" do
    subject(:session) do
      env = {"PATH" => session_path, "STUB_FZF" => mode, "STUB_VET" => File.join(Mdb::BIN, "mdb-vet")}
      env["STUB_CAPTURE"] = capture if capture
      mdb_run("mdb-vet", *args, stdin: stdin, env: env)
    end

    let(:session_path) { stubbed_path }
    let(:args) { [write_feed("tt0087803", "tt1111111")] }
    let(:stdin) { nil }
    let(:mode) { "discard" }
    let(:capture) { nil }

    before do
      stub_bin("fzf", <<~SH)
        [[ -n "${STUB_CAPTURE:-}" ]] && cp "$MDB_VET_FEED" "$STUB_CAPTURE"
        commit=$(printf '%s' "$*" | grep -o "touch '[^']*'" || true)
        case "${STUB_FZF:-discard}" in
          verdict-commit) printf 'tt0087803\\x1fseen\\x1f\\x1f\\n' >> "$MDB_VET_BUFFER"; eval "$commit" ;;
          bad-verdict)    printf 'tt0087803\\x1fwatching\\x1f\\x1f\\n' >> "$MDB_VET_BUFFER"; eval "$commit" ;;
          nomatch-commit) eval "$commit"; exit 1 ;;
          render-capture) "$STUB_VET" --render > "$STUB_CAPTURE" ;;
          buf-render)     "$STUB_VET" --buf add seen tt0087803; "$STUB_VET" --render > "$STUB_CAPTURE" ;;
          binds)          : > "$STUB_CAPTURE"; for a in "$@"; do printf '%s\\0' "$a" >> "$STUB_CAPTURE"; done ;;
          fail)           exit 2 ;;
        esac
        exit 0
      SH
    end

    context "with the fzf binds captured" do
      let(:mode) { "binds" }
      let(:capture) { write_file("binds.txt", "") }
      let(:fzf_args) do
        session
        File.read(capture, encoding: "UTF-8").split("\0")
      end

      # start:/resize: fire even in --filter mode and reload the items from
      # a session env this replay does not have; reload(...) parsing itself
      # is covered by every verdict bind's +reload(...) tail
      let(:replay) do
        dropped = ->(a) { a.start_with?("start:", "resize:") }
        fzf_args.each_with_index.reject do |a, i|
          dropped.call(a) || (a == "--bind" && dropped.call(fzf_args[i + 1].to_s))
        end.map(&:first)
      end

      let(:replay_run) do
        fzf = find_bin("fzf")
        skip "no real fzf installed" unless fzf
        Open3.capture3({"FZF_DEFAULT_OPTS" => ""},
                       fzf, *replay, "--filter", "0087",
                       stdin_data: "tt0087803\0tt1111111\0")
      end

      it "binds i to interested, like Tab, on the id field" do
        expect(fzf_args).to include(a_string_matching(/i:execute-silent\(\S*mdb-vet --buf add interested \{2\}\)/))
      end

      it "binds s to seen, which snapshots the season count" do
        expect(fzf_args).to include(a_string_matching(/s:execute-silent\(\S*mdb-vet --buf add seen \{2\}\)/))
      end

      it "binds w to watching" do
        expect(fzf_args).to include(a_string_matching(/w:execute-silent\(\S*mdb-vet --buf add watching \{2\}\)/))
      end

      it "binds r to the autocomplete reject" do
        expect(fzf_args).to include(a_string_matching(/r:execute\(\S*mdb-vet --reject-pick \{2\}\)/))
      end

      it "binds R to the typed reject" do
        expect(fzf_args).to include(a_string_matching(/R:execute\(\S*mdb-vet --reject \{2\}\)/))
      end

      it "binds g and G to first and last" do
        expect(fzf_args).to include("g:first", "G:last")
      end

      it "binds z to center the cursor line, like vim's zz" do
        expect(fzf_args).to include("z:offset-middle")
      end

      it "binds the ctrl page keys, killing fzf's accidental-abort ctrl-d" do
        expect(fzf_args).to include("ctrl-f:page-down", "ctrl-b:page-up",
                                    "ctrl-d:half-page-down", "ctrl-u:half-page-up",
                                    "ctrl-e:offset-down", "ctrl-y:offset-up")
      end

      it "binds space to EasyMotion-style jump, like vim's EasyMotion" do
        expect(fzf_args).to include("space:jump")
      end

      it "discards on Q, like vim's :q!" do
        expect(fzf_args).to include("Q:abort")
      end

      it "leaves x unbound, so a stray key near z cannot cancel" do
        expect(fzf_args).not_to include(a_string_including("x:abort"))
      end

      it "searches in a nested fzf whose pick becomes the hidden filter" do
        search = fzf_args.grep(%r{^/:execute\(}).first
        expect(search).to include("--search >", "+transform-search(cat")
      end

      it "clears the filter with empty output, which clear-query cannot reach" do
        clear = fzf_args.grep(/^esc:transform-search\(/).first
        # truncates the filter file and prints nothing — empty output clears
        expect(clear).to include(": >")
      end

      it "keeps enter from accepting — q stays the only commit path" do
        expect(fzf_args).to include("enter:ignore")
      end

      it "splits fields on \x1f" do
        expect(fzf_args).to include("--delimiter=\x1f")
      end

      # striped or not, render paints ANSI (marker bar, ticks): fzf must parse it
      it "passes --ansi to fzf" do
        expect(fzf_args).to include("--ansi")
      end

      # fzf validates every flag and bind at startup: one unknown action and
      # the session never opens (G:bottom shipped and died on the Mac). The
      # stub pins composition; the replay below runs the captured args.
      it "passes every flag and bind through a real fzf" do
        _out, err, = replay_run
        expect(err).to be_empty
      end

      it "runs the replay to a successful exit" do
        _out, _err, status = replay_run
        expect(status).to be_success
      end
    end

    it "discards when fzf leaves without the commit marker" do
      expect(session).to have_exit_status(0).and(have_output_on_stderr(/discarded/))
    end

    it "leaves no marks behind on discard" do
      session
      expect(marks_row("tt0087803")).to be_nil
    end

    context "when fzf buffers a verdict and commits" do
      let(:mode) { "verdict-commit" }

      it "replays the buffer into the marks database" do
        expect { session }.to change { marks_row("tt0087803") }.from(nil).to(["seen", nil])
      end
    end

    context "when fzf accepts with no match (exit 1) but the marker stands" do
      let(:mode) { "nomatch-commit" }

      it "still commits" do
        expect(session).to have_output_on_stderr(/nothing to commit/)
      end
    end

    # A fzf startup failure must not masquerade as a clean discard.
    context "when fzf fails to start (exit 2)" do
      let(:mode) { "fail" }

      it { is_expected.to have_exit_status(2) }

      it "says nothing about discarding" do
        expect(session.stderr_output).not_to include("discarded")
      end
    end

    context "when the commit itself fails" do
      let(:mode) { "bad-verdict" }

      it "keeps the buffer for a manual retry" do
        session
        kept = session.err[/--apply "([^"]+)"/, 1] or raise "no --apply hint in:\n#{session.err}"
        expect([File.exist?(kept), marks_row("tt0087803")]).to eq [true, nil]
      end

      it { is_expected.to have_exit_status(1).and(have_output_on_stderr(/commit FAILED/)) }
    end

    context "when a JSONL feed is piped" do
      let(:args) { [] }
      let(:stdin) { %({"tconst":"tt0087803","torrent":{"seeds":5}}\n{"tconst":"tt1111111","torrent":{"seeds":23}}\n) }
      let(:capture) { write_file("captured-feed", "") }

      it "normalizes it to TSV before fzf sees it" do
        session
        ids = File.read(capture).lines.map { |line| line.split("	").first }
        expect(ids).to eq %w[tt0087803 tt1111111]
      end

      context "and the record holds only fields line 1 renders" do
        let(:mode) { "render-capture" }
        let(:capture) { write_file("rendered", "") }
        let(:stdin) do
          %({"tconst":"tt0087803","type":"movie","primary_title":"The Thing","start_year":1982,) +
            %("avg_rating":7.8,"num_votes":120000,"genres":["Horror"]}\n)
        end

        it "renders a single-line item" do
          session
          item = File.read(capture, encoding: "UTF-8").split("\0").reject(&:empty?).first
          expect(item.lines.size).to eq 1
        end
      end

      context "and the record carries extras beyond line 1" do
        let(:mode) { "render-capture" }
        let(:capture) { write_file("rendered", "") }
        let(:stdin) { %({"tconst":"tt0087803","avg_rating":7.8,"why":"liked Alien"}\n) }

        let(:item) { File.read(capture, encoding: "UTF-8").split("\0").reject(&:empty?).first }

        it "puts the extras on a second line of the same item" do
          session
          expect(item.lines.size).to eq 2
        end

        it "renders the extras as k=v" do
          session
          expect(item.lines.last).to include("why=liked Alien")
        end

        it "leaves line-1 fields off the payload line" do
          session
          expect(item.lines.last).not_to include("7.8")
        end
      end

      context "and fzf renders the list" do
        let(:mode) { "render-capture" }
        let(:capture) { write_file("rendered", "") }

        it "shows a row per feed title" do
          session
          expect(File.read(capture, encoding: "UTF-8")).to include("Severance", "The Thing")
        end

        it "keeps the payload riding along on every item" do
          session
          items = File.read(capture, encoding: "UTF-8").split("\0").reject(&:empty?)
          expect(items.map { |item| item.lines.size }).to eq [2, 2]
        end
      end
    end

    # The exact internal-mode sequence the fzf binds run (minus {1}, which
    # is fzf's job): mark through --buf, reload through --render.
    context "and fzf marks a title through the internal modes" do
      let(:mode) { "buf-render" }
      let(:capture) { write_file("rendered", "") }

      it "shows the buffered verdict on reload" do
        session
        expect(File.read(capture, encoding: "UTF-8").lines.first).to include("[s]")
      end
    end

    context "when nothing arrives on stdin" do
      let(:args) { [] }
      let(:stdin) { "" }

      it { is_expected.to have_exit_status(64) }
    end

    context "when the named feed does not exist" do
      let(:args) { [File.join(mdb_dir, "gone.tsv")] }

      it { is_expected.to have_exit_status(64) }
    end

    context "with an extra arg" do
      let(:args) { [write_feed("tt0087803"), "one-too-many"] }

      it { is_expected.to have_exit_status(64) }
    end

    context "when fzf is not installed" do
      let(:session_path) { "/usr/bin:/bin" }

      it { is_expected.to have_exit_status(127) }
    end
  end
end
