# frozen_string_literal: true

require "support/mdb"

# mdb_help prints the script's header comment; every script must answer.
RSpec.describe "mdb --help" do
  scripts = Dir.glob(File.join(Mdb::BIN, "mdb-*")).map { |path| File.basename(path) }.sort

  it "covers every script of the family" do
    expect(scripts).to eq %w[mdb-fetch mdb-find mdb-import mdb-mark mdb-open mdb-stats mdb-umark mdb-vet mdb-where]
  end

  scripts.each do |name|
    it "prints usage for #{name}" do
      expect(mdb_run(name, "--help")).to have_exit_status(0).and(have_output(/Usage:/))
    end
  end
end
