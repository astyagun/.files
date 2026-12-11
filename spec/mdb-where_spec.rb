# frozen_string_literal: true

require "support/mdb"

RSpec.describe "bin/mdb-where" do
  subject(:where) { mdb_run("mdb-where", *args, "--format", format, stdin: stdin) }

  let(:args) { [] }
  let(:format) { "jsonl" }
  let(:stdin) { nil }

  it "lists the catalog best-rated first" do
    expect(where.tconsts).to eq %w[tt1111111 tt0032138 tt0087803 tt5555555]
  end

  it "lists the known fields when --fields names one badly" do
    expect(mdb_run("mdb-where", "--fields", "runntime"))
      .to have_output_on_stderr(/bad --field: runntime \(known: .*runtime_minutes.*next_season\)/)
  end

  it "includes the mark in the default fields" do
    expect(where.json.first).to have_key("mark")
  end

  # the default pipe feeds mdb-vet; anything not consumed by its line 1
  # would ride on a second line of every item
  it "emits only fields vet renders on line 1" do
    consumed = %w[tconst type primary_title original_title is_adult start_year
                  end_year avg_rating num_votes genres series_stats mark]
    expect(where.json.first.keys - consumed).to be_empty
  end

  example_group "the mark column" do
    context "when a series mark carries a seasons snapshot" do
      before { mdb_run("mdb-mark", "tt1111111", "seen", "--seasons", "3") }

      it "surfaces the season count" do
        expect(mdb_run("mdb-where", "--fields", "tconst,mark", "--format", "table").output)
          .to include("seen:3")
      end
    end

    context "when a rejected mark carries a reason" do
      before { mdb_run("mdb-mark", "tt0087803", "rejected", "genre") }

      it "keeps the reason rendering" do
        expect(mdb_run("mdb-where", "--fields", "tconst,mark", "--format", "table").output)
          .to include("rejected:genre")
      end
    end
  end

  describe "--new-season" do
    let(:args) { ["--new-season"] }

    context "when a seen mark trails the catalog" do
      before { mdb_run("mdb-mark", "tt1111111", "seen", "--seasons", "1") }

      it "lists the title" do
        expect(where.tconsts).to eq %w[tt1111111]
      end

      it "names the season to fetch" do
        expect(where.json.first["next_season"]).to eq 2
      end
    end

    context "when the trailing season has one announced episode" do
      before { mdb_run("mdb-mark", "tt5555555", "seen", "--seasons", "2") }

      it "does not fire — the announced season is not finished" do
        expect(where.tconsts).to eq []
      end
    end

    context "when next_season was already selected explicitly" do
      let(:args) { ["--new-season", "--fields", "tconst,next_season"] }

      before { mdb_run("mdb-mark", "tt1111111", "seen", "--seasons", "1") }

      it "names the field once" do
        expect(where.output.lines.first.scan("next_season").size).to eq 1
      end
    end

    context "when the mark is current" do
      before { mdb_run("mdb-mark", "tt1111111", "seen", "--seasons", "2") }

      it { expect(where.tconsts).to be_empty }
    end

    context "when the mark is interested" do
      before { mdb_run("mdb-mark", "tt1111111", "interested") }

      it { expect(where.tconsts).to be_empty }
    end

    context "when the mark carries no seasons" do
      before { mdb_run("mdb-mark", "tt0087803", "seen") } # a movie: seasons stay NULL

      it { expect(where.tconsts).to be_empty }
    end
  end

  example_group "genres" do
    context "with one --genre of two comma-separated names" do
      let(:args) { ["--genre", "Sci-Fi,Drama"] }

      it "keeps only titles carrying both" do
        expect(where.tconsts).to eq %w[tt1111111]
      end
    end

    context "with two --genre flags" do
      let(:args) { ["--genre", "Horror", "--genre", "Comedy"] }

      it "keeps titles carrying either" do
        expect(where.tconsts).to eq %w[tt0032138 tt0087803]
      end
    end
  end

  example_group "--year" do
    context "with a year a series ran through" do
      let(:args) { ["--year", "2023"] }

      it "keeps the series whose run covers the year" do
        expect(where.tconsts).to eq %w[tt1111111 tt5555555]
      end
    end
  end

  example_group "--limit" do
    let(:args) { ["--limit", "2"] }

    it "keeps the top of the sort" do
      expect(where.tconsts).to eq %w[tt1111111 tt0032138]
    end
  end

  example_group "ordering" do
    context "with --sort votes" do
      let(:args) { ["--sort", "votes"] }

      it "orders by votes" do
        expect(where.tconsts).to eq %w[tt1111111 tt0087803 tt5555555 tt0032138]
      end
    end

    context "with --sort year" do
      let(:args) { ["--sort", "year"] }

      it "orders newest first" do
        expect(where.tconsts).to eq %w[tt1111111 tt5555555 tt0087803 tt0032138]
      end
    end

    context "with --order asc" do
      let(:args) { ["--order", "asc"] }

      it "flips the default sort" do
        expect(where.tconsts).to eq %w[tt5555555 tt0087803 tt0032138 tt1111111]
      end
    end

    context "with --offset 1 --limit 1" do
      let(:args) { ["--offset", "1", "--limit", "1"] }

      it "pages past the top" do
        expect(where.tconsts).to eq %w[tt0032138]
      end
    end
  end

  example_group "thresholds" do
    context "with --min-rating 7.9" do
      let(:args) { ["--min-rating", "7.9"] }

      it "keeps at least the rating" do
        expect(where.tconsts).to eq %w[tt1111111 tt0032138]
      end
    end

    context "with --min-votes 100000" do
      let(:args) { ["--min-votes", "100000"] }

      it "keeps at least the votes" do
        expect(where.tconsts).to eq %w[tt1111111 tt0087803]
      end
    end
  end

  example_group "--type" do
    context "with movie" do
      let(:args) { ["--type", "movie"] }

      it "keeps only movies" do
        expect(where.tconsts).to eq %w[tt0032138 tt0087803]
      end
    end

    context "with an unknown type" do
      let(:args) { ["--type", "short"] }

      it { is_expected.to have_exit_status(65) }
    end
  end

  example_group "--title" do
    context "with a case-insensitive substring" do
      let(:args) { ["--title", "THING"] }

      it "finds the title" do
        expect(where.tconsts).to eq %w[tt0087803]
      end
    end
  end

  example_group "year ranges" do
    context "with --year-from 2000" do
      let(:args) { ["--year-from", "2000"] }

      it "keeps what was still airing" do
        expect(where.tconsts).to eq %w[tt1111111 tt5555555]
      end
    end

    context "with --year-to 1950" do
      let(:args) { ["--year-to", "1950"] }

      it "keeps what had started" do
        expect(where.tconsts).to eq %w[tt0032138]
      end
    end

    context "when --year is combined with a range" do
      let(:args) { ["--year", "2023", "--year-from", "2020"] }

      it { is_expected.to have_exit_status(65) }
    end
  end

  example_group "genre strictness" do
    context "with a lowercase genre" do
      let(:args) { ["--genre", "sci-fi"] }

      it "matches case-insensitively" do
        expect(where.tconsts).to eq %w[tt1111111 tt0087803]
      end
    end

    context "with a genre IMDb does not know" do
      let(:args) { ["--genre", "cartoons"] }

      it "answers with nothing, not an error" do
        expect(where.tconsts).to be_empty
      end
    end
  end

  context "with an unknown format" do
    let(:format) { "csv" }

    it { is_expected.to have_exit_status(65) }
  end

  context "with no --format over a pipe" do
    subject(:where) { mdb_run("mdb-where", "--fields", "tconst", stdin: stdin) }

    it "answers JSONL" do
      expect(where.output).to start_with("{")
    end
  end

  example_group "validation" do
    [%w[--sort title], %w[--order sideways], %w[--limit x], %w[--fields nope]].each do |flag|
      context "with #{flag.join(" ")}" do
        let(:args) { flag }

        it { is_expected.to have_exit_status(65) }
      end
    end
  end

  context "with the default table format" do
    let(:format) { "table" }

    # sqlite owns the column layout — some builds right-align numerics —
    # so pin the content, not the whitespace.
    it "renders a header, a rule, and one row per title" do
      expect(where.output.each_line.map(&:chomp).size).to eq 6
    end

    it "names every column in the header" do
      expect(where.output.each_line.first.split).to eq %w[tconst type primary_title start_year avg_rating num_votes
                                                          genres series_stats mark]
    end

    it "rows the titles in sort order" do
      lines = where.output.each_line.map(&:chomp)
      expect(lines[2..].map { |l| l[/tt\d+/] }).to eq %w[tt1111111 tt0032138 tt0087803 tt5555555]
    end

    it "keeps the series stats in its row" do
      expect(where.output.each_line.map(&:chomp)[2]).to include("tt1111111", "tvSeries", "Severance", "2x(11..12)")
    end
  end

  context "when a title is marked" do
    before { mdb_run("mdb-mark", "tt0087803", "seen") }

    context "with --marked seen" do
      let(:args) { ["--marked", "seen"] }

      it "keeps only the marked titles" do
        expect(where.tconsts).to eq %w[tt0087803]
      end
    end

    context "with --marked any" do
      let(:args) { ["--marked", "any"] }

      it "keeps every marked title whatever the status" do
        expect(where.tconsts).to eq %w[tt0087803]
      end
    end

    context "with --marked of a status nobody carries" do
      let(:args) { ["--marked", "rejected"] }

      it { is_expected.to have_output("") }
    end

    context "when --marked holds an empty element" do
      let(:args) { ["--marked", "seen,"] }

      it { is_expected.to have_exit_status(65) }
    end

    context "when --marked holds an unknown status" do
      let(:args) { ["--marked", "loved"] }

      it { is_expected.to have_exit_status(65) }
    end

    context "when --marked and --no-marked are both given" do
      let(:args) { ["--marked", "seen", "--no-marked"] }

      it { is_expected.to have_exit_status(65) }
    end

    context "with --no-marked" do
      let(:args) { ["--no-marked"] }

      it "keeps only the unmarked titles" do
        expect(where.tconsts).to eq %w[tt1111111 tt0032138 tt5555555]
      end
    end

    context "with --fields tconst,mark" do
      let(:args) { ["--fields", "tconst,mark"] }

      it "reports the mark as an object" do
        marked = where.json.find { |row| row["tconst"] == "tt0087803" }
        expect(marked.fetch("mark")).to eq("status" => "seen", "reason" => nil, "seasons" => nil)
      end
    end
  end

  context "with --tconsts -" do
    let(:args) { ["--tconsts", "-"] }
    let(:stdin) { "tt0087803\ntt0087803\ntt0032138\n" }

    it "restricts to the ids on stdin, deduplicated" do
      expect(where.tconsts).to eq %w[tt0032138 tt0087803]
    end

    context "when stdin holds no ids" do
      let(:stdin) { "\n" }

      it { is_expected.to have_exit_status(64) }
    end

    context "when stdin holds a malformed id" do
      let(:stdin) { "not-a-tconst\n" }

      it { is_expected.to have_exit_status(65) }
    end

    # The id set is the limit; the default 20 must not truncate a read-back.
    context "with more ids than the default limit" do
      let(:stdin) { "#{(1..25).map { |i| Kernel.format("tt90000%02d", i) }.join("\n")}\n" }

      before do
        rows = (1..25).map do |i|
          # rubocop:disable Style/FormatStringToken -- positional test data, no hash worth naming
          Kernel.format("('tt90000%02d','movie','Filler %d','x',0,2000,NULL,NULL,NULL,NULL)", i, i)
          # rubocop:enable Style/FormatStringToken
        end
        sqlite_query(catalog_path, "INSERT INTO titles VALUES #{rows.join(",")};")
      end

      it "returns every id" do
        expect(where.tconsts.size).to eq 25
      end
    end

    # Linux caps one argv string at 128K; the SQL must reach sqlite3 on stdin.
    context "with an id set bigger than the per-argument cap" do
      let(:stdin) { "#{(1..9500).map { |i| Kernel.format("tt%08d", 10_000_000 + i) }.join("\n")}\n" }

      it { is_expected.to have_exit_status(0) }
    end
  end

  # Manual-use aliases: every short must behave exactly like its long form.
  context "with short flags" do
    before { mdb_run("mdb-mark", "tt0087803", "seen") }

    [
      ["-c", "m", "--type", "movie"],
      ["-c", "tv", "--type", "tvSeries"],
      ["-c", "min", "--type", "tvMiniSeries"],
      ["-g", "Horror", "--genre", "Horror"],
      ["-t", "Thing", "--title", "Thing"],
      ["-y", "1982", "--year", "1982"],
      ["-yf", "1980", "--year-from", "1980"],
      ["-yt", "1990", "--year-to", "1990"],
      ["-r", "7", "--min-rating", "7"],
      ["-v", "100000", "--min-votes", "100000"],
      ["-l", "1", "--limit", "1"],
      ["-s", "v", "--sort", "votes"],
      ["-o", "asc", "--order", "asc"],
      ["-f", "tconst,primary_title", "--fields", "tconst,primary_title"],
      ["-m", "s", "--marked", "seen"]
    ].each do |short, short_value, long, long_value|
      it "reads #{short} as #{long}" do
        expect(mdb_run("mdb-where", short, short_value).tconsts)
          .to eq mdb_run("mdb-where", long, long_value).tconsts
      end
    end

    it "reads -n as --new-season" do
      expect(mdb_run("mdb-where", "-n").tconsts).to eq mdb_run("mdb-where", "--new-season").tconsts
    end

    it "reads -m none as --no-marked" do
      expect(mdb_run("mdb-where", "-m", "none").tconsts).to eq mdb_run("mdb-where", "--no-marked").tconsts
    end

    it "reads -m initials as statuses" do
      expect(mdb_run("mdb-where", "-m", "i,w,s,r").tconsts)
        .to eq mdb_run("mdb-where", "--marked", "interested,watching,seen,rejected").tconsts
    end

    it "expands k to thousands in -v" do
      expect(mdb_run("mdb-where", "-v", "100k").tconsts).to eq %w[tt1111111 tt0087803]
    end

    it "rejects a bare k in -v" do
      expect(mdb_run("mdb-where", "-v", "k")).to have_exit_status(65)
    end

    it "rejects none combined with other marks" do
      expect(mdb_run("mdb-where", "-m", "seen,none")).to have_exit_status(65)
    end

    it "tolerates spaces in -c lists" do
      expect(mdb_run("mdb-where", "-c", "m, tv").tconsts).to eq mdb_run("mdb-where", "-c", "m,tv").tconsts
    end

    it "reads --format t as table" do
      expect(mdb_run("mdb-where", "--format", "t").output).to include("tconst")
    end
  end
end
