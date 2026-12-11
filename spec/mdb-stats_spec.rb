# frozen_string_literal: true

require "support/mdb"

RSpec.describe "bin/mdb-stats" do
  it "reads -s as --section" do
    expect(mdb_run("mdb-stats", "-s", "count").output).to eq mdb_run("mdb-stats", "--section", "count").output
  end

  describe "jsonl" do
    subject(:stats) { mdb_run("mdb-stats", "--format", "jsonl") }

    it "reports the db path" do
      expect(stats.json.first).to include("section" => "db", "path" => catalog_path)
    end

    it "tags the count rows" do
      expect(stats.json).to include(a_hash_including("section" => "count", "name" => "titles", "count" => 4))
    end

    it "lists the type distribution best first" do
      types = stats.json.select { |row| row["section"] == "type" }
      expect(types.map { |row| row["name"] }).to eq %w[movie tvSeries]
    end

    it "counts genres including the unreferenced ones" do
      genres = stats.json.select { |row| row["section"] == "genre" }
      expect(genres.size).to eq 9
    end

    context "when marks carry reasons" do
      before do
        mdb_run("mdb-mark", "tt0087803", "rejected", "slop")
        mdb_run("mdb-mark", "tt1111111", "rejected", "slop")
        mdb_run("mdb-mark", "tt0032138", "rejected", "slow")
      end

      it "counts each reason in use, most frequent first" do
        reasons = stats.json.select { |row| row["section"] == "reason" }
        expect(reasons).to eq [{"section" => "reason", "name" => "slop", "count" => 2},
                               {"section" => "reason", "name" => "slow", "count" => 1}]
      end
    end
  end

  describe "table" do
    subject(:stats) { mdb_run("mdb-stats", "--format", "table") }

    it "shows the catalog line and the type rows" do
      expect(stats.output).to include("catalog", "tvSeries")
    end

    context "when marks carry reasons" do
      before { mdb_run("mdb-mark", "tt0087803", "rejected", "slop") }

      it "lists the reason vocabulary with counts" do
        expect(stats.output).to include("slop")
      end
    end
  end

  example_group "section filter" do
    before { mdb_run("mdb-mark", "tt0087803", "rejected", "slop") }

    context "with --section reason" do
      subject(:stats) { mdb_run("mdb-stats", "--format", "jsonl", "--section", "reason") }

      it { expect(stats.json).to eq [{"section" => "reason", "name" => "slop", "count" => 1}] }
    end

    context "with an unknown section" do
      subject(:stats) { mdb_run("mdb-stats", "--section", "nope") }

      it { is_expected.to have_exit_status(64) }
    end
  end

  context "when the cache holds source files" do
    subject(:stats) { mdb_run("mdb-stats", "--format", "jsonl", env: {"MDB_CACHE" => cache}) }

    let(:cache) { File.join(mdb_dir, "cache") }

    before do
      Dir.mkdir(cache)
      write_gz(File.join(cache, "title.basics.tsv.gz"), ["tconst"])
    end

    it "reports when each source was fetched" do
      source = stats.json.find { |row| row["section"] == "source" }
      expect(source).to include("file" => "title.basics.tsv.gz", "fetched" => /\d{4}-\d{2}-\d{2}/)
    end
  end

  it "refuses unknown args" do
    expect(mdb_run("mdb-stats", "--everything")).to have_exit_status(64)
  end
end
