# frozen_string_literal: true

require "support/mdb"

# curl is stubbed through PATH; STUB_MODE picks the server's answer.
RSpec.describe "bin/mdb-fetch" do
  subject(:fetch) do
    mdb_run("mdb-fetch", *names, env: {"MDB_CACHE" => cache, "PATH" => stubbed_path, "STUB_MODE" => mode})
  end

  let(:names) { [] }
  let(:cache) { File.join(mdb_dir, "cache") }
  let(:mode) { "changed" }

  before do
    stub_bin("curl", <<~SH)
      out=""
      args=("$@")
      for ((i = 0; i < ${#args[@]}; i++)); do [[ "${args[i]}" == -o ]] && out="${args[i + 1]}"; done
      case "${STUB_MODE}" in
        changed) printf 'payload' > "$out" ;;
        empty)   : > "$out" ;;
      esac
      exit 0
    SH
  end

  def first_fetch
    mdb_run("mdb-fetch", env: {"MDB_CACHE" => cache, "PATH" => stubbed_path, "STUB_MODE" => "changed"})
  end

  # The exit contract chains mdb-fetch into mdb-import: 0 changed, 1 nothing new.
  it { is_expected.to have_exit_status(0) }

  it "stores the three core datasets" do
    fetch
    expect(Dir.children(cache).sort).to eq ["title.basics.tsv.gz", "title.episode.tsv.gz", "title.ratings.tsv.gz"]
  end

  context "when upstream sends nothing new" do
    let(:mode) { "unchanged" }

    before { first_fetch }

    it { is_expected.to have_exit_status(1) }
  end

  context "when a first fetch answers with an empty body" do
    let(:mode) { "empty" }

    it { is_expected.to have_exit_status(65) }

    it "leaves no empty file in the cache" do
      fetch
      expect(Dir.children(cache)).to be_empty
    end
  end

  context "when a stored file changed upstream" do
    let(:mode) { "changed" }

    before { first_fetch }

    it "replaces it and reports change" do
      expect(fetch).to have_exit_status(0).and(have_output(/updated  title\.basics/))
    end
  end

  context "when an interrupted run left a .part behind" do
    let(:mode) { "unchanged" }

    before do
      first_fetch
      File.write(File.join(cache, "title.basics.tsv.gz.part"), "junk")
    end

    it "clears the .part and keeps the good file" do
      fetch
      files = Dir.children(cache).sort
      expect([files.include?("title.basics.tsv.gz.part"), File.read(File.join(cache, "title.basics.tsv.gz"))])
        .to eq [false, "payload"]
    end
  end

  context "when a single dataset is named" do
    let(:names) { ["title.ratings"] }

    it "fetches only that one" do
      fetch
      expect(Dir.children(cache)).to eq ["title.ratings.tsv.gz"]
    end
  end

  context "when a dataset name is not a title.* stem" do
    let(:names) { ["name.basics"] }

    it { is_expected.to have_exit_status(65) }
  end
end
