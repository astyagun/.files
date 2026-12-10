# frozen_string_literal: true

require "support/mdb"

RSpec.describe "bin/mdb-import" do
  subject(:import) { mdb_run("mdb-import", env: {"MDB_CACHE" => cache}) }

  let(:cache) { File.join(mdb_dir, "cache") }

  context "when a dataset is missing" do
    before { Dir.mkdir(cache) }

    it { is_expected.to have_exit_status(66) }
  end

  context "with a small dump set" do
    before do
      write_dump_set(cache)
      # extras the shared fixture omits, for the type filter and quote paths
      write_gz(File.join(cache, "title.basics.tsv.gz"), [
        "tconst\ttitleType\tprimaryTitle\toriginalTitle\tisAdult\tstartYear\tendYear\truntimeMinutes\tgenres",
        "tt0001\tmovie\tThe Thing\tThe Thing\t0\t1982\t\\N\t109\tHorror,Sci-Fi",
        "tt0002\ttvSeries\tSeverance\tSeverance\t0\t2022\t\\N\t45\tSci-Fi,Drama",
        "tt0003\ttvShort\tShort One\tShort One\t0\t2000\t\\N\t10\tDocumentary",
        "tt0004\tmovie\t\"C\" \"D\"\t\"C\" \"D\"\t1\t1970\t1971\t80\t\\N"
      ])
      write_gz(File.join(cache, "title.episode.tsv.gz"), [
        "tconst\tparentTconst\tseasonNumber\tepisodeNumber",
        "tt1001\ttt0002\t1\t1",
        "tt1002\ttt0002\t1\t2",
        "tt1003\ttt0002\t2\t1",
        "tt1004\ttt0002\t\\N\t\\N"
      ])
    end

    it { is_expected.to have_exit_status(0) }

    it "keeps movies and series only" do
      import
      expect(sqlite_query(catalog_path, "SELECT group_concat(tconst) FROM titles;")).to eq "tt0001,tt0002,tt0004"
    end

    it "preserves quotes in titles" do
      import
      expect(sqlite_query(catalog_path, "SELECT primary_title FROM titles WHERE tconst = 'tt0004';")).to eq '"C" "D"'
    end

    it "turns \\N into NULL" do
      import
      expect(sqlite_query(catalog_path, <<~SQL.tr("\n", " "))).to eq "1,1"
        SELECT (SELECT end_year IS NULL FROM titles WHERE tconst = 'tt0001') || ','
               || (SELECT avg_rating IS NULL FROM titles WHERE tconst = 'tt0004')
      SQL
    end

    it "splits genre lists of kept types only" do
      import
      genres = sqlite_query(catalog_path, "SELECT group_concat(name) FROM (SELECT name FROM genres ORDER BY name);")
      expect(genres).to eq "Drama,Horror,Sci-Fi"
    end

    it "reclaims temp dirs orphaned by killed runs" do
      old = orphan_tmp(cache, "OLD", hours: 2)
      fresh = orphan_tmp(cache, "NEW", hours: 0)
      import
      expect([Dir.exist?(old), Dir.exist?(fresh)]).to eq [false, true]
    end

    it "aggregates episodes per series" do
      import
      stats = sqlite_query(catalog_path,
                           "SELECT seasons || '/' || episodes || '/' || episodes_per_season FROM series_stats;")
      expect(stats).to eq '2/4/{"1":2,"2":1}'
    end
  end
end
