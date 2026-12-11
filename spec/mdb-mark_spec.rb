# frozen_string_literal: true

require "support/mdb"

RSpec.describe "bin/mdb-mark" do
  subject(:mark) { mdb_run("mdb-mark", tconst, status, *reason) }

  let(:tconst) { "tt0087803" }
  let(:status) { "seen" }
  let(:reason) { [] }

  it "records the mark" do
    expect { mark }.to change { marks_row(tconst) }.from(nil).to(["seen", nil])
  end

  it "expands the status short" do
    expect(mdb_run("mdb-mark", "tt0087803", "s")).to have_exit_status(0)
  end

  it "stores the expanded status" do
    mdb_run("mdb-mark", "tt0087803", "s")
    expect(marks_row("tt0087803")).to eq ["seen", nil]
  end

  context "when a reason is given" do
    let(:status) { "rejected" }
    let(:reason) { ["rewatch"] }

    it "stores the reason with the mark" do
      expect { mark }.to change { marks_row(tconst) }.from(nil).to(%w[rejected rewatch])
    end
  end

  context "when a reason is given with another status" do
    let(:reason) { ["rewatch"] }

    it { is_expected.to have_exit_status(65) }

    it "records nothing" do
      mark
      expect(marks_row(tconst)).to be_nil
    end
  end

  context "when the title is a series and the status is watching" do
    let(:tconst) { "tt1111111" }
    let(:status) { "watching" }

    it "records the mark" do
      expect { mark }.to change { marks_row(tconst) }.from(nil).to(["watching", nil])
    end
  end

  context "when the title is a movie and the status is watching" do
    let(:status) { "watching" }

    it { is_expected.to have_exit_status(65) }

    it "records nothing" do
      mark
      expect(marks_row(tconst)).to be_nil
    end
  end

  # The marks DB is ATTACHed by path; a quote in the path must survive sq().
  context "when the marks path contains a quote" do
    let(:marks) { File.join(mdb_dir, "it's.sqlite") }

    it "stores and reads back through the ATTACH" do
      env = {"MDB_MARKS" => marks}
      mdb_run("mdb-mark", tconst, status, env: env)

      row = mdb_run("mdb-find", tconst, "--fields", "mark", env: env).json.first.fetch("mark")
      expect(row).to eq("status" => "seen", "reason" => nil, "seasons" => nil)
    end
  end

  context "when a series is seen" do
    let(:tconst) { "tt1111111" }

    it "snapshots the finished seasons" do
      mark
      expect(marks_seasons(tconst)).to eq 2
    end
  end

  context "when the trailing season has one episode (announced)" do
    let(:tconst) { "tt5555555" }

    it "snapshots the season before it" do
      mark
      expect(marks_seasons(tconst)).to eq 2
    end
  end

  context "when a movie is seen" do
    it "records no seasons" do
      mark
      expect(marks_seasons(tconst)).to be_nil
    end
  end

  context "when --seasons overrides the snapshot" do
    subject(:mark) { mdb_run("mdb-mark", tconst, status, "--seasons", "1") }

    let(:tconst) { "tt1111111" }

    it "stores the override" do
      mark
      expect(marks_seasons(tconst)).to eq 1
    end
  end

  context "when --seasons rides on rejected" do
    subject(:mark) { mdb_run("mdb-mark", tconst, status, "--seasons", "1") }

    let(:status) { "rejected" }

    it { is_expected.to have_exit_status(65) }
  end

  context "when --seasons is not a number" do
    subject(:mark) { mdb_run("mdb-mark", tconst, status, "--seasons", "x") }

    let(:tconst) { "tt1111111" }

    it { is_expected.to have_exit_status(65) }
  end

  # the MobLand case: IMDb lists an announced season with a single episode
  context "when the trailing season has a single episode" do
    let(:tconst) { "tt0005" }

    before do
      system("sqlite3", catalog_path,
             "INSERT INTO titles VALUES('tt0005','tvSeries','Mob Like','Mob Like',0,2020,NULL,60,7.0,1000);
         INSERT INTO series_stats VALUES('tt0005', 3, 21, '{\"1\":10,\"2\":10,\"3\":1}');",
             exception: true)
    end

    it "snapshots only the finished seasons" do
      mark
      expect(marks_seasons(tconst)).to eq 2
    end
  end

  context "when the title is already marked" do
    before { mdb_run("mdb-mark", tconst, "rejected", "maybe") }

    it "replaces status and reason" do
      expect { mark }.to change { marks_row(tconst) }.from(%w[rejected maybe]).to(["seen", nil])
    end
  end

  context "when the reason is not one lowercase word" do
    let(:status) { "rejected" }
    let(:reason) { ["Bad Reason"] }

    it { is_expected.to have_exit_status(65) }
  end

  context "when the reason carries digits or dashes" do
    let(:status) { "rejected" }
    let(:reason) { ["slow-burn2"] }

    it { is_expected.to have_exit_status(65) }
  end

  context "when the status is not one of the four" do
    let(:status) { "loved" }

    it { is_expected.to have_exit_status(65) }
  end

  context "when the tconst is not in the catalog" do
    let(:tconst) { "tt9999999" }

    it { is_expected.to have_exit_status(67) }
  end
end
