# frozen_string_literal: true

require "support/mdb"

# The whole chain, so the hand-built fixture catalogs of the other specs
# cannot drift from what mdb-import actually produces.
RSpec.describe "mdb pipeline" do
  let(:cache) { File.join(mdb_dir, "cache") }
  let(:dump) { File.join(mdb_dir, "dump") }
  let(:chain_env) { {"MDB_CACHE" => cache, "PATH" => stubbed_path, "STUB_DUMP_DIR" => dump} }

  before do
    write_dump_set(dump)
    stub_bin("curl", <<~SH)
      out=""
      args=("$@")
      for ((i = 0; i < ${#args[@]}; i++)); do [[ "${args[i]}" == -o ]] && out="${args[i + 1]}"; done
      cp "$STUB_DUMP_DIR/${args[${#args[@]} - 1]##*/}" "$out"
    SH
  end

  context "when the chain has run" do
    before do
      mdb_run("mdb-fetch", env: chain_env)
      mdb_run("mdb-import", env: chain_env)
    end

    it "fetches and imports with exit 0" do
      expect([mdb_run("mdb-fetch", env: chain_env).exit,
              mdb_run("mdb-import", env: chain_env).exit]).to eq [0, 0]
    end

    it "answers where best-rated first" do
      expect(mdb_run("mdb-where", "--fields", "tconst,primary_title").tconsts).to eq %w[tt0002 tt0001]
    end

    it "answers find with the genre list" do
      expect(mdb_run("mdb-find", "tt0001", "--fields", "tconst,genres").json.first["genres"]).to eq %w[Horror Sci-Fi]
    end
  end

  it "marks against the built catalog" do
    mdb_run("mdb-fetch", env: chain_env)
    mdb_run("mdb-import", env: chain_env)

    expect { mdb_run("mdb-mark", "tt0001", "watched") }
      .to change { marks_row("tt0001") }.from(nil).to(["watched", nil])
  end
end
