# frozen_string_literal: true

require "support/mdb"

# -p prints the URL instead of opening it; curl (Wikidata) is stubbed via PATH.
RSpec.describe "bin/mdb-open" do
  subject(:open_title) { mdb_run("mdb-open", "-p", "tt0087803", *Array(service), env: env) }

  let(:service) { nil }
  let(:env) { {} }

  it "prints the IMDb URL" do
    expect(open_title).to have_output("https://www.imdb.com/title/tt0087803/")
  end

  it "hands the URL to open without --print" do
    stub_bin("open", 'echo opened "$1"')

    expect(mdb_run("mdb-open", "tt0087803", env: {"PATH" => stubbed_path}))
      .to have_output("opened https://www.imdb.com/title/tt0087803/")
  end

  it "refuses a malformed tconst" do
    expect(mdb_run("mdb-open", "-p", "thing")).to have_exit_status(65)
  end

  it "refuses an unknown service" do
    expect(mdb_run("mdb-open", "-p", "tt0087803", "netflix")).to have_exit_status(65)
  end

  example_group "search services, built from the catalog" do
    it "queries rutracker with title and year" do
      expect(mdb_run("mdb-open", "-p", "tt0087803", "rutracker"))
        .to have_output("https://rutracker.org/forum/tracker.php?nm=The%20Thing%201982")
    end

    it "queries thepiratebay" do
      expect(mdb_run("mdb-open", "-p", "tt0087803", "tpb"))
        .to have_output("https://thepiratebay.org/search/The%20Thing%201982/0")
    end

    it "refuses a title the catalog lacks" do
      expect(mdb_run("mdb-open", "-p", "tt9999999", "rutracker")).to have_exit_status(1)
    end

    it "needs a catalog" do
      missing = File.join(mdb_dir, "nope.sqlite")
      expect(mdb_run("mdb-open", "-p", "tt0087803", "rutracker", env: {"MDB_DB" => missing}))
        .to have_exit_status(66)
    end
  end

  example_group "Wikidata services" do
    let(:env) { {"PATH" => stubbed_path, "STUB_WIKIDATA" => response} }

    before { stub_bin("curl", 'cat "$STUB_WIKIDATA"') }

    def wikidata(bindings)
      write_file("wd.json", {results: {bindings: bindings}}.to_json)
    end

    context "when the answer carries a Wikipedia article" do
      let(:service) { "wikipedia" }
      let(:response) { wikidata([{wiki: {value: "https://en.wikipedia.org/wiki/The_Thing_(1982_film)"}}]) }

      it { is_expected.to have_output("https://en.wikipedia.org/wiki/The_Thing_(1982_film)") }
    end

    context "when the answer carries no Wikipedia article" do
      let(:service) { "wikipedia" }
      let(:response) { wikidata([]) }

      it { is_expected.to have_exit_status(1) }
    end

    context "when Wikidata knows the TMDB movie but not the series" do
      let(:service) { "tmdb" }
      let(:response) { wikidata([{tmdb: {value: "111"}, tmdbTv: {value: "5678"}}]) }

      it "prefers the movie id" do
        expect(open_title).to have_output("https://www.themoviedb.org/movie/111")
      end
    end

    context "when Wikidata carries only a series id" do
      let(:service) { "tmdb" }
      let(:response) { wikidata([{tmdbTv: {value: "5678"}}]) }

      it "falls back to the tv url" do
        expect(open_title).to have_output("https://www.themoviedb.org/tv/5678")
      end
    end

    # Wikidata is crowd-edited; ids become URLs and shell arguments.
    context "when Wikidata carries a non-numeric TMDB id" do
      let(:service) { "tmdb" }
      let(:response) { wikidata([{tmdb: {value: "1; open evil"}}]) }

      it { is_expected.to have_exit_status(1) }
    end

    context "when the Rotten Tomatoes id already names its kind" do
      let(:service) { "rottentomatoes" }
      let(:response) { wikidata([{rt: {value: "tv/severance"}}]) }

      it "keeps the kind" do
        expect(open_title).to have_output("https://www.rottentomatoes.com/tv/severance")
      end
    end

    # P345 can match several items; ids from different rows must never mix.
    context "when several Wikidata items match" do
      let(:service) { "tmdb" }
      let(:response) { wikidata([{tmdb: {value: "111"}}, {tmdbTv: {value: "999"}}]) }

      it "builds URLs from the first row only" do
        expect(open_title).to have_output("https://www.themoviedb.org/movie/111")
      end
    end

    context "when the AniList id is present" do
      let(:service) { "anilist" }
      let(:response) { wikidata([{anilist: {value: "99"}}]) }

      it { is_expected.to have_output("https://anilist.co/anime/99") }
    end
  end
end
