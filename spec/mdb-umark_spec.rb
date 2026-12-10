# frozen_string_literal: true

require "support/mdb"

RSpec.describe "bin/mdb-umark" do
  subject(:umark) { mdb_run("mdb-umark", tconst) }

  let(:tconst) { "tt0087803" }

  it "removes the mark" do
    mdb_run("mdb-mark", tconst, "watched")

    expect { umark }.to change { marks_row(tconst) }.from(["watched", nil]).to(nil)
  end

  it "exits 0 when the title carries no mark" do
    expect(umark).to have_exit_status(0)
  end

  it "removes several marks in one call" do
    mdb_run("mdb-mark", tconst, "watched")
    mdb_run("mdb-mark", "tt0032138", "interested")

    expect { mdb_run("mdb-umark", tconst, "tt0032138") }
      .to change { [marks_row(tconst), marks_row("tt0032138")] }
      .from([["watched", nil], ["interested", nil]]).to([nil, nil])
  end
end
