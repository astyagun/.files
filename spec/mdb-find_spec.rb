# frozen_string_literal: true

require "support/mdb"

RSpec.describe "bin/mdb-find" do
  subject(:find) { mdb_run("mdb-find", tconst, *args, "--format", format) }

  let(:tconst) { "tt1111111" }
  let(:args) { [] }
  let(:format) { "jsonl" }

  let(:record) do
    {
      "tconst"         => "tt1111111",
      "type"           => "tvSeries",
      "primary_title"  => "Severance",
      "original_title" => "Severance",
      "start_year"     => 2022,
      "end_year"       => 2025,
      "avg_rating"     => 8.7,
      "num_votes"      => 200_000,
      "genres"         => %w[Sci-Fi Drama],
      "series_stats"   => {"seasons" => 2, "episodes" => 23, "episodes_per_season" => {"1" => 11, "2" => 12}}
    }
  end

  it "reads -f as --fields" do
    keys = mdb_run("mdb-find", "tt1111111", "-f", "tconst,primary_title").json.first.keys
    expect(keys).to eq %w[tconst primary_title]
  end

  it "returns the whole record" do
    expect(find.json.first).to include(record)
  end

  context "with --fields" do
    let(:args) { ["--fields", "tconst,primary_title"] }

    it "returns exactly the named fields" do
      expect(find.json.first.keys).to eq %w[tconst primary_title]
    end
  end

  context "with the table format" do
    let(:format) { "table" }

    context "with a mark" do
      let(:args) { ["--fields", "tconst,mark"] }

      before { mdb_run("mdb-mark", tconst, "rejected", "slop") }

      it "renders status:reason" do
        expect(find.output.lines.last).to include("rejected:slop")
      end
    end

    # sqlite owns the column layout — some builds right-align numerics —
    # so pin the content, not the whitespace.
    it "renders a header, a rule, and the one row" do
      expect(find.output.each_line.map(&:chomp).size).to eq 3
    end

    it "names every column in the header" do
      expect(find.output.each_line.first.split).to eq %w[tconst type primary_title original_title start_year end_year
                                                         runtime_minutes avg_rating num_votes genres series_stats]
    end

    it "puts the record in the row" do
      row = find.output.each_line.map(&:chomp)[2]
      expect(row).to include("tt1111111", "tvSeries", "Severance", "2022", "2025", "8.7", "2x(11..12)")
    end
  end

  context "with --fields tconst,mark" do
    let(:args) { ["--fields", "tconst,mark"] }

    it "reports no mark for an unmarked title" do
      expect(find.json.first.fetch("mark")).to be_nil
    end

    context "when the title is marked" do
      before { mdb_run("mdb-mark", tconst, "rejected", "slop") }

      it "reports the mark as an object" do
        expect(find.json.first.fetch("mark")).to eq("status" => "rejected", "reason" => "slop", "seasons" => nil)
      end
    end
  end

  context "when the tconst is not in the catalog" do
    let(:tconst) { "tt9999999" }

    it { is_expected.to have_exit_status(1).and(have_output_on_stderr(/not found: tt9999999/)) }
  end

  example_group "usage errors" do
    context "with a malformed tconst" do
      let(:tconst) { "tt-1" }

      it { is_expected.to have_exit_status(65) }
    end

    context "with a second tconst" do
      let(:args) { ["tt0032138"] }

      it { is_expected.to have_exit_status(64) }
    end

    context "with an unknown arg" do
      let(:args) { ["--everything"] }

      it { is_expected.to have_exit_status(64) }
    end

    context "with a flag missing its value" do
      let(:args) { ["--fields"] }

      it { is_expected.to have_exit_status(64) }
    end

    context "with an unknown field name" do
      let(:args) { ["--fields", "nope"] }

      it { is_expected.to have_exit_status(65) }
    end

    context "with an unknown format" do
      let(:format) { "csv" }

      it { is_expected.to have_exit_status(65) }
    end
  end
end
